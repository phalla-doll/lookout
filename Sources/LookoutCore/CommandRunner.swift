import Foundation
import Darwin

public struct CommandResult: Sendable {
    public let data: Data
    public let status: Int32
    public let hadStandardError: Bool
}

public enum CommandRunner {
    public static func run(_ executable: String, arguments: [String], timeout: TimeInterval = 4, limit: Int = 4_194_304) async throws -> CommandResult {
        try await Task.detached(priority: .utility) {
            try runSync(executable, arguments: arguments, timeout: timeout, limit: limit)
        }.value
    }

    private static func runSync(_ executable: String, arguments: [String], timeout: TimeInterval, limit: Int) throws -> CommandResult {
        let process = Process(), pipe = Pipe(), errorPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = errorPipe
        let fd = pipe.fileHandleForReading.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let errorFD = errorPipe.fileHandleForReading.fileDescriptor
        _ = fcntl(errorFD, F_SETFL, fcntl(errorFD, F_GETFL) | O_NONBLOCK)
        defer {
            try? pipe.fileHandleForReading.close(); try? pipe.fileHandleForWriting.close()
            try? errorPipe.fileHandleForReading.close(); try? errorPipe.fileHandleForWriting.close()
        }
        do { try process.run() } catch { throw CollectionError.commandFailed }
        // Closing our writer lets EOF accurately reflect the collector child exiting.
        try? pipe.fileHandleForWriting.close()
        try? errorPipe.fileHandleForWriting.close()
        let began = ProcessInfo.processInfo.systemUptime
        var hadError = false
        var output = Data(), buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let errorCount = read(errorFD, &buffer, buffer.count)
            if errorCount > 0 { hadError = true }
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                output.append(contentsOf: buffer.prefix(count))
                if output.count > limit { stopOwnedChild(process); throw CollectionError.outputTooLarge }
            } else if count == 0 && errorCount <= 0 && !process.isRunning {
                break
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                stopOwnedChild(process); throw CollectionError.commandFailed
            }
            if ProcessInfo.processInfo.systemUptime - began > timeout {
                stopOwnedChild(process); throw CollectionError.timedOut
            }
            if count <= 0 { usleep(5_000) }
        }
        process.waitUntilExit()
        return CommandResult(data: output, status: process.terminationStatus, hadStandardError: hadError)
    }

    private static func stopOwnedChild(_ process: Process) {
        // This runner only creates short-lived collection helpers, never user targets.
        if process.isRunning { process.terminate() }
    }
}
