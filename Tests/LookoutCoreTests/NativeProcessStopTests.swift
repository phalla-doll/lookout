import Foundation
import Testing
import Darwin
import CProcess
@testable import LookoutCore

private final class StopFixture {
    let directory: URL
    let child: OwnedCommandChild
    let ready: URL
    var trigger: URL { directory.appendingPathComponent("exec") }

    init(ignoreTermination: Bool = false, execOnTrigger: Bool = false) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ready = directory.appendingPathComponent("ready")
        let sink = open("/dev/null", O_WRONLY)
        defer { if sink >= 0 { close(sink) } }
        let script = """
        import os,signal,socket,sys,time,json
        if sys.argv[3]=='ignore': signal.signal(signal.SIGTERM,signal.SIG_IGN)
        s=socket.socket(); s.bind(('127.0.0.1',0)); s.listen()
        with open(sys.argv[1],'w') as f: json.dump({'port':s.getsockname()[1]},f)
        end=time.monotonic()+20
        while time.monotonic()<end:
            if sys.argv[4]=='exec' and os.path.exists(sys.argv[2]):
                os.execv(sys.executable,[sys.executable,'-c','import time; time.sleep(20)'])
            time.sleep(0.005)
        """
        child = try OwnedCommandChild(executable: "/usr/bin/python3",
            arguments: ["-c", script, ready.path, directory.appendingPathComponent("exec").path,
                        ignoreTermination ? "ignore" : "normal", execOnTrigger ? "exec" : "noexec"], output: sink, error: sink)
    }

    func waitUntilReady() async throws {
        for _ in 0..<500 {
            if let data = try? Data(contentsOf: ready), (try? JSONSerialization.jsonObject(with: data)) != nil { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw StopFailure.inspectionUnavailable
    }

    func activity() throws -> Activity {
        var info = lo_process_info()
        guard lo_read_process(child.pid, &info) != 0, info.flags & 1 != 0 else { throw StopFailure.inspectionUnavailable }
        var result = stopTestActivity(pid: child.pid)
        result.identity = .init(pid: child.pid, startMicroseconds: info.start_seconds * 1_000_000 + info.start_microseconds, boot: lo_boot_identity())
        result.ownerID = info.uid
        result.executable = withUnsafeBytes(of: info.executable) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return result
    }

    func listenerIsOpen() throws -> Bool {
        let data = try Data(contentsOf: ready)
        let record = try #require(JSONSerialization.jsonObject(with: data) as? [String: Int])
        let port = try #require(record["port"])
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

struct NativeProcessStopTests {
    @Test func kernelRejectsAnIncorrectGenerationWithoutSignallingFixture() async throws {
        let fixture = try StopFixture()
        try await fixture.waitUntilReady()
        // A prepared target proves this host supplies a nonzero generation.
        let target = try NativeProcessStopBackend().prepare(fixture.activity())
        #expect(target.observe() == .running)
        let library = try #require(dlopen(nil, RTLD_NOW))
        defer { dlclose(library) }
        let symbol = try #require(dlsym(library, "proc_signal_with_audittoken"))
        typealias AuditSignal = @convention(c) (UnsafeMutablePointer<audit_token_t>, Int32) -> Int32
        let send = unsafeBitCast(symbol, to: AuditSignal.self)
        var token = audit_token_t()
        token.val.5 = UInt32(fixture.child.pid)
        token.val.7 = 0 // Intentionally wrong, never the reviewed generation.
        #expect(send(&token, SIGTERM) == ESRCH)
        #expect(try fixture.child.isRunning())
        #expect(try fixture.listenerIsOpen())
    }
    @Test func ordinaryStopVerifiesExitAndListenerClosureAndPreservesSibling() async throws {
        let selected = try StopFixture(), sibling = try StopFixture()
        try await selected.waitUntilReady(); try await sibling.waitUntilReady()
        #expect(try selected.listenerIsOpen())
        let controller = ProcessStopController()
        let review = try await controller.prepare(selected.activity())
        #expect(try selected.child.isRunning()) // Preparing never sends SIGTERM.
        #expect(try await controller.requestStop(review) == .stopped)
        #expect(try !selected.listenerIsOpen())
        #expect(try sibling.listenerIsOpen())
        #expect(try sibling.child.isRunning())
        try selected.child.waitUntilExit()
    }

    @Test func resistantProcessRequiresSeparateExplicitForceRequest() async throws {
        let fixture = try StopFixture(ignoreTermination: true)
        try await fixture.waitUntilReady()
        let controller = ProcessStopController(backend: NativeProcessStopBackend(), waitDuration: .milliseconds(100))
        let review = try await controller.prepare(fixture.activity())
        await #expect(throws: StopFailure.forceUnavailable) { try await controller.requestForceQuit(review) }
        #expect(try await controller.requestStop(review) == .stillRunning)
        #expect(try fixture.child.isRunning())
        #expect(try fixture.listenerIsOpen())
        #expect(try await controller.requestForceQuit(review) == .stopped)
        try fixture.child.waitUntilExit()
        #expect(fixture.child.status == SIGKILL)
    }

    @Test func execInSamePIDInvalidatesReviewWithoutStoppingNewExecutable() async throws {
        let fixture = try StopFixture(execOnTrigger: true)
        try await fixture.waitUntilReady()
        let target = try NativeProcessStopBackend().prepare(fixture.activity())
        try Data().write(to: fixture.trigger)
        var changed = false
        for _ in 0..<500 {
            if target.observe() == .changed { changed = true; break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(changed)
        #expect(throws: StopFailure.identityChanged) { try target.send(.terminate) }
        #expect(try fixture.child.isRunning())
    }

    @Test func staleIdentityAndOwnershipAreRejectedWithoutSignals() async throws {
        let fixture = try StopFixture()
        try await fixture.waitUntilReady()
        let activity = try fixture.activity()
        for (start, boot, uid, path) in [
            (activity.identity.startMicroseconds! + 1, activity.identity.boot, getuid(), activity.executable!),
            (activity.identity.startMicroseconds!, activity.identity.boot + 1, getuid(), activity.executable!),
            (activity.identity.startMicroseconds!, activity.identity.boot, getuid() + 1, activity.executable!),
            (activity.identity.startMicroseconds!, activity.identity.boot, getuid(), "/opt/homebrew/bin/node")
        ] {
            var handle: OpaquePointer?
            let result = path.withCString { lo_stop_prepare(fixture.child.pid, start, boot, uid, $0, &handle) }
            #expect(result != 0)
            #expect(handle == nil)
            if let handle { lo_stop_release(handle) }
        }
        #expect(try fixture.child.isRunning())
    }

    @Test func selfAndInvalidPIDsAreRejectedByNativeBoundary() {
        for pid in [Int32(-1), 0, 1] {
            var handle: OpaquePointer?
            let code = lo_stop_prepare(pid, 1, lo_boot_identity(), getuid(), "/usr/bin/python3", &handle)
            #expect(code == EINVAL)
            #expect(handle == nil)
            if let handle { lo_stop_release(handle) }
        }
        for pid in [getpid(), getppid()] {
            var info = lo_process_info()
            #expect(lo_read_process(pid, &info) != 0)
            let path = withUnsafeBytes(of: info.executable) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            var handle: OpaquePointer?
            let code = path.withCString {
                lo_stop_prepare(pid, info.start_seconds * 1_000_000 + info.start_microseconds,
                                lo_boot_identity(), getuid(), $0, &handle)
            }
            // Use the correct start and path so identity mismatch cannot mask
            // a broken self/ancestor protection rule.
            #expect(code == EACCES)
            #expect(handle == nil)
            if let handle { lo_stop_release(handle) }
        }
    }

    @Test func ownedSystemExecutableIsStillBlocked() throws {
        let sink = open("/dev/null", O_WRONLY)
        defer { close(sink) }
        let child = try OwnedCommandChild(executable: "/bin/sleep", arguments: ["20"], output: sink, error: sink)
        var info = lo_process_info()
        #expect(lo_read_process(child.pid, &info) != 0)
        let path = withUnsafeBytes(of: info.executable) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        var handle: OpaquePointer?
        let code = path.withCString {
            lo_stop_prepare(child.pid, info.start_seconds * 1_000_000 + info.start_microseconds,
                            lo_boot_identity(), getuid(), $0, &handle)
        }
        #expect(code == EACCES)
        #expect(handle == nil)
        if let handle { lo_stop_release(handle) }
        #expect(try child.isRunning())
    }
}
