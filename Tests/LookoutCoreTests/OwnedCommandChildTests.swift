import Foundation
import Testing
import Darwin
@testable import LookoutCore

struct OwnedCommandChildTests {
    private func spawn(_ script: String) throws -> OwnedCommandChild {
        let sink = open("/dev/null", O_WRONLY)
        guard sink > STDERR_FILENO else { throw CollectionError.commandFailed }
        defer { close(sink) }
        return try OwnedCommandChild(executable: "/usr/bin/python3", arguments: ["-c", script], output: sink, error: sink)
    }

    @Test func reapedHandleCannotSignalAgainAndSiblingSurvives() throws {
        let sibling = try spawn("import time; time.sleep(20)")
        let exited = try spawn("raise SystemExit(23)")
        try exited.waitUntilExit()
        #expect(exited.status == 23)
        #expect(try !exited.isRunning())
        #expect(exited.signal(SIGTERM) == ESRCH)
        #expect(exited.signal(SIGKILL) == ESRCH)
        // Repeat reads/waits cannot revive a spent handle.
        try exited.waitUntilExit()
        #expect(try !exited.isRunning())
        #expect(try sibling.isRunning())
        #expect(sibling.signal(SIGTERM) == 0)
        try sibling.waitUntilExit()
        #expect(sibling.status == SIGTERM)
    }

    @Test func exitBeforeSignalStillBelongsToUnreapedHandle() async throws {
        let child = try spawn("raise SystemExit(0)")
        // Observe without waitpid: the child may exit before cleanup signals it,
        // but its PID is still reserved until this handle collects that exit.
        try await Task.sleep(for: .milliseconds(200))
        #expect([0, ESRCH].contains(child.signal(SIGTERM)))
        try child.waitUntilExit()
        #expect(try !child.isRunning())
        #expect(child.signal(SIGKILL) == ESRCH)
    }

    @Test func rejectsUnsupportedSignalsWithoutAffectingChild() throws {
        let child = try spawn("import time; time.sleep(20)")
        #expect(child.signal(SIGSTOP) == EINVAL)
        #expect(child.signal(0) == EINVAL)
        #expect(try child.isRunning())
        child.signal(SIGTERM)
        try child.waitUntilExit()
    }

    @Test func droppingLiveHandleKillsAndReapsOnlyItsChild() throws {
        var child: OwnedCommandChild? = try spawn("import time; time.sleep(20)")
        let pid = try #require(child?.pid)
        child = nil
        var status: Int32 = 0
        #expect(waitpid(pid, &status, WNOHANG) == -1)
        #expect(errno == ECHILD)
    }

    @Test func unexpectedReapingFailsClosed() throws {
        let child = try spawn("raise SystemExit(0)")
        var status: Int32 = 0
        // Deliberately violate exclusive ownership to exercise its error path.
        #expect(waitpid(child.pid, &status, 0) == child.pid)
        do {
            _ = try child.isRunning()
            Issue.record("Expected a wait error after external reaping")
        } catch CollectionError.commandFailed { }
        #expect(child.signal(SIGTERM) == ESRCH)
        #expect(child.signal(SIGKILL) == ESRCH)
    }

    @Test func fastExitChurnRetainsCorrectStatuses() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for code in 0..<24 {
                group.addTask {
                    let result = try await CommandRunner.run("/bin/sh", arguments: ["-c", "exit \(code)"])
                    #expect(result.status == Int32(code))
                    #expect(result.data.isEmpty)
                }
            }
            try await group.waitForAll()
        }
    }

    @Test func spawnFailuresAndEmbeddedNULAreSanitized() async throws {
        for (executable, arguments) in [("/lookout-missing-executable", []), ("/usr/bin/printf", ["bad\0argument"])] {
            do {
                _ = try await CommandRunner.run(executable, arguments: arguments)
                Issue.record("Invalid command unexpectedly launched")
            } catch CollectionError.commandFailed { }
        }
    }
}
