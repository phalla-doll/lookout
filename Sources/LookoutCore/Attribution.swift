import Foundation

public enum AttributionResolver {
    public static func resolve(manual: String? = nil, explicit: [String] = [], direct: [String], parent: ProjectAssociation? = nil) -> ProjectAssociation {
        let direct = Array(Set(direct)).sorted(), explicit = Array(Set(explicit)).sorted()
        let conflicts = Array(Set(direct + explicit)).sorted()
        if let manual { return .init(path: manual, confidence: .explicit, reason: "Temporarily assigned to this process identity.", conflicts: conflicts.filter { $0 != manual }) }
        if explicit.count == 1 { return .init(path: explicit[0], confidence: .explicit, reason: "Verified integration mapping.", conflicts: direct.filter { $0 != explicit[0] }) }
        if explicit.count > 1 || direct.count > 1 { return .init(path: nil, confidence: nil, reason: "Equally ranked project evidence conflicts.", conflicts: explicit.count > 1 ? explicit : direct) }
        if let path = direct.first { return .init(path: path, confidence: .detected, reason: "Working directory matches a repository or project root.") }
        if let parent, let path = parent.path, parent.conflicts.isEmpty { return .init(path: path, confidence: .inferred, reason: "Inherited from an observed parent; original launch history is unknown.") }
        return .unassigned
    }
}

struct ProjectLocator {
    private struct Entry {
        var project: String?
        var expiresAt: TimeInterval
    }
    private var cache: [String: Entry] = [:]
    private let lifetime: TimeInterval
    private let capacity: Int
    private let uptime: @Sendable () -> TimeInterval
    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    init(lifetime: TimeInterval = 30, capacity: Int = 512,
         uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.lifetime = max(0, lifetime)
        self.capacity = max(1, capacity)
        self.uptime = uptime
    }

    var cachedDirectoryCount: Int { cache.count }

    mutating func project(containing path: String) -> String? {
        let now = uptime()
        if let cached = cache[path], cached.expiresAt > now { return cached.project }
        var url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        var project: String?
        // Stop at the user's home boundary; do not attribute a whole home or volume.
        for _ in 0..<40 {
            if url.path == "/" || url.path == home { break }
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) { project = url.path; break }
            if project == nil && ["Package.swift", "package.json", "pyproject.toml", "Gemfile", "Cargo.toml", "go.mod"].contains(where: { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }) { project = url.path }
            url.deleteLastPathComponent()
        }
        // Expire both positive and negative results, including repositories created/removed in place.
        // Hits do not extend expiry. The collector retains this bounded cache between scans.
        if cache[path] == nil && cache.count >= capacity {
            cache = cache.filter { $0.value.expiresAt > now }
            if cache.count >= capacity, let oldest = cache.min(by: { $0.value.expiresAt < $1.value.expiresAt })?.key {
                cache.removeValue(forKey: oldest)
            }
        }
        cache[path] = Entry(project: project, expiresAt: uptime() + lifetime)
        return project
    }
}
