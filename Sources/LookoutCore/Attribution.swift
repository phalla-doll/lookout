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
    private var cache: [String: String?] = [:]
    mutating func project(containing path: String) -> String? {
        if let cached = cache[path] { return cached }
        var url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var project: String?
        // Stop at the user's home boundary; do not attribute a whole home or volume.
        for _ in 0..<40 {
            if url.path == "/" || url.path == home { break }
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) { project = url.path; break }
            if project == nil && ["Package.swift", "package.json", "pyproject.toml", "Gemfile", "Cargo.toml", "go.mod"].contains(where: { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }) { project = url.path }
            url.deleteLastPathComponent()
        }
        cache[path] = .some(project)
        return project
    }
}
