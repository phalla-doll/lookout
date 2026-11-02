import Foundation
import Testing
@testable import LookoutCore
@testable import Lookout

private actor AppRuleStore: ProjectRulePersistence {
    var rules: [DirectoryProjectRule]
    var failWrites = false
    init(_ rules: [DirectoryProjectRule] = []) { self.rules = rules }
    func load() -> [DirectoryProjectRule] { rules }
    func failNextWrites() { failWrites = true }
    func save(_ proposed: [DirectoryProjectRule]) throws {
        if failWrites { throw ProjectRuleFailure.unwritableStore }
        rules = proposed
    }
}

private actor RuleSnapshotProvider: SnapshotProvider {
    var activities: [Activity]
    var pauseNext = false
    var continuation: CheckedContinuation<Void, Never>?
    var isPaused: Bool { continuation != nil }
    init(_ activities: [Activity]) { self.activities = activities }
    func pause() { pauseNext = true }
    func resume() { continuation?.resume(); continuation = nil }
    func scan() async -> Snapshot {
        if pauseNext { pauseNext = false; await withCheckedContinuation { continuation = $0 } }
        return Snapshot(activities: activities, capturedAt: Date(), scanDuration: 0, warnings: [])
    }
}

private final class RuleStopTarget: PreparedStopTarget, @unchecked Sendable {
    let executable = "/opt/homebrew/bin/node"
    private let lock = NSLock()
    private var sent: [StopSignal] = []
    var signals: [StopSignal] { lock.withLock { sent } }
    func observe() -> StopObservation { lock.withLock { sent.isEmpty ? .running : .exited } }
    func send(_ signal: StopSignal) { lock.withLock { sent.append(signal) } }
}

private struct RuleStopBackend: ProcessStopBackend {
    let target: RuleStopTarget
    func prepare(_ activity: Activity) -> any PreparedStopTarget { target }
}

@MainActor struct ProjectRuleAppTests {
    private func activity(project: String? = nil) -> Activity {
        Activity(identity: .init(pid: 400, startMicroseconds: 100, boot: 42), parentPID: nil, ownerID: getuid(),
            name: "node", executable: "/opt/homebrew/bin/node", command: nil, workingDirectory: "/lookout-rule-fixture/source",
            kind: .worker, isRelevant: true, memoryBytes: 100, cpuPercent: nil, cpuNanoseconds: nil, firstSeen: Date(), sockets: [],
            association: AttributionResolver.resolve(direct: project.map { [$0] } ?? []))
    }

    private func waitUntil(_ predicate: () async -> Bool) async throws {
        for _ in 0..<1_000 {
            if await predicate() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("The expected model transition did not complete.")
    }

    private func setup(_ activity: Activity, store: AppRuleStore) async throws -> (AppModel, RuleSnapshotProvider, RuleStopTarget) {
        let provider = RuleSnapshotProvider([activity]), target = RuleStopTarget()
        let model = AppModel(provider: provider, stopController: ProcessStopController(backend: RuleStopBackend(target: target)),
                             projectRuleStore: store)
        model.setInterfaceVisible(true)
        model.refresh()
        try await waitUntil { !model.isScanning && !model.isLoadingProjectRules }
        return (model, provider, target)
    }

    @Test func loadedRulesCreateSharedGroupAndFailedSavesKeepPreviousAssociations() async throws {
        let observed = activity()
        let rule = try DirectoryProjectRule(directory: URL(fileURLWithPath: observed.workingDirectory!), destination: .shared)
        let store = AppRuleStore([rule])
        let (model, _, _) = try await setup(observed, store: store)
        defer { model.stopMonitoring() }
        #expect(model.groups.map(\.id) == ["shared"])
        #expect(model.groups.first?.memoryBytes == 100)
        #expect(model.activities.count == 1)
        #expect(!model.outlineRows.contains { if case .notice = $0 { true } else { false } })
        model.query = "Shared"
        #expect(model.visibleActivities.count == 1)
        model.selected = model.activities.first
        await store.failNextWrites()
        #expect(await model.saveProjectRules([]) == false)
        #expect(model.savedProjectRules == [rule])
        #expect(model.selected?.association.isShared == true)
        #expect(model.projectRuleError != nil)
    }

    @Test func deletionAndTemporaryAssignmentRecomputeFromOriginalSnapshot() async throws {
        let observed = activity()
        let rule = try DirectoryProjectRule(directory: URL(fileURLWithPath: observed.workingDirectory!), destination: .project("/lookout-rule-fixture/destination"))
        let (model, _, _) = try await setup(observed, store: AppRuleStore([rule]))
        defer { model.stopMonitoring() }
        model.assignShared(to: observed.id)
        #expect(model.activities.first?.association.isShared == true)
        model.clearAssignment(for: observed.id)
        #expect(model.activities.first?.association.path == "/lookout-rule-fixture/destination")
        #expect(await model.saveProjectRules([]))
        #expect(model.activities.first?.association == observed.association)
        #expect(model.snapshot?.activities.first?.association == observed.association)
    }

    @Test func changingRulesRevokesAnIndividualReviewWithoutSending() async throws {
        let observed = activity()
        let (model, _, target) = try await setup(observed, store: AppRuleStore())
        defer { model.stopMonitoring() }
        model.selected = model.activities.first
        let review = try await model.prepareStop(for: observed)
        let rule = try DirectoryProjectRule(directory: URL(fileURLWithPath: observed.workingDirectory!), destination: .shared)
        #expect(await model.saveProjectRules([rule]))
        #expect(!model.processReviewVisible)
        model.executeStop(review, force: false)
        #expect(target.signals.isEmpty)
        #expect(model.processActions[observed.id]?.review == nil)
    }

    @Test func ruleEditDuringExecutionRefreshInvalidatesEvenAnUnchangedMembership() async throws {
        let path = "/lookout-rule-fixture/source", observed = activity(project: "/lookout-rule-fixture/source")
        let (model, provider, target) = try await setup(observed, store: AppRuleStore())
        defer { model.stopMonitoring() }
        await model.prepareProjectStop(path)
        #expect(model.projectStop?.eligible.count == 1)
        await provider.pause()
        model.executeProjectStop()
        try await waitUntil { await provider.isPaused }
        // The destination stays identical; the review's evidence/revision still changed.
        let rule = try DirectoryProjectRule(directory: URL(fileURLWithPath: path), destination: .project(path))
        #expect(await model.saveProjectRules([rule]))
        await provider.resume()
        try await waitUntil { model.projectStop?.phase == .result }
        #expect(target.signals.isEmpty)
        #expect(model.projectStop?.error != nil)
        await model.dismissProjectStop()
    }

    @Test func assignmentChangeBeforeQueuedIndividualRequestPreventsSignalling() async throws {
        let observed = activity()
        let (model, _, target) = try await setup(observed, store: AppRuleStore())
        defer { model.stopMonitoring() }
        model.selected = model.activities.first
        let review = try await model.prepareStop(for: observed)
        model.executeStop(review, force: false)
        model.assignShared(to: observed.id) // Runs before the queued request task can dispatch.
        try await waitUntil { model.processActions[observed.id]?.phase == .result }
        #expect(target.signals.isEmpty)
        #expect(model.processActions[observed.id]?.review == nil)
        #expect(model.processActions[observed.id]?.error != nil)
    }
}
