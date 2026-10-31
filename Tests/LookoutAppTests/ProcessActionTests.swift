import Foundation
import Testing
import Darwin
@testable import LookoutCore
@testable import Lookout

private actor ActionSnapshotProvider: SnapshotProvider {
    var activity: Activity
    var failing = false
    init(_ activity: Activity) { self.activity = activity }
    func fail() { failing = true }
    func scan() async throws -> Snapshot {
        if failing { throw CollectionError.timedOut }
        return Snapshot(activities: [activity], capturedAt: Date(), scanDuration: 0, warnings: [])
    }
}

private final class ActionTarget: PreparedStopTarget, @unchecked Sendable {
    let executable = "/opt/homebrew/bin/node"
    let resistant: Bool
    private let lock = NSLock()
    private var sent: [StopSignal] = []
    init(resistant: Bool) { self.resistant = resistant }
    var signals: [StopSignal] { lock.withLock { sent } }
    func observe() -> StopObservation {
        lock.withLock { sent.contains(.force) || (!resistant && sent.contains(.terminate)) ? .exited : .running }
    }
    func send(_ signal: StopSignal) throws { lock.withLock { sent.append(signal) } }
}
private struct ActionBackend: ProcessStopBackend {
    let target: ActionTarget
    func prepare(_ activity: Activity) throws -> any PreparedStopTarget { target }
}

@MainActor struct ProcessActionTests {
    private func setup(resistant: Bool = false) async throws -> (AppModel, ActionTarget, ActionSnapshotProvider, Activity) {
        let activity = Activity(identity: .init(pid: 4242, startMicroseconds: 1, boot: 2), parentPID: 1,
            ownerID: getuid(), name: "node", executable: "/opt/homebrew/bin/node", command: nil,
            workingDirectory: nil, kind: .worker, isRelevant: true, memoryBytes: nil, cpuPercent: nil,
            cpuNanoseconds: nil, firstSeen: Date(), sockets: [], association: .unassigned)
        let target = ActionTarget(resistant: resistant), provider = ActionSnapshotProvider(activity)
        let controller = ProcessStopController(backend: ActionBackend(target: target))
        let model = AppModel(provider: provider, stopController: controller)
        model.refresh()
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        model.selected = activity
        return (model, target, provider, activity)
    }

    @Test func cancelReviewAndReopenDoesNotSendSignals() async throws {
        let (model, target, _, activity) = try await setup()
        defer { model.stopMonitoring() }
        #expect(await model.stopUnavailability(for: activity) == nil)
        let review = try await model.prepareStop(for: activity)
        #expect(model.processActions[activity.id]?.phase == .reviewing)
        await model.dismissStopReview(review, force: false)
        #expect(model.processActions[activity.id] == nil)
        #expect(target.signals.isEmpty)
        let reopened = try await model.prepareStop(for: activity)
        await model.dismissStopReview(reopened, force: false)
        #expect(target.signals.isEmpty)
    }

    @Test func confirmationBlocksDuplicatesAndRetainsOutcome() async throws {
        let (model, target, _, activity) = try await setup()
        defer { model.stopMonitoring() }
        let review = try await model.prepareStop(for: activity)
        model.executeStop(review, force: false)
        #expect(model.processActions[activity.id]?.phase == .pending)
        model.executeStop(review, force: false)
        await model.dismissStopReview(review, force: false)
        for _ in 0..<500 where model.processActions[activity.id]?.phase == .pending { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.processActions[activity.id]?.outcome == .stopped)
        #expect(target.signals == [.terminate])
    }

    @Test func forceRequiresResultAndSeparateConfirmation() async throws {
        let (model, target, _, activity) = try await setup(resistant: true)
        defer { model.stopMonitoring() }
        let review = try await model.prepareStop(for: activity)
        model.executeStop(review, force: true)
        #expect(target.signals.isEmpty)
        model.executeStop(review, force: false)
        for _ in 0..<500 where model.processActions[activity.id]?.phase == .pending { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.processActions[activity.id]?.outcome == .stillRunning)
        #expect(target.signals == [.terminate])
        await model.dismissStopReview(review, force: true)
        #expect(target.signals == [.terminate])
        model.executeStop(review, force: true)
        for _ in 0..<500 where model.processActions[activity.id]?.phase == .pending { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.processActions[activity.id]?.outcome == .stopped)
        #expect(target.signals == [.terminate, .force])
    }

    @Test func failedScanAndNavigationCannotCreateActionableReview() async throws {
        let (model, target, provider, activity) = try await setup()
        defer { model.stopMonitoring() }
        model.selected = nil
        await #expect(throws: StopFailure.inspectionUnavailable) { try await model.prepareStop(for: activity) }
        #expect(target.signals.isEmpty)
        model.selected = activity
        await provider.fail()
        model.refresh()
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await model.stopUnavailability(for: activity) != nil)
        await #expect(throws: StopFailure.inspectionUnavailable) { try await model.prepareStop(for: activity) }
        #expect(target.signals.isEmpty)
    }
}
