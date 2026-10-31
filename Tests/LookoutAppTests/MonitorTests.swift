import Foundation
import Testing
@testable import LookoutCore
@testable import Lookout

private actor SequenceProvider: SnapshotProvider {
    private var calls = 0
    func scan() async throws -> Snapshot {
        calls += 1
        try await Task.sleep(for: .milliseconds(20))
        if calls > 1 { throw CollectionError.timedOut }
        return Snapshot(activities: [], capturedAt: Date(timeIntervalSince1970: 1_000), scanDuration: 0.1, warnings: [])
    }
    var count: Int { calls }
}

@MainActor struct MonitorTests {
    @Test func failureRetainsSnapshotAndRefreshDoesNotOverlap() async throws {
        let provider = SequenceProvider(), model = AppModel(provider: provider)
        defer { model.stopMonitoring() }
        model.refresh()
        model.refresh()
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await provider.count == 1)
        let date = try #require(model.snapshot?.capturedAt)
        #expect(model.scanError == nil)
        model.refresh()
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await provider.count == 2)
        #expect(model.snapshot?.capturedAt == date)
        #expect(model.scanError?.contains("timed out") == true)
        #expect(model.isScanning == false)
    }
    @Test func openingPopoverRefreshesAnOldCachedSnapshot() async throws {
        let provider = SequenceProvider()
        var clock = 0.0
        let model = AppModel(provider: provider, uptime: { clock })
        defer { model.stopMonitoring() }
        model.refresh()
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(await provider.count == 1)
        clock = 100
        model.setInterfaceVisible(true)
        for _ in 0..<500 {
            if await provider.count > 1 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await provider.count == 2)
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.snapshot != nil)
    }

    @Test func stoppingDuringAScanCannotRearmMonitoring() async throws {
        let provider = SequenceProvider()
        var clock = 0.0
        let model = AppModel(provider: provider, uptime: { clock })
        model.refresh()
        model.stopMonitoring()
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        clock = 100
        model.setInterfaceVisible(true)
        model.refresh()
        try await Task.sleep(for: .milliseconds(350))
        #expect(await provider.count == 1)
        #expect(model.snapshot != nil)
    }

    @Test func diagnosticSummaryExcludesPrivateFieldsAndErrors() {
        let privateValue = "PRIVATE_SENTINEL_" + UUID().uuidString
        var activity = Activity(identity: .init(pid: 999, startMicroseconds: 1, boot: 2), parentPID: nil,
            ownerID: nil, name: privateValue, executable: privateValue, command: privateValue,
            workingDirectory: privateValue, kind: .worker, isRelevant: true, memoryBytes: nil,
            cpuPercent: nil, cpuNanoseconds: nil, firstSeen: Date(), sockets: [],
            association: .init(path: privateValue, confidence: .detected, reason: privateValue))
        activity.automationSession = .init(name: privateValue, namespace: privateValue, version: "0.39.4")
        var discovery = AgentBrowserDiscoverySummary()
        discovery.verifiedDaemons = 1
        let snapshot = Snapshot(activities: [activity], capturedAt: Date(), scanDuration: 0.25, warnings: [privateValue], agentBrowserDiscovery: discovery)
        let summary = DiagnosticSummary.make(snapshot: snapshot, isScanning: false, scanError: privateValue, openInterval: 3, closedInterval: 30)
        #expect(!summary.contains(privateValue))
        #expect(summary.contains("last scan failed"))
        #expect(summary.contains("Processes: 1; relevant: 1"))
        #expect(summary.contains("0.250 s"))
        #expect(summary.contains("Agent-browser daemons: 1"))
    }

}
