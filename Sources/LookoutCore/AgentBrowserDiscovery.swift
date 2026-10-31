import Foundation
import Darwin
import CProcess

/// Only these bounded display fields leave discovery. Config, restore state, and argv are not read here.
public struct AutomationSession: Hashable, Sendable, Codable {
    public let name: String
    public let namespace: String?
    public let version: String
    public var label: String { namespace.map { "\($0) / \(name)" } ?? name }

    init(name: String, namespace: String?, version: String) {
        self.name = name; self.namespace = namespace; self.version = version
    }
}

public struct AgentBrowserDiscoverySummary: Sendable, Codable {
    public var verifiedDaemons = 0
    public var rejectedRecords = 0
    public var unavailableDirectories = 0
    public var limitReached = false
    public var isLimited: Bool { rejectedRecords > 0 || unavailableDirectories > 0 || limitReached }
    public var notice: String {
        isLimited
            ? "Some agent-browser session records could not be verified. Generic process details remain available."
            : "Session labels identify verified agent-browser daemons. Browser and helper membership is unavailable."
    }
}

struct AgentBrowserDiscovery: Sendable {
    typealias PeerCheck = @Sendable (String, Activity, Int32) -> Bool
    var roots: [URL]
    var entryLimit = 2_048
    var probeLimit = 32
    var timeLimit: TimeInterval = 0.2
    var checkPeer: PeerCheck = Self.nativePeer

    static var defaultRoots: [URL] {
        let environment = ProcessInfo.processInfo.environment
        // Only Lookout's own configuration environment is consulted, never another process's environment.
        if let explicit = environment["AGENT_BROWSER_SOCKET_DIR"], explicit.hasPrefix("/") {
            return [URL(fileURLWithPath: explicit)]
        }
        if let runtime = environment["XDG_RUNTIME_DIR"], runtime.hasPrefix("/") {
            return [URL(fileURLWithPath: runtime).appendingPathComponent("agent-browser")]
        }
        return [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agent-browser")]
    }

    static func nativePeer(_ path: String, _ activity: Activity, _ timeout: Int32) -> Bool {
        guard let start = activity.identity.startMicroseconds, let uid = activity.ownerID,
              let executable = activity.executable else { return false }
        return path.withCString { socket in
            executable.withCString { executable in
                lo_socket_peer_matches(socket, activity.id.pid, start, activity.id.boot, uid, executable, timeout) == 1
            }
        }
    }

    static func safeComponent(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 64 && text != "." && text != ".." &&
        text.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) }
    }

    func scan(_ activities: [Activity]) throws -> (sessions: [ProcessIdentity: AutomationSession], summary: AgentBrowserDiscoverySummary) {
        try Task.checkCancellation()
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, timeLimit)
        var summary = AgentBrowserDiscoverySummary(), entriesLeft = max(0, entryLimit), probes = 0
        var found: [ProcessIdentity: AutomationSession] = [:], ambiguous = Set<ProcessIdentity>()
        var visited = Set<String>(), visitedDirectories = Set<String>()
        let byPID = Dictionary(uniqueKeysWithValues: activities.map { ($0.id.pid, $0) })
        func inBudget() -> Bool {
            let allowed = ProcessInfo.processInfo.systemUptime < deadline
            if !allowed { summary.limitReached = true }
            return allowed
        }
        func openDirectory(_ path: String, parent: Int32? = nil) -> ReadOnlyDirectory? {
            let fd = parent.map { openat($0, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK) }
                ?? open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else {
                if errno != ENOENT { summary.unavailableDirectories += 1 }
                return nil
            }
            guard let directory = ReadOnlyDirectory(fd: fd) else { summary.unavailableDirectories += 1; return nil }
            return directory
        }
        func inspect(_ directory: ReadOnlyDirectory, path: URL, namespace: String?) throws {
            guard visitedDirectories.insert(directory.key).inserted else { return }
            for filename in directory.names(remaining: &entriesLeft, limited: &summary.limitReached) {
                try Task.checkCancellation()
                guard inBudget() else { return }
                guard filename.hasSuffix(".pid") else { continue }
                let name = String(filename.dropLast(4))
                guard Self.safeComponent(name),
                      let pidText = directory.text(filename, limit: 16),
                      pidText.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let pid = Int32(pidText), pid > 1,
                      let version = directory.text(name + ".version", limit: 32), version == "0.39.4",
                      let activity = byPID[pid], activity.id.isVerified, activity.ownerID == getuid(),
                      let executable = activity.executable,
                      ["agent-browser", "agent-browser-darwin-arm64", "agent-browser-darwin-x64"].contains((executable as NSString).lastPathComponent),
                      let socket = directory.metadata(name + ".sock", type: S_IFSOCK) else {
                    summary.rejectedRecords += 1; continue
                }
                guard probes < probeLimit else { summary.limitReached = true; return }
                probes += 1
                let timeout = Int32(max(1, min(25, (deadline - ProcessInfo.processInfo.systemUptime) * 1000)))
                guard checkPeer(path.appendingPathComponent(name + ".sock").path, activity, timeout),
                      directory.text(filename, limit: 16) == pidText,
                      directory.text(name + ".version", limit: 32) == version,
                      directory.metadata(name + ".sock", type: S_IFSOCK) == socket,
                      directory.matchesPath(path.path) else { summary.rejectedRecords += 1; continue }
                if found[activity.id] != nil {
                    ambiguous.insert(activity.id); summary.rejectedRecords += 1
                } else { found[activity.id] = AutomationSession(name: name, namespace: namespace, version: version) }
            }
        }
        if roots.count > 3 { summary.limitReached = true }
        for root in roots.prefix(3) {
            try Task.checkCancellation()
            guard inBudget() else { break }
            let root = root.standardizedFileURL
            guard visited.insert(root.path).inserted, let directory = openDirectory(root.path) else { continue }
            // The base directory can also contain many screenshots and caches. Visit session namespaces first.
            if inBudget(), let namespaces = openDirectory("namespaces", parent: directory.fd) {
                let names = namespaces.names(remaining: &entriesLeft, limited: &summary.limitReached)
                if names.count > 32 { summary.limitReached = true }
                for name in names.prefix(32) {
                    try Task.checkCancellation()
                    guard inBudget() else { break }
                    guard Self.safeComponent(name), let namespace = openDirectory(name, parent: namespaces.fd),
                          let run = openDirectory("run", parent: namespace.fd) else { continue }
                    try inspect(run, path: root.appendingPathComponent("namespaces").appendingPathComponent(name).appendingPathComponent("run"), namespace: name)
                }
            }
            if inBudget() { try inspect(directory, path: root, namespace: nil) }
        }
        for id in ambiguous { found.removeValue(forKey: id) }
        try Task.checkCancellation()
        summary.verifiedDaemons = found.count
        return (found, summary)
    }
}

/// Descriptor-relative reads reject symlinks, writable-by-others files, hard links, and special files.
private final class ReadOnlyDirectory {
    let fd: Int32
    private let identity: FileIdentity
    var key: String { "\(identity.device):\(identity.inode)" }
    init?(fd: Int32) {
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o022 == 0 else { close(fd); return nil }
        self.fd = fd; identity = FileIdentity(info)
    }
    deinit { close(fd) }

    func names(remaining: inout Int, limited: inout Bool) -> [String] {
        let copy = dup(fd)
        guard copy >= 0 else { limited = true; return [] }
        guard let directory = fdopendir(copy) else { close(copy); limited = true; return [] }
        defer { closedir(directory) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(directory) else { if errno != 0 { limited = true }; break }
            guard remaining > 0 else { limited = true; break }
            remaining -= 1
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(bytes: $0.prefix(Int(entry.pointee.d_namlen)), encoding: .utf8) }
            if let name, name != ".", name != ".." { names.append(name) }
        }
        return names.sorted()
    }

    func metadata(_ name: String, type: mode_t) -> FileIdentity? {
        var info = stat()
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              info.st_mode & S_IFMT == type, info.st_uid == getuid(), info.st_mode & 0o022 == 0,
              info.st_nlink == 1 else { return nil }
        return FileIdentity(info)
    }

    func text(_ name: String, limit: Int) -> String? {
        let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var before = stat(), after = stat()
        guard fstat(file, &before) == 0, before.st_mode & S_IFMT == S_IFREG, before.st_uid == getuid(),
              before.st_mode & 0o022 == 0, before.st_nlink == 1, before.st_size > 0, before.st_size <= limit else { return nil }
        var buffer = [UInt8](repeating: 0, count: limit + 1)
        let count = read(file, &buffer, buffer.count)
        guard count == before.st_size, fstat(file, &after) == 0, FileIdentity(before) == FileIdentity(after),
              let value = String(bytes: buffer.prefix(count), encoding: .utf8) else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func matchesPath(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && FileIdentity(info) == identity
    }
}

private struct FileIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let owner: uid_t
    let mode: mode_t
    let links: nlink_t
    init(_ info: stat) {
        device = info.st_dev; inode = info.st_ino; size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec; modifiedNanoseconds = info.st_mtimespec.tv_nsec
        owner = info.st_uid; mode = info.st_mode; links = info.st_nlink
    }
}
