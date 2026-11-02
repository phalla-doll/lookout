import Foundation
import Testing
import Darwin
@testable import LookoutCore

private final class RuleFixture {
    let root: URL
    init() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lookout-rules-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        root = url.resolvingSymlinksInPath()
    }
    func folder(_ name: String, repository: Bool = false) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if repository { try Data().write(to: url.appendingPathComponent(".git")) }
        return url
    }
    deinit { try? FileManager.default.removeItem(at: root) }
}

private func ruleActivity(_ pid: Int32 = 100, directory: String?, project: String? = nil) -> Activity {
    Activity(identity: .init(pid: pid, startMicroseconds: 100, boot: 42), parentPID: nil, ownerID: nil,
             name: "worker", executable: nil, command: nil, workingDirectory: directory, kind: .worker,
             isRelevant: true, memoryBytes: nil, cpuPercent: nil, cpuNanoseconds: nil, firstSeen: Date(), sockets: [],
             association: AttributionResolver.resolve(direct: project.map { [$0] } ?? []))
}

struct ProjectRuleTests {
    @Test func directoryBoundariesAndUnavailableDirectoriesDoNotBroadenMatches() throws {
        let fixture = try RuleFixture(), folder = try fixture.folder("app", repository: true)
        let rule = try DirectoryProjectRule(directory: folder, destination: .shared)
        #expect(rule.matches(workingDirectory: folder.path, detectedProject: folder.path))
        #expect(rule.matches(workingDirectory: folder.path + "/src", detectedProject: folder.path))
        #expect(!rule.matches(workingDirectory: folder.path + "-other/src", detectedProject: nil))
        #expect(!rule.matches(workingDirectory: folder.path + "/../other", detectedProject: nil))
        #expect(!rule.matches(workingDirectory: nil, detectedProject: folder.path))
        try FileManager.default.removeItem(at: folder)
        // Persisted scope stays exact when its folder is missing.
        #expect(!rule.matches(workingDirectory: fixture.root.path, detectedProject: nil))
    }

    @Test func nestedRepositoriesAndWorktreesStaySeparate() throws {
        let fixture = try RuleFixture(), outer = try fixture.folder("app", repository: true)
        let child = try fixture.folder("app/tools", repository: true)
        let linked = try fixture.folder("app/worktree", repository: true)
        let rule = try DirectoryProjectRule(directory: outer, destination: .shared)
        #expect(!rule.matches(workingDirectory: child.path + "/src", detectedProject: child.path))
        #expect(!rule.matches(workingDirectory: linked.path, detectedProject: linked.path))
        let narrow = try DirectoryProjectRule(directory: try fixture.folder("app/src"), destination: .shared)
        #expect(narrow.matches(workingDirectory: outer.path + "/src/ui", detectedProject: outer.path))
        let broad = try DirectoryProjectRule(directory: fixture.root, destination: .shared)
        #expect(!broad.matches(workingDirectory: outer.path, detectedProject: outer.path))
    }

    @Test func symlinksResolveAtCreationAndDoNotRetargetStoredRules() throws {
        let fixture = try RuleFixture(), actual = try fixture.folder("actual"), other = try fixture.folder("other")
        let link = fixture.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: actual)
        let rule = try DirectoryProjectRule(directory: link, destination: .project(link.path))
        #expect(rule.directory == actual.path)
        #expect(rule.destination == .project(actual.path))
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        #expect(!rule.matches(workingDirectory: other.path, detectedProject: nil))
    }

    @Test func temporaryAssignmentsWinAndConflictingRulesRemainUnassigned() throws {
        let fixture = try RuleFixture(), directory = try fixture.folder("source")
        let a = try DirectoryProjectRule(directory: directory, destination: .project(fixture.root.path + "/a"))
        let b = try DirectoryProjectRule(directory: directory, destination: .shared)
        let activity = ruleActivity(directory: directory.path)
        let conflict = ProjectRuleResolver.resolve(activity: activity, temporary: nil, rules: [a, b])
        #expect(conflict.destination == nil)
        #expect(conflict.conflicts.count == 2)
        let temporary = ProjectRuleResolver.resolve(activity: activity, temporary: .shared, rules: [a, b])
        #expect(temporary.isShared)
        #expect(temporary.confidence == .explicit)
        #expect(temporary.conflicts == [fixture.root.path + "/a"])
        #expect(ProjectRuleResolver.resolve(activity: activity, temporary: nil, rules: [a, a]).path == fixture.root.path + "/a")
    }

    @Test func sourceEvidenceAndParentInferenceAreRecomputedAfterRuleRemoval() throws {
        let fixture = try RuleFixture(), source = try fixture.folder("source", repository: true)
        let rule = try DirectoryProjectRule(directory: source, destination: .project(fixture.root.path + "/target"))
        let parent = ruleActivity(directory: source.path, project: source.path)
        var child = ruleActivity(101, directory: nil)
        child.parentPID = parent.id.pid
        child.association = AttributionResolver.resolve(direct: [], parent: parent.association)
        let projected = ProjectRuleResolver.project([child, parent], temporary: [:], rules: [rule])
        #expect(projected[0].association.destination == nil) // Conflicting parent evidence does not propagate.
        #expect(projected[1].association.conflicts == [source.path])
        let restored = ProjectRuleResolver.project([child, parent], temporary: [:], rules: [])
        #expect(restored[0].association.path == source.path)
        let shared = ProjectRuleResolver.project([child, parent], temporary: [parent.id: .shared], rules: [])
        #expect(shared[0].association.destination == nil) // Sharing is never guessed from ancestry.
        #expect(shared[1].association.isShared)
        child.identity.startMicroseconds = 1
        #expect(ProjectRuleResolver.project([child, parent], temporary: [:], rules: [rule])[0].association.destination == nil)
    }

    @Test func sharedIsDistinctAndLegacyAssociationDataStillDecodes() throws {
        let shared = ProjectAssociation(destination: .shared, confidence: .explicit, reason: "User assignment")
        #expect(shared.groupID == "shared")
        #expect(shared.name == "Shared")
        #expect(shared.path == nil)
        #expect(shared != .unassigned)
        #expect(try JSONDecoder().decode(ProjectAssociation.self, from: JSONEncoder().encode(shared)) == shared)
        let legacy = Data(#"{"path":"/projects/a","confidence":"Detected","reason":"cwd","conflicts":[]}"#.utf8)
        #expect(try JSONDecoder().decode(ProjectAssociation.self, from: legacy).path == "/projects/a")
    }

    @Test func atomicStoreSurvivesRelaunchAndDeletion() async throws {
        let fixture = try RuleFixture(), folder = try fixture.folder("project", repository: true)
        let file = fixture.root.appendingPathComponent("store/rules.json")
        let store = ProjectRuleStore(url: file)
        #expect(try await store.load().isEmpty)
        let rule = try DirectoryProjectRule(directory: folder, destination: .shared)
        try await store.save([rule])
        let relaunched = ProjectRuleStore(url: file)
        #expect(try await relaunched.load() == [rule])
        try await relaunched.save([])
        #expect(try await ProjectRuleStore(url: file).load().isEmpty)
    }

    @Test func corruptAndNewerStoresPreserveLastUsableRulesAndDiskData() async throws {
        let fixture = try RuleFixture(), folder = try fixture.folder("project")
        let file = fixture.root.appendingPathComponent("rules.json"), store = ProjectRuleStore(url: file)
        let rule = try DirectoryProjectRule(directory: folder, destination: .shared)
        try await store.save([rule])
        for invalid in [Data("{truncated".utf8), Data(#"{"version":99,"rules":"future schema"}"#.utf8)] {
            try invalid.write(to: file)
            await #expect(throws: ProjectRuleFailure.self) { try await store.load() }
            #expect(await store.rules == [rule])
            await #expect(throws: ProjectRuleFailure.self) { try await store.save([]) }
            #expect(try Data(contentsOf: file) == invalid)
        }
    }

    @Test func failedAtomicSaveLeavesPreviousStateAndDocumentIntact() async throws {
        let fixture = try RuleFixture(), folder = try fixture.folder("project"), storeFolder = try fixture.folder("store")
        let file = storeFolder.appendingPathComponent("rules.json"), store = ProjectRuleStore(url: file)
        let rule = try DirectoryProjectRule(directory: folder, destination: .shared)
        try await store.save([rule])
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: storeFolder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: storeFolder.path) }
        await #expect(throws: ProjectRuleFailure.unwritableStore) { try await store.save([]) }
        #expect(await store.rules == [rule])
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func externalChangesRequireExplicitReloadBeforeSaving() async throws {
        let fixture = try RuleFixture(), folder = try fixture.folder("project")
        let file = fixture.root.appendingPathComponent("rules.json")
        let first = ProjectRuleStore(url: file), second = ProjectRuleStore(url: file)
        let a = try DirectoryProjectRule(directory: folder, destination: .shared)
        let b = try DirectoryProjectRule(directory: folder, destination: .project(folder.path))
        try await first.save([a])
        #expect(try await second.load() == [a])
        try await first.save([b])
        let current = try Data(contentsOf: file)
        await #expect(throws: ProjectRuleFailure.reloadRequired) { try await second.save([]) }
        await #expect(throws: ProjectRuleFailure.reloadRequired) { try await second.save([]) }
        #expect(try Data(contentsOf: file) == current)
        #expect(await second.rules == [a])
        #expect(try await second.load() == [b])
        try await second.save([])
        #expect(try await first.load().isEmpty)

        // A newer document arriving after a successful load is also preserved.
        let future = Data(#"{"version":99,"rules":"future schema"}"#.utf8)
        try future.write(to: file)
        await #expect(throws: ProjectRuleFailure.reloadRequired) { try await first.save([a]) }
        #expect(try Data(contentsOf: file) == future)
        await #expect(throws: ProjectRuleFailure.unsupportedVersion) { try await first.load() }
        await #expect(throws: ProjectRuleFailure.reloadRequired) { try await first.save([a]) }
        #expect(try Data(contentsOf: file) == future)
    }

    @Test func competingWriterCannotSaveUntilTheStableLockIsReleased() async throws {
        let fixture = try RuleFixture(), folder = try fixture.folder("project")
        let file = fixture.root.appendingPathComponent("rules.json"), store = ProjectRuleStore(url: file)
        let rule = try DirectoryProjectRule(directory: folder, destination: .shared)
        try await store.save([rule])
        let before = try Data(contentsOf: file)
        let fd = open(file.appendingPathExtension("lock").path, O_RDWR | O_CLOEXEC)
        try #require(fd >= 0)
        defer { close(fd) }
        try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
        await #expect(throws: ProjectRuleFailure.storeBusy) { try await store.save([]) }
        #expect(try Data(contentsOf: file) == before)
        #expect(await store.rules == [rule])
        try #require(flock(fd, LOCK_UN) == 0)
        try await store.save([])
        #expect(try await ProjectRuleStore(url: file).load().isEmpty)
    }

    @Test func boundsInvalidRulesAndUnsafeStoreFilesAreRejected() async throws {
        let fixture = try RuleFixture(), folder = try fixture.folder("project")
        let file = fixture.root.appendingPathComponent("rules.json"), store = ProjectRuleStore(url: file)
        let rule = try DirectoryProjectRule(directory: folder, destination: .shared)
        await #expect(throws: ProjectRuleFailure.invalidRule) { try await store.save([rule, rule]) }
        let excess = try (0...ProjectRuleStore.maximumRules).map { _ in try DirectoryProjectRule(directory: folder, destination: .shared) }
        await #expect(throws: ProjectRuleFailure.limitReached) { try await store.save(excess) }
        try Data(repeating: 0, count: ProjectRuleStore.maximumBytes + 1).write(to: file)
        await #expect(throws: ProjectRuleFailure.limitReached) { try await store.load() }
        let link = fixture.root.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        await #expect(throws: ProjectRuleFailure.unreadableStore) { try await ProjectRuleStore(url: link).load() }
        let malformed = Data(#"{"version":1,"rules":[{"id":"00000000-0000-0000-0000-000000000001","directory":"/a/../b","destination":{"shared":{}}}]}"#.utf8)
        try malformed.write(to: file)
        await #expect(throws: ProjectRuleFailure.invalidRule) { try await store.load() }
        #expect(throws: ProjectRuleFailure.invalidRule) { try DirectoryProjectRule(directory: URL(fileURLWithPath: "/"), destination: .shared) }
    }
}
