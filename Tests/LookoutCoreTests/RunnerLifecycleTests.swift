import Foundation
import Testing
import Darwin
@testable import LookoutCore

struct RunnerLifecycleTests {
    private func withResistantHelper(timeout: TimeInterval, cancel: Bool) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var ownedPID: Int32?
        defer {
            // Never signal a cached PID after the runner has reaped it. The fixture
            // exits on its own after 20 seconds if cleanup regresses.
            try? FileManager.default.removeItem(at: file)
        }
        let script = "import os,signal,sys,time; signal.signal(signal.SIGTERM,signal.SIG_IGN); open(sys.argv[1],'w').write(str(os.getpid())); time.sleep(20)"
        let task = Task { try await CommandRunner.run("/usr/bin/python3", arguments: ["-c", script, file.path], timeout: timeout) }
        for _ in 0..<500 {
            if let text = try? String(contentsOf: file, encoding: .utf8), let pid = Int32(text) { ownedPID = pid; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        guard ownedPID != nil else {
            task.cancel()
            _ = try? await task.value
            Issue.record("Disposable helper did not initialize")
            return
        }
        let began = ProcessInfo.processInfo.systemUptime
        if cancel { task.cancel() }
        do {
            _ = try await task.value
            Issue.record("Expected helper timeout or cancellation")
        } catch is CancellationError {
            #expect(cancel)
        } catch CollectionError.timedOut {
            #expect(!cancel)
        }
        #expect(ProcessInfo.processInfo.systemUptime - began < 4)
        let pid = try #require(ownedPID)
        #expect(kill(pid, 0) == -1)
        #expect(errno == ESRCH)
    }

    @Test func timeoutKillsAndReapsHelperIgnoringTermination() async throws {
        try await withResistantHelper(timeout: 2, cancel: false)
    }

    @Test func cancellationKillsAndReapsHelperIgnoringTermination() async throws {
        try await withResistantHelper(timeout: 20, cancel: true)
    }

    @Test func outputLimitKillsAndReapsHelperIgnoringTermination() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let script = "import os,signal,sys,time; signal.signal(signal.SIGTERM,signal.SIG_IGN); open(sys.argv[1],'w').write(str(os.getpid())); os.write(1,b'x'*4096); time.sleep(20)"
        do {
            _ = try await CommandRunner.run("/usr/bin/python3", arguments: ["-c", script, file.path], limit: 128)
            Issue.record("Expected output limit failure")
        } catch CollectionError.outputTooLarge { }
        let pid = try #require(Int32(String(contentsOf: file, encoding: .utf8)))
        var status: Int32 = 0
        #expect(waitpid(pid, &status, WNOHANG) == -1)
        #expect(errno == ECHILD)
        #expect(kill(pid, 0) == -1)
        #expect(errno == ESRCH)
    }

    @Test func drainsBothPipesWithoutLosingOutput() async throws {
        let script = "import os; os.write(2,b'e'*200000); os.write(1,b'a'*200000)"
        let result = try await CommandRunner.run("/usr/bin/python3", arguments: ["-c", script])
        #expect(result.status == 0)
        #expect(result.hadStandardError)
        #expect(result.data == Data(repeating: 97, count: 200_000))
        let empty = try await CommandRunner.run("/usr/bin/true", arguments: [])
        #expect(empty.data.isEmpty)
        #expect(!empty.hadStandardError)
    }

    @Test func closingPipesDoesNotReturnBeforeChildExit() async throws {
        let result = try await CommandRunner.run("/usr/bin/python3", arguments: ["-c", "import os,time; os.close(1); os.close(2); time.sleep(0.1)"])
        #expect(result.status == 0)
        #expect(result.data.isEmpty)
    }
}
