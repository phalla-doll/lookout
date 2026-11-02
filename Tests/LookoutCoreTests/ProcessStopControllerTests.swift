import Foundation
import Testing
import Darwin
@testable import LookoutCore

func stopTestActivity(pid: Int32 = 4242) -> Activity {
    Activity(identity: .init(pid: pid, startMicroseconds: 100, boot: 42), parentPID: 1,
        ownerID: getuid(), name: "worker", executable: "/opt/homebrew/bin/node", command: nil,
        workingDirectory: nil, kind: .worker, isRelevant: true, memoryBytes: nil, cpuPercent: nil,
        cpuNanoseconds: nil, firstSeen: Date(), sockets: [], association: .unassigned)
}

private final class ControlledStopTarget: PreparedStopTarget, @unchecked Sendable {
    let executable = "/opt/homebrew/bin/node"
    private let lock = NSLock()
    private var observations: [StopObservation]
    private var sent: [StopSignal] = []
    var sendFailure: StopFailure?
    init(_ observations: [StopObservation] = [.running], sendFailure: StopFailure? = nil) {
        self.observations = observations; self.sendFailure = sendFailure
    }
    var signals: [StopSignal] { lock.withLock { sent } }
    func setObservations(_ values: [StopObservation]) { lock.withLock { observations = values } }
    func observe() -> StopObservation {
        lock.withLock {
            if observations.count > 1 { return observations.removeFirst() }
            return observations.first ?? .unavailable
        }
    }
    func send(_ signal: StopSignal) throws {
        try lock.withLock {
            if let sendFailure { throw sendFailure }
            sent.append(signal)
        }
    }
}

private struct ControlledStopBackend: ProcessStopBackend {
    let target: ControlledStopTarget
    func prepare(_ activity: Activity) throws -> any PreparedStopTarget { target }
}

struct ProcessStopControllerTests {
    @Test func preparingAndDismissingReviewNeverSignals() async throws {
        let target = ControlledStopTarget()
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target))
        let review = try await controller.prepare(stopTestActivity())
        #expect(review.identity == stopTestActivity().identity)
        #expect(review.name == "node")
        #expect(target.signals.isEmpty)
        await controller.discard(review)
        await #expect(throws: StopFailure.reviewExpired) { try await controller.requestStop(review) }
        #expect(target.signals.isEmpty)
    }

    @Test func reviewCapacityIsExplicitAndCancellationReleasesCapacity() async throws {
        let target = ControlledStopTarget()
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target))
        var reviews: [StopReview] = []
        for pid: Int32 in 1000..<1256 { reviews.append(try await controller.prepare(stopTestActivity(pid: pid))) }
        await #expect(throws: StopFailure.reviewLimit) { try await controller.prepare(stopTestActivity(pid: 1256)) }
        await controller.discard(reviews.removeLast())
        reviews.append(try await controller.prepare(stopTestActivity(pid: 1256)))
        #expect(target.signals.isEmpty)
        for review in reviews { await controller.discard(review) }
    }

    @Test func invalidAndUnsupportedActivityNeverReachesSignalling() async throws {
        let target = ControlledStopTarget()
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target))
        for pid: Int32 in [-1, 0, 1] {
            await #expect(throws: StopFailure.unverifiedIdentity) { try await controller.prepare(stopTestActivity(pid: pid)) }
        }
        var activity = stopTestActivity()
        activity.identity.startMicroseconds = nil
        await #expect(throws: StopFailure.unverifiedIdentity) { try await controller.prepare(activity) }
        activity = stopTestActivity(); activity.identity.boot = 0
        await #expect(throws: StopFailure.unverifiedIdentity) { try await controller.prepare(activity) }
        activity = stopTestActivity(); activity.ownerID = nil
        await #expect(throws: StopFailure.ownershipUnavailable) { try await controller.prepare(activity) }
        activity = stopTestActivity(); activity.ownerID = getuid() + 1
        await #expect(throws: StopFailure.ownershipUnavailable) { try await controller.prepare(activity) }
        for kind in [ActivityKind.browser, .database] {
            activity = stopTestActivity(); activity.kind = kind
            await #expect(throws: StopFailure.unsupportedProcess) { try await controller.prepare(activity) }
        }
        activity = stopTestActivity(); activity.executable = nil
        await #expect(throws: StopFailure.unverifiedIdentity) { try await controller.prepare(activity) }
        #expect(target.signals.isEmpty)
    }

    @Test func successfulSignalIsNotProofOfExit() async throws {
        let target = ControlledStopTarget()
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target))
        let review = try await controller.prepare(stopTestActivity())
        await #expect(throws: StopFailure.forceUnavailable) { try await controller.requestForceQuit(review) }
        #expect(target.signals.isEmpty)
        #expect(try await controller.requestStop(review) == .stillRunning)
        #expect(target.signals == [.terminate])
        // Nothing auto-escalates after the observation deadline.
        target.setObservations([.running, .exited])
        #expect(try await controller.requestForceQuit(review) == .stopped)
        #expect(target.signals == [.terminate, .force])
        await #expect(throws: StopFailure.reviewExpired) { try await controller.requestForceQuit(review) }
    }

    @Test func observedExitOrChangedIdentityConsumesReview() async throws {
        for (observation, outcome) in [(StopObservation.exited, StopOutcome.stopped), (.changed, .identityChanged), (.unavailable, .outcomeUnavailable)] {
            let target = ControlledStopTarget([.running, observation])
            let controller = ProcessStopController(backend: ControlledStopBackend(target: target))
            let review = try await controller.prepare(stopTestActivity())
            #expect(try await controller.requestStop(review) == outcome)
            #expect(target.signals == [.terminate])
            await #expect(throws: StopFailure.reviewExpired) { try await controller.requestForceQuit(review) }
        }
    }

    @Test func sendFailureDoesNotAuthorizeForceQuit() async throws {
        let target = ControlledStopTarget(sendFailure: .signalFailed)
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target))
        let review = try await controller.prepare(stopTestActivity())
        #expect(try await controller.requestStop(review) == .failed(.signalFailed))
        await #expect(throws: StopFailure.reviewExpired) { try await controller.requestForceQuit(review) }
        #expect(target.signals.isEmpty)
    }

    @Test func changedOrUninspectableTargetNeverReachesSignal() async throws {
        for (observation, outcome) in [(StopObservation.exited, StopOutcome.stopped), (.changed, .identityChanged), (.unavailable, .outcomeUnavailable)] {
            let target = ControlledStopTarget([observation])
            let controller = ProcessStopController(backend: ControlledStopBackend(target: target))
            let review = try await controller.prepare(stopTestActivity())
            #expect(try await controller.requestStop(review) == outcome)
            #expect(target.signals.isEmpty)
        }
    }

    @Test func pendingActionRejectsDuplicateActionsAndReviews() async throws {
        let target = ControlledStopTarget()
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target), waitDuration: .milliseconds(200))
        let review = try await controller.prepare(stopTestActivity())
        let request = Task { try await controller.requestStop(review) }
        for _ in 0..<500 where target.signals.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        try #require(!target.signals.isEmpty)
        await #expect(throws: StopFailure.busy) { try await controller.prepare(stopTestActivity()) }
        await #expect(throws: StopFailure.busy) { try await controller.requestStop(review) }
        await #expect(throws: StopFailure.busy) { try await controller.requestForceQuit(review) }
        await controller.discard(review) // Dismissal cannot erase an in-flight request.
        #expect(try await request.value == .stillRunning)
        #expect(target.signals == [.terminate])
    }

    @Test func expiredReviewNeverSignals() async throws {
        let target = ControlledStopTarget()
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target), reviewLifetime: .milliseconds(1))
        let review = try await controller.prepare(stopTestActivity())
        try await Task.sleep(for: .milliseconds(5))
        await #expect(throws: StopFailure.reviewExpired) { try await controller.requestStop(review) }
        #expect(target.signals.isEmpty)
    }

    @Test func cancelledPendingObservationDoesNotGrantForceQuit() async throws {
        let target = ControlledStopTarget()
        let controller = ProcessStopController(backend: ControlledStopBackend(target: target), waitDuration: .seconds(10))
        let review = try await controller.prepare(stopTestActivity())
        let request = Task { try await controller.requestStop(review) }
        for _ in 0..<500 where target.signals.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        try #require(!target.signals.isEmpty)
        request.cancel()
        #expect(try await request.value == .outcomeUnavailable)
        await #expect(throws: StopFailure.reviewExpired) { try await controller.requestForceQuit(review) }
        #expect(target.signals == [.terminate])
    }
}
