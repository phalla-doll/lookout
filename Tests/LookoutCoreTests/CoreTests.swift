import Foundation
import Testing
import Darwin
import CProcess
@testable import LookoutCore

struct RedactionTests {
    @Test(arguments: [
        ["node", "worker.js", "--token", "SENTINEL_9281"],
        ["node", "worker.js", "--API_KEY=SENTINEL_9281"],
        ["node", "worker.js", "--client-secret", "SENTINEL_9281 with spaces"],
        ["env", "ANY_VARIABLE=SENTINEL_9281", "node", "worker.js"],
        ["curl", "https://user:SENTINEL_9281@localhost:3000/path?access_token=SENTINEL_9281#SENTINEL_9281"],
        ["curl", "--url=https://localhost/?api-key=SENTINEL_9281"],
        ["curl", "-H", "Authorization: Bearer SENTINEL_9281"],
        ["curl", "--header", "Cookie: session=SENTINEL_9281"],
        ["curl", "--header=X-API-Key: SENTINEL_9281"],
        ["curl", "-HAuthorization: Bearer SENTINEL_9281"],
        ["curl", "--user", "user:SENTINEL_9281"],
        ["env", "X=1", "curl", "--user", "user:SENTINEL_9281"]
    ])
    func supportedForms(arguments: [String]) {
        let safe = CommandRedactor.redact(arguments)
        #expect(safe != nil)
        #expect(safe?.contains("SENTINEL_9281") == false)
    }
    @Test func unsafeInputUnavailable() {
        #expect(CommandRedactor.redact(["node", "--token"]) == nil)
        #expect(CommandRedactor.redact(["python3", "-c", "print(\"SENTINEL_9281\")"]) == nil)
        #expect(CommandRedactor.redact(["sh", "-c", "TOKEN=SENTINEL_9281 node worker.js"]) == nil)
        #expect(CommandRedactor.redact(["env", "X=1", "zsh", "-l", "-c", "echo SENTINEL_9281"]) == nil)
        #expect(CommandRedactor.redact(["env", "X=1", "python3", "-c", "print(1)"]) == nil)
        #expect(CommandRedactor.redact(["node", "partial\nargument"]) == nil)
        #expect(CommandRedactor.redact(["curl", "https://["]) == nil)
    }
    @Test func preservesUsefulContext() {
        let safe = CommandRedactor.redact(["node", "/projects/orbit/server.js", "--port", "3000", "--token=secret"])
        #expect(safe?.contains("/projects/orbit/server.js") == true)
        #expect(safe?.contains("3000") == true)
        #expect(safe?.contains("secret") == false)
    }
}

struct SocketTests {
    @Test func separatesTransportAndFamilyAndRejectsConnections() {
        let fields = "p42\0\nf10\0tIPv4\0PTCP\0n127.0.0.1:3000\0TST=LISTEN\0\nf11\0tIPv6\0PTCP\0n[::1]:3000\0TST=LISTEN\0\nf12\0tIPv4\0PUDP\0n*:3000\0\nf13\0tIPv4\0PTCP\0n127.0.0.1:3000->127.0.0.1:4000\0TST=ESTABLISHED\0\n"
        let sockets = SocketParser.parse(Data(fields.utf8))[42] ?? []
        #expect(sockets.count == 3)
        #expect(sockets.filter { $0.transport == .tcp }.count == 2)
        #expect(sockets.contains { $0.address == "::1" && $0.family == "IPv6" })
        #expect(sockets.contains { $0.bindingLabel == "All interfaces" })
    }
    @Test func connectedUDPStillReportsItsLocalBinding() {
        let fixture = "p42\0f3\0tIPv4\0PUDP\0n127.0.0.1:53000->127.0.0.1:53\0"
        let sockets = SocketParser.parse(Data(fixture.utf8))[42] ?? []
        #expect(sockets.count == 1)
        #expect(sockets.first?.port == 53000)
    }
    @Test func noDuplicateSocketsOrInventedBindings() {
        let fixture = "p2\0f1\0tIPv4\0PTCP\0n*:80\0TST=LISTEN\0f2\0tIPv4\0PTCP\0n*:80\0TST=LISTEN\0f3\0tIPv4\0PTCP\0n*:70000\0TST=LISTEN\0"
        #expect(SocketParser.parse(Data(fixture.utf8))[2]?.count == 1)
        #expect(SocketParser.parse(Data()).isEmpty)
    }
    @Test func openURLUsesSelectedBinding() {
        let wildcard = SocketRecord(transport: .tcp, family: "IPv4", address: "0.0.0.0", port: 3000)
        #expect(wildcard.webURL(scheme: "http")?.absoluteString == "http://127.0.0.1:3000")
        let ipv6 = SocketRecord(transport: .tcp, family: "IPv6", address: "::1", port: 8000)
        #expect(ipv6.webURL(scheme: "https")?.absoluteString == "https://[::1]:8000")
        let scoped = SocketRecord(transport: .tcp, family: "IPv6", address: "fe80::1%en0", port: 8000)
        #expect(scoped.webURL(scheme: "http")?.absoluteString.contains("%25en0") == true)
        let udp = SocketRecord(transport: .udp, family: "IPv4", address: "*", port: 53)
        #expect(udp.webURL(scheme: "http") == nil)
        #expect(wildcard.webURL(scheme: "file") == nil)
    }
}

struct AttributionTests {
    @Test func directEvidenceOverridesInheritedOwnership() {
        let parent = ProjectAssociation(path: "/projects/a", confidence: .detected, reason: "Parent cwd")
        let result = AttributionResolver.resolve(direct: ["/projects/b"], parent: parent)
        #expect(result.path == "/projects/b")
        #expect(result.confidence == .detected)
    }
    @Test func equalRankConflictsStayUnassigned() {
        let result = AttributionResolver.resolve(direct: ["/a", "/b"])
        #expect(result.path == nil)
        #expect(result.conflicts == ["/a", "/b"])
    }
    @Test func manualMappingResolvesButRetainsConflict() {
        let result = AttributionResolver.resolve(manual: "/c", direct: ["/a", "/b"])
        #expect(result.path == "/c")
        #expect(result.confidence == .explicit)
        #expect(result.conflicts == ["/a", "/b"])
    }
    @Test func unresolvedParentDoesNotPropagate() {
        let parent = ProjectAssociation(path: nil, confidence: nil, reason: "Conflict", conflicts: ["/a", "/b"])
        #expect(AttributionResolver.resolve(direct: [], parent: parent).path == nil)
    }
    @Test func preservesWorktreeRootAndNearestProject() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let tree = temporary.appendingPathComponent("worktree/packages/ui")
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        try Data("gitdir: /irrelevant/linked/worktrees/ui".utf8).write(to: temporary.appendingPathComponent("worktree/.git"))
        try Data().write(to: tree.appendingPathComponent("package.json"))
        var locator = ProjectLocator()
        #expect(locator.project(containing: tree.path) == temporary.appendingPathComponent("worktree").resolvingSymlinksInPath().path)
    }
}

struct CollectionTests {
    @Test func twoProjectReviewWorkspacePreservesGroupingAndIsolatedExits() async throws {
        struct Fixture: Decodable { var pid: Int32; var port: Int?; var project: String; var kind: String }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let manifest = temporary.appendingPathComponent("fixtures.json")
        let parent = Process(), input = Pipe()
        parent.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        parent.arguments = ["-u", FileManager.default.currentDirectoryPath + "/scripts/test-workspace.py", "--duration", "30", "--manifest", manifest.path]
        parent.standardOutput = FileHandle.nullDevice; parent.standardError = FileHandle.nullDevice
        parent.standardInput = input
        try parent.run()
        defer {
            try? input.fileHandleForWriting.close()
            if parent.isRunning { parent.terminate(); parent.waitUntilExit() }
        }
        for _ in 0..<500 {
            if FileManager.default.fileExists(atPath: manifest.path) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: manifest))
        #expect(fixtures.count == 3)
        let collector = SystemCollector()
        let snapshot = try await collector.scan()
        for fixture in fixtures {
            let activity = try #require(snapshot.activities.first { $0.identity.pid == fixture.pid })
            #expect(activity.identity.isVerified)
            #expect(activity.isRelevant)
            let canonicalProject = URL(fileURLWithPath: fixture.project).standardizedFileURL.resolvingSymlinksInPath().path
            #expect(activity.association.path == canonicalProject)
            #expect(activity.matches("Lookout Test"))
            #expect(activity.command?.contains("LOOKOUT_SYNTHETIC_TEST_SECRET") == false)
            if let port = fixture.port {
                #expect(activity.tcpPorts.contains(port))
                #expect(activity.matches(String(port)))
                #expect(activity.sockets.contains { $0.bindingLabel == "Local only" })
                let url = try #require(URL(string: "http://127.0.0.1:\(port)"))
                let (data, _) = try await URLSession.shared.data(from: url)
                #expect(String(decoding: data, as: UTF8.self).contains("Lookout test server"))
            } else {
                #expect(activity.sockets.isEmpty)
                #expect(activity.kind == .worker)
            }
        }
        #expect(Set(fixtures.map(\.project)).count == 2)
        try input.fileHandleForWriting.write(contentsOf: Data("a\n".utf8))
        var after = try await collector.scan()
        for _ in 0..<10 {
            if !after.activities.contains(where: { $0.identity.pid == fixtures[0].pid }) { break }
            try await Task.sleep(for: .milliseconds(100))
            after = try await collector.scan()
        }
        #expect(!after.activities.contains { $0.identity.pid == fixtures[0].pid })
        #expect(after.activities.contains { $0.identity.pid == fixtures[1].pid })
        #expect(after.activities.contains { $0.identity.pid == fixtures[2].pid })
        let encoded = String(decoding: try JSONEncoder().encode(after), as: UTF8.self)
        #expect(!encoded.contains("LOOKOUT_SYNTHETIC_TEST_SECRET"))
    }

    @Test func processStartIdentityIsPreciseAndStable() {
        var first = lo_process_info(), second = lo_process_info()
        #expect(lo_read_process(getpid(), &first) != 0)
        #expect(lo_read_process(getpid(), &second) != 0)
        #expect(first.flags & 1 != 0)
        #expect(first.start_seconds == second.start_seconds)
        #expect(first.start_microseconds == second.start_microseconds)
        #expect(lo_boot_identity() != 0)
        let a = ProcessIdentity(pid: 42, startMicroseconds: 1, boot: 5)
        let reused = ProcessIdentity(pid: 42, startMicroseconds: 2, boot: 5)
        #expect(a != reused)
        #expect(ProcessIdentity(pid: 42, startMicroseconds: nil, boot: 5).isVerified == false)
    }
    @Test func runnerBoundsExecutionAndOutput() async throws {
        await #expect(throws: CollectionError.self) {
            _ = try await CommandRunner.run("/bin/sleep", arguments: ["3"], timeout: 0.05)
        }
        await #expect(throws: CollectionError.self) {
            _ = try await CommandRunner.run("/usr/bin/yes", arguments: [], limit: 128)
        }
        let result = try await CommandRunner.run("/usr/bin/printf", arguments: ["a\\0b"])
        #expect(result.status == 0)
        #expect(result.data == Data([97, 0, 98]))
    }
    @Test func recognizableWorkerWithoutPortRemainsVisible() async throws {
        let fixture = Process()
        fixture.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        fixture.arguments = ["-c", "import time; time.sleep(20)"]
        fixture.standardOutput = FileHandle.nullDevice; fixture.standardError = FileHandle.nullDevice
        try fixture.run()
        defer { if fixture.isRunning { fixture.terminate() } }
        let snapshot = try await SystemCollector().scan()
        let activity = try #require(snapshot.activities.first { $0.identity.pid == fixture.processIdentifier })
        #expect(activity.isRelevant)
        #expect(activity.kind == .worker)
        #expect(activity.sockets.isEmpty)
    }
    @Test func realSnapshotHasVerifiedIdentityAndSocketFixture() async throws {
        let fixture = Process(), output = Pipe()
        fixture.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let script = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".py")
        let secret = "LOOKOUT_FIXTURE_SECRET_" + UUID().uuidString
        defer { try? FileManager.default.removeItem(at: script) }
        try Data("import socket,time; t=socket.socket(); t.bind(('127.0.0.1',0)); t.listen(); u=socket.socket(type=socket.SOCK_DGRAM); u.bind(('127.0.0.1',0)); print(str(t.getsockname()[1])+','+str(u.getsockname()[1]),flush=True); time.sleep(30)".utf8).write(to: script)
        fixture.arguments = ["-u", script.path, "--token=" + secret, "API_KEY=" + secret, "https://user:" + secret + "@localhost/?api_key=" + secret]

        fixture.currentDirectoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        fixture.standardOutput = output; fixture.standardError = FileHandle.nullDevice
        try fixture.run()
        defer { if fixture.isRunning { fixture.terminate() }; try? output.fileHandleForReading.close() }
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let ports = line.split(separator: ",").compactMap { Int($0) }
        #expect(ports.count == 2)
        let collector = SystemCollector(), first = try await collector.scan()
        let activity = try #require(first.activities.first { $0.identity.pid == fixture.processIdentifier })
        #expect(activity.identity.isVerified)
        #expect(activity.sockets.contains { $0.transport == .tcp && $0.port == ports[0] })
        #expect(activity.sockets.contains { $0.transport == .udp && $0.port == ports[1] })
        let expectedProject = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).standardizedFileURL.resolvingSymlinksInPath().path
        #expect(activity.association.path == expectedProject)
        #expect(activity.kind == .server)
        #expect(activity.command != nil)
        #expect(activity.command?.contains(secret) == false)
        let encoded = try JSONEncoder().encode(first)
        #expect(String(decoding: encoded, as: UTF8.self).contains(secret) == false)
        let second = try await collector.scan()
        #expect(second.activities.first { $0.identity == activity.identity }?.cpuPercent != nil)
        #expect(first.scanDuration < 5)
        fixture.terminate(); fixture.waitUntilExit()
        let exited = try await collector.scan()
        #expect(!exited.activities.contains { $0.id == activity.id })
    }
}
