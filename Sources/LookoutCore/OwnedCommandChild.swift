import Foundation
import CProcess
import Darwin

/// Confined to CommandRunner's worker. The notification callback never reaps or signals.
/// Keeping all wait/signal calls here prevents automatic reaping from freeing a PID
/// between an ownership check and a signal. This is not a monitored-process API.
final class OwnedCommandChild {
    private let handle: OpaquePointer

    init(executable: String, arguments: [String], output: Int32, error: Int32) throws {
        let strings = [executable] + arguments
        guard strings.allSatisfy({ !$0.utf8.contains(0) }) else { throw CollectionError.commandFailed }
        var argv = strings.map { strdup($0) }
        defer { argv.forEach { free($0) } }
        guard argv.allSatisfy({ $0 != nil }) else { throw CollectionError.commandFailed }
        argv.append(nil)
        var child: OpaquePointer?
        let result = executable.withCString { executable in
            argv.withUnsafeBufferPointer { lo_child_spawn(executable, $0.baseAddress, output, error, &child) }
        }
        guard result == 0, let child else { throw CollectionError.commandFailed }
        handle = child
    }

    var pid: Int32 { lo_child_pid(handle) }
    var status: Int32 { lo_child_status(handle) }

    func isRunning() throws -> Bool {
        let result = lo_child_poll(handle)
        guard result >= 0 else { throw CollectionError.commandFailed }
        return result == 0
    }

    @discardableResult func signal(_ signal: Int32) -> Int32 { lo_child_signal(handle, signal) }

    func waitUntilExit() throws {
        guard lo_child_wait(handle) == 0 else { throw CollectionError.commandFailed }
    }

    deinit { lo_child_destroy(handle) }
}
