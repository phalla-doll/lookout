import Foundation
import Darwin

public enum AssociationDestination: Hashable, Sendable, Codable {
    case project(String)
    case shared

    var evidenceLabel: String {
        switch self { case .project(let path): path; case .shared: "Shared" }
    }
}

public enum ProjectRuleFailure: Error, LocalizedError, Sendable {
    case invalidRule, limitReached, unsupportedVersion, unreadableStore, unwritableStore, reloadRequired, storeBusy

    public var errorDescription: String? {
        switch self {
        case .invalidRule: "The project rule is invalid. Choose an absolute folder path and a supported destination."
        case .limitReached: "Project rules exceed the supported storage limit. Remove rules before saving more."
        case .unsupportedVersion: "These project rules require a different Lookout version. The saved file has been preserved."
        case .unreadableStore: "Saved project rules could not be read. Monitoring remains available; the saved file has been preserved."
        case .unwritableStore: "Project rules could not be saved. Your previous saved rules remain in use."
        case .reloadRequired: "Saved project rules changed or could not be read. Reload them before saving. The saved file has been preserved."
        case .storeBusy: "Another copy of Lookout is saving project rules. Try again when it finishes."
        }
    }
}

/// Paths are resolved once when a rule is created, never retargeted by loading it.
public struct DirectoryProjectRule: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let directory: String
    public let sourceProject: String?
    public let destination: AssociationDestination

    public init(id: UUID = UUID(), directory: URL, destination: AssociationDestination) throws {
        guard directory.isFileURL else { throw ProjectRuleFailure.invalidRule }
        let canonical = directory.standardizedFileURL.resolvingSymlinksInPath().path
        var locator = ProjectLocator()
        self.id = id
        self.directory = canonical
        self.sourceProject = locator.project(containing: canonical)
        switch destination {
        case .project(let path):
            guard Self.validPath(path) else { throw ProjectRuleFailure.invalidRule }
            self.destination = .project(URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path)
        case .shared: self.destination = .shared
        }
        try validate()
    }

    static func validPath(_ path: String) -> Bool {
        path.hasPrefix("/") && path != "/" && path.utf8.count <= 4_096 &&
        !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
        URL(fileURLWithPath: path).standardizedFileURL.path == path
    }

    func validate() throws {
        guard Self.validPath(directory), sourceProject.map(Self.validPath) ?? true else { throw ProjectRuleFailure.invalidRule }
        if let sourceProject, !Self.contains(directory, in: sourceProject) { throw ProjectRuleFailure.invalidRule }
        if case .project(let path) = destination, !Self.validPath(path) { throw ProjectRuleFailure.invalidRule }
    }

    static func contains(_ path: String, in directory: String) -> Bool {
        path == directory || path.hasPrefix(directory + "/")
    }

    /// Inputs come from the collector's canonical cwd and direct project evidence.
    public func matches(workingDirectory: String?, detectedProject: String?) -> Bool {
        guard let workingDirectory, Self.validPath(workingDirectory) else { return false }
        return matchesCanonicalDirectory(workingDirectory, detectedProject: detectedProject)
    }

    fileprivate func matchesCanonicalDirectory(_ workingDirectory: String, detectedProject: String?) -> Bool {
        guard Self.contains(workingDirectory, in: directory) else { return false }
        // Preserve separately discovered nested repositories and worktrees.
        if let detectedProject, detectedProject != sourceProject,
           Self.contains(detectedProject, in: directory) { return false }
        return true
    }
}

public protocol ProjectRulePersistence: Sendable {
    func load() async throws -> [DirectoryProjectRule]
    func save(_ rules: [DirectoryProjectRule]) async throws
}

/// A small local document; it stores folder rules only, never activity or commands.
public actor ProjectRuleStore: ProjectRulePersistence {
    public static let maximumRules = 256
    public static let maximumBytes = 1_048_576
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Lookout", isDirectory: true).appendingPathComponent("project-rules.json")
    }

    private struct Document: Codable {
        var version: Int
        var rules: [DirectoryProjectRule]
    }
    private let url: URL
    private var loaded = false
    private var requiresReload = false
    private var loadedData: Data?
    public private(set) var rules: [DirectoryProjectRule] = []

    public init(url: URL = ProjectRuleStore.defaultURL) { self.url = url }

    public func load() throws -> [DirectoryProjectRule] {
        // Any failed reload prevents writing over unreadable/newer data.
        loaded = false
        requiresReload = true
        guard let data = try readData() else {
            rules = []; loadedData = nil; loaded = true; requiresReload = false
            return []
        }
        do {
            // Read version before decoding a potentially incompatible rules schema.
            struct Header: Decodable { let version: Int }
            guard try JSONDecoder().decode(Header.self, from: data).version == 1 else { throw ProjectRuleFailure.unsupportedVersion }
            let document = try JSONDecoder().decode(Document.self, from: data)
            try Self.validate(document.rules)
            rules = document.rules
            loadedData = data
            loaded = true
            requiresReload = false
            return rules
        } catch let failure as ProjectRuleFailure { throw failure }
        catch { throw ProjectRuleFailure.unreadableStore }
    }

    private func readData() throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw ProjectRuleFailure.unreadableStore
        }
        defer { close(fd) }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_uid == getuid(), metadata.st_nlink == 1 else { throw ProjectRuleFailure.unreadableStore }
        guard metadata.st_size <= Self.maximumBytes else { throw ProjectRuleFailure.limitReached }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data: Data
        do { data = try handle.read(upToCount: Self.maximumBytes + 1) ?? Data() }
        catch { throw ProjectRuleFailure.unreadableStore }
        guard data.count <= Self.maximumBytes else { throw ProjectRuleFailure.limitReached }
        return data
    }

    public func save(_ proposed: [DirectoryProjectRule]) throws {
        guard !requiresReload else { throw ProjectRuleFailure.reloadRequired }
        if !loaded { _ = try load() }
        try Self.validate(proposed)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Document(version: 1, rules: proposed))
        guard data.count <= Self.maximumBytes else { throw ProjectRuleFailure.limitReached }
        // Keep a stable lock file: unlinking it would let concurrent writers lock
        // different inodes. Kernel locks are released automatically on process exit.
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { throw ProjectRuleFailure.unwritableStore }
        let lockURL = url.appendingPathExtension("lock")
        let lockFD = open(lockURL.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard lockFD >= 0 else { throw ProjectRuleFailure.unwritableStore }
        defer { close(lockFD) }
        var metadata = stat()
        guard fstat(lockFD, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG,
              metadata.st_uid == getuid(), metadata.st_nlink == 1 else { throw ProjectRuleFailure.unwritableStore }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            if errno == EWOULDBLOCK { throw ProjectRuleFailure.storeBusy }
            throw ProjectRuleFailure.unwritableStore
        }
        // Cooperating Lookout instances serialize comparison and atomic replacement.
        // Uncoordinated external edits are detected when observable before this read.
        guard try readData() == loadedData else {
            requiresReload = true
            throw ProjectRuleFailure.reloadRequired
        }
        do {
            try data.write(to: url, options: [.atomic])
        } catch { throw ProjectRuleFailure.unwritableStore }
        rules = proposed
        loadedData = data
    }

    private static func validate(_ rules: [DirectoryProjectRule]) throws {
        guard rules.count <= maximumRules else { throw ProjectRuleFailure.limitReached }
        guard Set(rules.map(\.id)).count == rules.count else { throw ProjectRuleFailure.invalidRule }
        for rule in rules { try rule.validate() }
    }
}

public enum ProjectRuleResolver {
    public static func project(_ activities: [Activity], temporary: [ProcessIdentity: AssociationDestination],
                               rules: [DirectoryProjectRule]) -> [Activity] {
        guard !rules.isEmpty || !temporary.isEmpty else { return activities }
        let byPID = Dictionary(uniqueKeysWithValues: activities.map { ($0.id.pid, $0) })
        var resolved: [ProcessIdentity: ProjectAssociation] = [:]
        func association(_ activity: Activity, visiting: Set<ProcessIdentity>) -> ProjectAssociation {
            if let cached = resolved[activity.id] { return cached }
            guard visiting.count < 128, !visiting.contains(activity.id) else { return .unassigned }
            var source = activity
            // Parent inference must be recomputed after applying the parent's current rules.
            if source.association.confidence == .inferred { source.association = .unassigned }
            var result = resolve(activity: source, temporary: temporary[activity.id], rules: rules)
            if result.destination == nil, result.conflicts.isEmpty,
               activity.id.isVerified, let childStart = activity.id.startMicroseconds,
               let parentPID = activity.parentPID, let parent = byPID[parentPID], parent.id.isVerified,
               parent.id.boot == activity.id.boot, let parentStart = parent.id.startMicroseconds, parentStart <= childStart {
                let parentAssociation = association(parent, visiting: visiting.union([activity.id]))
                // Shared membership requires an explicit assignment or a matching rule.
                result = AttributionResolver.resolve(direct: [], parent: parentAssociation)
            }
            resolved[activity.id] = result
            return result
        }
        return activities.map { activity in
            var projected = activity
            projected.association = association(activity, visiting: [])
            return projected
        }
    }

    /// Apply user choices to source evidence, never to a previously projected association.
    public static func resolve(activity: Activity, temporary: AssociationDestination?, rules: [DirectoryProjectRule]) -> ProjectAssociation {
        let directory = activity.workingDirectory.flatMap { DirectoryProjectRule.validPath($0) ? $0 : nil }
        let detectedProject = activity.association.confidence == .inferred ? nil : activity.association.path
        let matches = directory.map { directory in
            rules.filter { $0.matchesCanonicalDirectory(directory, detectedProject: detectedProject) }
        } ?? []
        let destinations = Set(matches.map(\.destination))
        let source = activity.association
        let evidence = Set(source.conflicts + [source.destination?.evidenceLabel].compactMap { $0 })
        if let temporary {
            return .init(destination: temporary, confidence: .explicit, reason: "Temporarily assigned to this process identity.",
                         conflicts: evidence.union(destinations.map(\.evidenceLabel)).filter { $0 != temporary.evidenceLabel }.sorted())
        }
        if destinations.count > 1 {
            return .init(destination: nil, confidence: nil, reason: "Equally ranked saved project rules conflict.",
                         conflicts: destinations.map(\.evidenceLabel).sorted())
        }
        if let destination = destinations.first {
            return .init(destination: destination, confidence: .explicit, reason: "Saved working-directory rule.",
                         conflicts: evidence.filter { $0 != destination.evidenceLabel }.sorted())
        }
        return source
    }
}
