import Foundation
import Testing
@testable import LookoutCore
@testable import Lookout

private actor MutableSnapshotProvider: SnapshotProvider {
    private var activities: [Activity]
    private var shouldFail = false
    init(_ activities: [Activity]) { self.activities = activities }
    func replace(_ activities: [Activity]) { self.activities = activities }
    func fail() { shouldFail = true }
    func scan() async throws -> Snapshot {
        if shouldFail { throw CollectionError.timedOut }
        return Snapshot(activities: activities, capturedAt: Date(), scanDuration: 0.1, warnings: [])
    }
}

@MainActor struct ProjectionTests {
    private func activity(_ pid: Int32, name: String, project: String? = nil, kind: ActivityKind = .worker,
                          relevant: Bool = true, memory: UInt64? = 100, sockets: [SocketRecord] = [], start: UInt64 = 1) -> Activity {
        Activity(identity: .init(pid: pid, startMicroseconds: start, boot: 1), parentPID: nil, ownerID: nil,
                 name: name, executable: nil, command: nil, workingDirectory: nil, kind: kind,
                 isRelevant: relevant, memoryBytes: memory, cpuPercent: nil, cpuNanoseconds: nil,
                 firstSeen: Date(), sockets: sockets, association: AttributionResolver.resolve(direct: project.map { [$0] } ?? []))
    }

    private func refresh(_ model: AppModel) async throws {
        model.refresh()
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(!model.isScanning)
    }

    @Test func projectionsFollowFiltersAssignmentsAndSnapshotChanges() async throws {
        let tcp = SocketRecord(transport: .tcp, family: "IPv4", address: "127.0.0.1", port: 8000)
        let udp = SocketRecord(transport: .udp, family: "IPv4", address: "127.0.0.1", port: 8000)
        let server = activity(1, name: "Zulu", project: "/projects/Alpha", sockets: [tcp, tcp, udp])
        let browser = activity(2, name: "Alpha browser", project: "/projects/Alpha", kind: .browser, memory: nil)
        let system = activity(3, name: "Beta", project: "/projects/Beta", kind: .process, relevant: false)
        let unassigned = activity(4, name: "Unassigned", memory: nil, sockets: [tcp])
        let provider = MutableSnapshotProvider([server, browser, system, unassigned])
        let model = AppModel(provider: provider)
        defer { model.stopMonitoring() }
        model.setInterfaceVisible(true)
        try await refresh(model)
        #expect(model.relevantActivities.count == 3)
        #expect(model.portCount == 2) // Duplicate socket is counted once; a different owner counts separately.
        #expect(model.groups.map(\.id) == ["/projects/Alpha", "unassigned"])
        let group = try #require(model.groups.first)
        #expect(group.memoryBytes == 100)
        #expect(group.hasMissingMemory)
        #expect(model.groups.last?.memoryBytes == nil)
        model.expanded = []
        #expect(model.outlineRows.count == 2)
        model.filter = .all
        #expect(model.visibleActivities.map(\.id) == [browser.id, system.id, unassigned.id, server.id])
        #expect(model.outlineRows.count == 3)
        model.query = "8000"
        #expect(Set(model.visibleActivities.map(\.id)) == [server.id, unassigned.id])
        #expect(model.outlineRows.count == 5) // Two headers, two activities, and the Unassigned notice.
        model.query = "Beta"
        #expect(model.visibleActivities.map(\.id) == [system.id])
        model.query = ""
        model.filter = .automation
        #expect(model.visibleActivities.map(\.id) == [browser.id])
        #expect(model.outlineRows.count == 2) // Automation expands without changing stored disclosure state.
        #expect(model.expanded.isEmpty)
        model.filter = .all
        model.selected = server
        model.assignProject("/projects/Manual", to: server.id)
        #expect(model.selected?.association.path == "/projects/Manual")
        #expect(model.selectedIsRunning)
        model.query = "Manual"
        #expect(model.visibleActivities.map(\.id) == [server.id])
        #expect(model.groups.first?.name == "Manual")
        await provider.replace([browser, system, unassigned])
        try await refresh(model)
        #expect(model.groups.isEmpty)
        #expect(model.portCount == 1)
        #expect(!model.selectedIsRunning)
        #expect(model.selected?.id == server.id) // Last observed details survive exit.
        let reused = activity(1, name: "Replacement", project: "/projects/Beta", start: 2)
        await provider.replace([reused, browser, system, unassigned])
        try await refresh(model)
        model.query = "Replacement"
        #expect(model.visibleActivities.first?.association.path == "/projects/Beta")
        #expect(!model.selectedIsRunning)
    }

    @Test func refreshPreservesOrderExpansionAndProjectionAfterFailure() async throws {
        let alpha = activity(1, name: "Alpha", project: "/projects/A")
        let beta = activity(2, name: "Beta", project: "/projects/B")
        let provider = MutableSnapshotProvider([beta, alpha])
        let model = AppModel(provider: provider)
        defer { model.stopMonitoring() }
        model.setInterfaceVisible(true)
        try await refresh(model)
        model.expanded = ["/projects/A"]
        var renamed = alpha
        renamed.name = "Zulu"
        let added = activity(3, name: "A new activity", project: "/projects/A")
        await provider.replace([added, beta, renamed])
        try await refresh(model)
        #expect(model.visibleActivities.map(\.id) == [alpha.id, beta.id, added.id])
        #expect(model.groups.map(\.id) == ["/projects/A", "/projects/B"])
        #expect(model.expanded == ["/projects/A"])
        let rows = model.outlineRows.map(\.id)
        await provider.fail()
        try await refresh(model)
        #expect(model.scanError != nil)
        #expect(model.outlineRows.map(\.id) == rows)
        model.query = "Zulu"
        #expect(model.visibleActivities.map(\.id) == [alpha.id])
    }

    @Test func largeGroupHasIndividuallyIdentifiedRowsAndRetainsDisclosureAfterSearch() async throws {
        let activities = (0..<1_000).map { activity(Int32($0 + 100), name: "Activity \($0)") }
        let model = AppModel(provider: MutableSnapshotProvider(activities))
        defer { model.stopMonitoring() }
        model.setInterfaceVisible(true)
        try await refresh(model)
        model.expanded = []
        #expect(model.outlineRows.count == 1)
        model.toggle("unassigned")
        #expect(model.outlineRows.count == 1_002)
        #expect(Set(model.outlineRows.map(\.id)).count == 1_002)
        model.query = "Activity 999"
        #expect(model.outlineRows.count == 3)
        model.query = ""
        #expect(model.outlineRows.count == 1_002)
        model.toggle("unassigned")
        #expect(model.outlineRows.count == 1)
    }

    @Test func hiddenSnapshotsDeferProjectionAndReopeningUsesLatestState() async throws {
        let alpha = activity(1, name: "Alpha", project: "/projects/A")
        let beta = activity(2, name: "Beta", project: "/projects/B")
        let provider = MutableSnapshotProvider([alpha])
        let model = AppModel(provider: provider)
        defer { model.stopMonitoring() }
        try await refresh(model)
        #expect(model.activities.map(\.id) == [alpha.id])
        #expect(model.groups.isEmpty) // No presentation has been needed yet.
        model.setInterfaceVisible(true)
        #expect(model.visibleActivities.map(\.id) == [alpha.id])
        #expect(model.expanded == ["/projects/A"])
        model.selected = alpha
        model.setInterfaceVisible(false)
        await provider.replace([beta])
        try await refresh(model)
        #expect(model.activities.map(\.id) == [beta.id])
        #expect(!model.selectedIsRunning)
        #expect(model.visibleActivities.map(\.id) == [alpha.id]) // Last presentation is retained, not rebuilt.
        #expect(model.expanded.isEmpty) // Departed projects do not accumulate disclosure state.
        model.query = "Beta"
        model.filter = .all
        #expect(model.visibleActivities.map(\.id) == [alpha.id])
        await provider.fail()
        try await refresh(model)
        #expect(model.scanError != nil)
        model.setInterfaceVisible(true)
        #expect(model.visibleActivities.map(\.id) == [beta.id])
        #expect(model.outlineRows.count == 2)
        #expect(model.selected?.id == alpha.id)
        model.query = ""
        model.expanded = ["/projects/B"]
        model.query = "no match"
        #expect(model.expanded == ["/projects/B"]) // Search must not erase an observed project's state.
        model.query = ""
        #expect(model.outlineRows.count == 2)
    }

    @Test func sessionLabelsAreSearchableWithoutDuplicatingResourcesOrRetainingLostEvidence() async throws {
        var alpha = activity(41, name: "agent-browser · alpha", project: "/projects/A", kind: .browser)
        alpha.automationSession = .init(name: "alpha", namespace: "worktree-one", version: "0.39.4")
        var beta = activity(42, name: "agent-browser · alpha", project: "/projects/A", kind: .browser)
        beta.automationSession = .init(name: "alpha", namespace: "worktree-two", version: "0.39.4")
        let provider = MutableSnapshotProvider([alpha, beta])
        let model = AppModel(provider: provider)
        defer { model.stopMonitoring() }
        model.setInterfaceVisible(true)
        try await refresh(model)
        model.filter = .automation
        #expect(model.visibleActivities.count == 2)
        #expect(model.groups.first?.memoryBytes == 200)
        model.query = "worktree-two"
        #expect(model.visibleActivities.map(\.id) == [beta.id])
        model.selected = beta
        beta.automationSession = nil
        beta.name = "Headless browser"
        await provider.replace([alpha, beta])
        try await refresh(model)
        #expect(model.visibleActivities.isEmpty)
        #expect(model.selected?.automationSession == nil)
        #expect(model.selectedIsRunning)
        model.query = ""
        #expect(model.visibleActivities.count == 2)
    }
}
