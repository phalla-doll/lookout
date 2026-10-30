import Foundation
import Testing
@testable import LookoutCore

private actor SocketFixture {
    var shouldFail = false
    func fail(_ value: Bool) { shouldFail = value }
    func scan() throws -> CommandResult {
        if shouldFail { throw CollectionError.socketsUnavailable }
        return CommandResult(data: Data(), status: 0, hadStandardError: false)
    }
}

struct CollectorRetentionTests {
    @Test func failedScansDoNotCommitFirstSeenHistory() async throws {
        let socket = SocketFixture()
        await socket.fail(true)
        let collector = SystemCollector(collectSockets: { try await socket.scan() })
        for _ in 0..<3 {
            await #expect(throws: CollectionError.self) { _ = try await collector.scan() }
            #expect(await collector.retainedFirstSeenCount == 0)
        }
        await socket.fail(false)
        let first = try await collector.scan()
        #expect(await collector.retainedFirstSeenCount == first.processCount)
        let retained = await collector.retainedFirstSeenCount
        await socket.fail(true)
        await #expect(throws: CollectionError.self) { _ = try await collector.scan() }
        #expect(await collector.retainedFirstSeenCount == retained)
        await socket.fail(false)
        let second = try await collector.scan()
        let dates = Dictionary(uniqueKeysWithValues: first.activities.map { ($0.id, $0.firstSeen) })
        for activity in second.activities {
            if let date = dates[activity.id] { #expect(activity.firstSeen == date) }
        }
        #expect(await collector.retainedFirstSeenCount == second.processCount)
    }

    @Test func sharedCommandProcessingPreservesClassificationAndNames() {
        let cases: [(String, String?, [String], ActivityKind, Bool, String)] = [
            ("node", "/opt/bin/node", ["node", "/app/vite/bin/vite.js"], .worker, true, "Vite dev server"),
            ("node", "/opt/bin/node", ["node", "next", "dev"], .worker, true, "Next.js server"),
            ("python3", nil, ["python3", "-m", "http.server"], .worker, true, "Python web server"),
            ("python3", "/opt/bin/python3.14", ["python3", "-m", "uvicorn"], .worker, true, "Python API server"),
            ("node", "/opt/bin/node", ["node", "/app/mcp/server.js"], .worker, true, "MCP server"),
            ("Chrome", "/Applications/Chrome", ["Chrome", "--HEADLESS"], .browser, true, "Headless browser"),
            ("Chrome", "/Applications/Chrome", ["Chrome"], .process, false, "Chrome"),
            ("redis-server", "/opt/bin/redis-server", [], .database, true, "redis-server"),
            ("agent-browser", "/opt/bin/agent-browser", [], .browser, true, "Headless browser"),
            ("Process 42", nil, [], .process, false, "Process 42")
        ]
        for (name, executable, arguments, kind, relevant, display) in cases {
            let result = ProcessDescription(name: name, executable: executable, arguments: arguments)
            #expect(result.kind == kind)
            #expect(result.isRelevant == relevant)
            #expect(result.name == display)
        }
    }
}
