import Foundation
import Testing
import LookoutCore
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
        model.setPopoverOpen(true)
        for _ in 0..<500 {
            if await provider.count > 1 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(await provider.count == 2)
        for _ in 0..<500 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.snapshot != nil)
    }

}
