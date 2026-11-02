import Foundation
import Darwin
import CProcess
import Testing
@testable import LookoutCore

private final class BrowserInventoryFixture {
    let root: URL
    var descriptors: [Int32] = []
    init() throws {
        root = URL(fileURLWithPath: "/private/tmp/lo-" + UUID().uuidString.prefix(10))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit {
        for fd in descriptors { close(fd) }
        try? FileManager.default.removeItem(at: root)
    }
    func record(_ name: String = "alpha", pid: Int32 = 42, namespace: String? = nil) throws -> URL {
        let directory = namespace.map { root.appendingPathComponent("namespaces/\($0)/run") } ?? root
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(String(pid).utf8).write(to: directory.appendingPathComponent(name + ".pid"))
        try Data("0.39.4".utf8).write(to: directory.appendingPathComponent(name + ".version"))
        let path = directory.appendingPathComponent(name + ".sock").path
        var address = sockaddr_un()
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw CollectionError.commandFailed }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8) + [0]) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CollectionError.commandFailed }
        descriptors.append(fd)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(fd, 16) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw CollectionError.commandFailed }
        return directory
    }
    func activity(pid: Int32 = 42) -> Activity {
        Activity(identity: .init(pid: pid, startMicroseconds: 100, boot: 2), parentPID: nil,
                 ownerID: getuid(), name: "Headless browser", executable: "/opt/bin/agent-browser-darwin-arm64",
                 command: nil, workingDirectory: nil, kind: .browser, isRelevant: true,
                 memoryBytes: 100, cpuPercent: nil, cpuNanoseconds: nil, firstSeen: Date(), sockets: [], association: .unassigned)
    }
    func discovery() -> AgentBrowserDiscovery {
        var discovery = AgentBrowserDiscovery(roots: [root])
        discovery.timeLimit = 2
        discovery.checkPeer = { _, _, _ in true }
        return discovery
    }
}

struct AgentBrowserDiscoveryTests {
    @Test func defaultAndNamespacedLabelsAreDistinctAndPrivatePayloadsStayUnread() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record()
        let namespaced = try fixture.record("alpha", pid: 43, namespace: "worktree-b")
        let secret = "PRIVATE_RESTORE_SENTINEL"
        try Data(secret.utf8).write(to: namespaced.appendingPathComponent("alpha.config"))
        // Opening this untrusted non-metadata file would hang a blocking reader.
        #expect(mkfifo(namespaced.appendingPathComponent("alpha.target").path, 0o600) == 0)
        let before = try Data(contentsOf: namespaced.appendingPathComponent("alpha.config"))
        let first = try fixture.discovery().scan([fixture.activity(), fixture.activity(pid: 43)])
        let second = try fixture.discovery().scan([fixture.activity(), fixture.activity(pid: 43)])
        #expect(Set(first.sessions.values.map(\.label)) == ["alpha", "worktree-b / alpha"])
        #expect(first.sessions == second.sessions)
        #expect(first.summary.verifiedDaemons == 2)
        #expect(!first.summary.isLimited)
        #expect(try Data(contentsOf: namespaced.appendingPathComponent("alpha.config")) == before)
        #expect(!String(decoding: try JSONEncoder().encode(Array(first.sessions.values)), as: UTF8.self).contains(secret))
    }

    @Test func staleUnsupportedAndUnverifiedRecordsRemainGenericWithoutCleanup() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record()
        let pidFile = fixture.root.appendingPathComponent("alpha.pid")
        let versionFile = fixture.root.appendingPathComponent("alpha.version")
        for value in ["0", "-2", "42\n44", "PRIVATE_SECRET", "99999999999999999999"] {
            try Data(value.utf8).write(to: pidFile)
            #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
            #expect(try String(contentsOf: pidFile, encoding: .utf8) == value)
        }
        try Data("42".utf8).write(to: pidFile)
        try Data("0.40.0".utf8).write(to: versionFile)
        #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
        try Data("0.39.4".utf8).write(to: versionFile)
        var missingIdentity = fixture.activity(); missingIdentity.identity.startMicroseconds = nil
        var foreign = fixture.activity(); foreign.ownerID = getuid() + 1
        var unrelated = fixture.activity(); unrelated.executable = "/opt/bin/node"
        for activities in [[], [missingIdentity], [foreign], [unrelated]] {
            let result = try fixture.discovery().scan(activities)
            #expect(result.sessions.isEmpty)
            #expect(result.summary.isLimited)
        }
        #expect(FileManager.default.fileExists(atPath: pidFile.path))
    }

    @Test func specialLinkedAndWritableMetadataAreRejected() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record()
        let pid = fixture.root.appendingPathComponent("alpha.pid")
        let target = fixture.root.appendingPathComponent("target")
        try Data("42".utf8).write(to: target)
        try FileManager.default.removeItem(at: pid)
        try FileManager.default.createSymbolicLink(at: pid, withDestinationURL: target)
        #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
        try FileManager.default.removeItem(at: pid)
        try FileManager.default.linkItem(at: target, to: pid)
        #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
        try FileManager.default.removeItem(at: pid)
        #expect(mkfifo(pid.path, 0o600) == 0)
        #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
        try FileManager.default.removeItem(at: pid)
        try Data("42".utf8).write(to: pid)
        #expect(chmod(pid.path, 0o666) == 0)
        #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
    }

    @Test func namespaceAndRootSymlinksAreNotTraversed() throws {
        let fixture = try BrowserInventoryFixture(), outside = try BrowserInventoryFixture()
        _ = try outside.record()
        let namespaces = fixture.root.appendingPathComponent("namespaces")
        try FileManager.default.createDirectory(at: namespaces, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: namespaces.appendingPathComponent("alias"), withDestinationURL: outside.root)
        #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
        let alias = fixture.root.appendingPathComponent("root-alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside.root)
        var discovery = fixture.discovery(); discovery.roots = [alias]
        let result = try discovery.scan([fixture.activity()])
        #expect(result.sessions.isEmpty)
        #expect(result.summary.unavailableDirectories == 1)
    }

    @Test func duplicateClaimsAndPeerMismatchDoNotProduceLabels() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record()
        var discovery = fixture.discovery()
        discovery.checkPeer = { _, _, _ in false }
        #expect(try discovery.scan([fixture.activity()]).sessions.isEmpty)
        _ = try fixture.record("alias")
        #expect(try fixture.discovery().scan([fixture.activity()]).sessions.isEmpty)
    }

    @Test func changedMetadataDuringPeerCheckIsRejected() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record()
        let pid = fixture.root.appendingPathComponent("alpha.pid")
        var discovery = fixture.discovery()
        discovery.checkPeer = { _, _, _ in
            try? Data("43".utf8).write(to: pid)
            return true
        }
        #expect(try discovery.scan([fixture.activity(), fixture.activity(pid: 43)]).sessions.isEmpty)
    }

    @Test func malformedLabelsAndVersionPayloadsNeverLeaveDiscovery() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record()
        let secret = "PRIVATE_METADATA_SENTINEL"
        try Data("42".utf8).write(to: fixture.root.appendingPathComponent("token=\(secret).pid"))
        try Data("0.39.4\n--token=\(secret)".utf8).write(to: fixture.root.appendingPathComponent("alpha.version"))
        let result = try fixture.discovery().scan([fixture.activity()])
        #expect(result.sessions.isEmpty)
        #expect(result.summary.isLimited)
        #expect(!String(decoding: try JSONEncoder().encode(result.summary), as: UTF8.self).contains(secret))
    }

    @Test func namespacedSessionsSurviveAnUnrelatedCacheDirectoryLimit() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record(namespace: "worktree")
        for index in 0..<40 { try Data().write(to: fixture.root.appendingPathComponent("cache-\(index).png")) }
        var discovery = fixture.discovery(); discovery.entryLimit = 16
        let result = try discovery.scan([fixture.activity()])
        #expect(result.sessions.values.first?.label == "worktree / alpha")
        #expect(result.summary.limitReached)
    }

    @Test func limitsCancellationAndMissingDirectoriesAreExplicit() async throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record()
        var discovery = fixture.discovery(); discovery.probeLimit = 0
        let limited = try discovery.scan([fixture.activity()])
        #expect(limited.summary.limitReached)
        #expect(limited.sessions.isEmpty)
        discovery = fixture.discovery(); discovery.entryLimit = 0
        #expect(try discovery.scan([fixture.activity()]).summary.limitReached)
        discovery = fixture.discovery(); discovery.timeLimit = 0
        #expect(try discovery.scan([fixture.activity()]).summary.limitReached)
        discovery = fixture.discovery(); discovery.roots = [fixture.root.appendingPathComponent("missing")]
        let absent = try discovery.scan([])
        #expect(absent.sessions.isEmpty && !absent.summary.isLimited)
        #expect(!FileManager.default.fileExists(atPath: discovery.roots[0].path))
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try AgentBrowserDiscovery(roots: []).scan([])
        }
        task.cancel()
        // A cancelled scan must not return a successful empty inventory, even with no roots.
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }

    @Test func nativePeerInspectionSendsNoBytesAndRejectsAnotherIncarnation() throws {
        let fixture = try BrowserInventoryFixture()
        _ = try fixture.record(pid: getpid())
        var info = lo_process_info()
        #expect(lo_read_process(getpid(), &info) == 1)
        let executable = withUnsafeBytes(of: info.executable) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let start = info.start_seconds * 1_000_000 + info.start_microseconds
        let path = fixture.root.appendingPathComponent("alpha.sock").path
        let matched = path.withCString { path in
            executable.withCString { lo_socket_peer_matches(path, getpid(), start, lo_boot_identity(), getuid(), $0, 25) }
        }
        #expect(matched == 1)
        let accepted = accept(fixture.descriptors[0], nil, nil)
        #expect(accepted >= 0)
        if accepted >= 0 {
            defer { close(accepted) }
            // Accepted sockets inherit the fixture listener's nonblocking flag.
            // Wait for the peer close to become observable before asserting EOF.
            var readiness = pollfd(fd: accepted, events: Int16(POLLIN | POLLHUP), revents: 0)
            try #require(poll(&readiness, 1, 1_000) > 0)
            var byte: UInt8 = 0
            let count = read(accepted, &byte, 1)
            #expect(count == 0, "Expected an empty closed connection; read returned \(count), errno \(errno).")
        }
        let changed = path.withCString { path in
            executable.withCString { lo_socket_peer_matches(path, getpid(), start + 1, lo_boot_identity(), getuid(), $0, 25) }
        }
        #expect(changed == 0)
    }
}
