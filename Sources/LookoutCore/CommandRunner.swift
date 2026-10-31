import Foundation
import Darwin

public struct CommandResult: Sendable {
    public let data: Data
    public let status: Int32
    public let hadStandardError: Bool
}

public enum CommandRunner {
    public static func run(_ executable: String, arguments: [String], timeout: TimeInterval = 4, limit: Int = 4_194_304) async throws -> CommandResult {
        let wakeup = try CommandWakeup()
        defer { wakeup.close() }
        let worker = Task.detached(priority: .utility) {
            try runSync(executable, arguments: arguments, timeout: timeout, limit: limit, wakeup: wakeup)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
            wakeup.signal()
        }
    }

    private static func runSync(_ executable: String, arguments: [String], timeout: TimeInterval, limit: Int, wakeup: CommandWakeup) throws -> CommandResult {
        try Task.checkCancellation()
        guard timeout.isFinite, timeout > 0, limit >= 0 else { throw CollectionError.commandFailed }
        let pipe = Pipe(), errorPipe = Pipe()
        let fd = pipe.fileHandleForReading.fileDescriptor
        let errorFD = errorPipe.fileHandleForReading.fileDescriptor
        defer {
            try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close()
            try? errorPipe.fileHandleForReading.close(); try? errorPipe.fileHandleForWriting.close()
        }
        guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) != -1,
              fcntl(errorFD, F_SETFL, fcntl(errorFD, F_GETFL) | O_NONBLOCK) != -1 else { throw CollectionError.commandFailed }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let process = try OwnedCommandChild(executable: executable, arguments: arguments,
            output: pipe.fileHandleForWriting.fileDescriptor, error: errorPipe.fileHandleForWriting.fileDescriptor)
        let exitNotification = DispatchSource.makeProcessSource(identifier: process.pid, eventMask: .exit, queue: .global(qos: .utility))
        exitNotification.setEventHandler { wakeup.signal() }
        exitNotification.activate()
        defer { exitNotification.cancel() }
        // Closing our writers makes child EOF observable, including when it emits no output.
        try? pipe.fileHandleForWriting.close()
        try? errorPipe.fileHandleForWriting.close()
        var descriptors = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
                           pollfd(fd: errorFD, events: Int16(POLLIN), revents: 0),
                           pollfd(fd: wakeup.descriptor, events: Int16(POLLIN), revents: 0)]
        var hadError = false
        var output = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
        do {
            while true {
                try Task.checkCancellation()
                if descriptors.prefix(2).allSatisfy({ $0.fd < 0 }) {
                    if try !process.isRunning() { break }
                }
                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0 else { throw CollectionError.timedOut }
                // Cancellation and child exit signal the third pipe, so no periodic wakeups are needed.
                let waitMS = Int32(max(1, min(Double(Int32.max), ceil(remaining * 1000))))
                let ready = poll(&descriptors, nfds_t(descriptors.count), waitMS)
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw CollectionError.commandFailed
                }
                for index in descriptors.indices where descriptors[index].fd >= 0 && descriptors[index].revents != 0 {
                    guard descriptors[index].revents & Int16(POLLNVAL | POLLERR) == 0 else { throw CollectionError.commandFailed }
                    let count = read(descriptors[index].fd, &buffer, buffer.count)
                    if count > 0 {
                        if index == 0 {
                            guard count <= limit - output.count else { throw CollectionError.outputTooLarge }
                            output.append(contentsOf: buffer.prefix(count))
                        } else if index == 1 { hadError = true }
                    } else if count == 0 { descriptors[index].fd = -1 }
                    else if errno != EAGAIN && errno != EINTR { throw CollectionError.commandFailed }
                }
            }
        } catch {
            stopOwnedChild(process)
            throw error
        }
        try process.waitUntilExit()
        return CommandResult(data: output, status: process.status, hadStandardError: hadError)
    }

    private static func stopOwnedChild(_ process: OwnedCommandChild) {
        // Only collection helpers created by this runner are terminated, never monitored activities.
        if (try? process.isRunning()) == true {
            process.signal(SIGTERM)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.2
            while (try? process.isRunning()) == true && ProcessInfo.processInfo.systemUptime < deadline { usleep(10_000) }
            process.signal(SIGKILL)
        }
        try? process.waitUntilExit()
    }
}

/// Serializes the rare cross-thread writes with close, including a late termination callback.
private final class CommandWakeup: @unchecked Sendable {
    private let pipe = Pipe()
    private let lock = NSLock()
    private var closed = false
    var descriptor: Int32 { pipe.fileHandleForReading.fileDescriptor }

    init() throws {
        for handle in [pipe.fileHandleForReading, pipe.fileHandleForWriting] {
            let fd = handle.fileDescriptor
            guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) != -1 else { throw CollectionError.commandFailed }
        }
    }

    func signal() {
        lock.withLock {
            guard !closed else { return }
            var byte: UInt8 = 1
            _ = write(pipe.fileHandleForWriting.fileDescriptor, &byte, 1)
        }
    }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
        }
    }

    deinit { close() }
}
