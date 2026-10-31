import Foundation
import Darwin
import Testing
@testable import LookoutCore

struct AgentBrowserIntegrationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_AGENT_BROWSER_FIXTURE_ROOT"] != nil))
    func twoDisposableSessionDaemonsAreIdentifiedWithoutCommandsOrMetadataChanges() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["LOOKOUT_AGENT_BROWSER_FIXTURE_ROOT"])
        let root = URL(fileURLWithPath: path)
        let directory = root.appendingPathComponent("namespaces/lookout-fixture/run")
        let files = ["lookout-alpha.pid", "lookout-beta.pid", "lookout-alpha.version", "lookout-beta.version"]
        let before = try files.map { try Data(contentsOf: directory.appendingPathComponent($0)) }
        let expectedPIDs = try files.prefix(2).map { file in
            try #require(Int32(String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let collector = SystemCollector(agentBrowserDirectories: [root])
        let first = try await collector.scan()
        let second = try await collector.scan()
        let sessions = first.activities.filter { $0.automationSession != nil }
        #expect(sessions.count == 2)
        #expect(Set(sessions.map { $0.identity.pid }) == Set(expectedPIDs))
        #expect(Set(sessions.compactMap { $0.automationSession?.name }) == ["lookout-alpha", "lookout-beta"])
        #expect(sessions.allSatisfy { $0.kind == .browser && $0.id.isVerified && $0.ownerID == getuid() })
        #expect(Set(sessions.map(\.id)) == Set(second.activities.filter { $0.automationSession != nil }.map(\.id)))
        #expect(second.agentBrowserDiscovery?.verifiedDaemons == 2)
        #expect(try files.map { try Data(contentsOf: directory.appendingPathComponent($0)) } == before)
        for activity in sessions {
            let controller = ProcessStopController()
            await #expect(throws: StopFailure.self) { _ = try await controller.prepare(activity) }
        }
    }
}
