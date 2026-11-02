import Foundation
import Testing
import Darwin
import CProcess
@testable import LookoutCore
@testable import Lookout

private actor ProjectSnapshotProvider: SnapshotProvider {
    var activities: [Activity]
    var failing = false
    init(_ activities: [Activity]) { self.activities = activities }
    func replace(_ activities: [Activity]) { self.activities = activities }
    func fail() { failing = true }
    func scan() async throws -> Snapshot {
        if failing { throw CollectionError.timedOut }
        return Snapshot(activities: activities, capturedAt: Date(), scanDuration: 0, warnings: [])
    }
}

private final class ProjectTarget: PreparedStopTarget, @unchecked Sendable {
    let executable = "/opt/homebrew/bin/node"
    let resistant: Bool
    private let lock = NSLock()
    private var sent: [StopSignal] = []
    init(resistant: Bool = false) { self.resistant = resistant }
    var signals: [StopSignal] { lock.withLock { sent } }
    func observe() -> StopObservation {
        lock.withLock { sent.contains(.force) || (!resistant && sent.contains(.terminate)) ? .exited : .running }
    }
    func send(_ signal: StopSignal) throws { lock.withLock { sent.append(signal) } }
}

private struct ProjectBackend: ProcessStopBackend {
    let targets: [Int32: ProjectTarget]
    func prepare(_ activity: Activity) throws -> any PreparedStopTarget {
        guard let target = targets[activity.identity.pid] else { throw StopFailure.protectedProcess }
        return target
    }
}

private final class ProjectServerFixture {
    let directory: URL
    let child: OwnedCommandChild
    let ready: URL
    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ready = directory.appendingPathComponent("port")
        let sink = open("/dev/null", O_WRONLY)
        defer { close(sink) }
        child = try OwnedCommandChild(executable: "/usr/bin/python3", arguments: ["-c",
            "import socket,sys,time; s=socket.socket(); s.bind(('127.0.0.1',0)); s.listen(); open(sys.argv[1],'w').write(str(s.getsockname()[1])); time.sleep(20)",
            ready.path], output: sink, error: sink)
    }
    func activity(project: String) async throws -> Activity {
        for _ in 0..<500 {
            if let portText = try? String(contentsOf: ready, encoding: .utf8), let port = Int(portText) {
                var info = lo_process_info()
                guard lo_read_process(child.pid, &info) != 0, info.flags & 1 != 0 else { throw StopFailure.inspectionUnavailable }
                let executable = withUnsafeBytes(of: info.executable) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                return Activity(identity: .init(pid: child.pid,
                    startMicroseconds: info.start_seconds * 1_000_000 + info.start_microseconds, boot: lo_boot_identity()),
                    parentPID: getpid(), ownerID: info.uid, name: "Disposable Python server", executable: executable,
                    command: nil, workingDirectory: project, kind: .server, isRelevant: true, memoryBytes: nil,
                    cpuPercent: nil, cpuNanoseconds: nil, firstSeen: Date(),
                    sockets: [.init(transport: .tcp, family: "IPv4", address: "127.0.0.1", port: port)],
                    association: .init(path: project, confidence: .detected, reason: "Disposable project fixture"))
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw StopFailure.inspectionUnavailable
    }
    func listenerIsOpen() throws -> Bool {
        let port = try #require(Int(String(contentsOf: ready, encoding: .utf8)))
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
}

@MainActor struct ProjectStopTests {
    private func activity(_ pid: Int32, project: String = "/projects/a", kind: ActivityKind = .worker) -> Activity {
        Activity(identity: .init(pid: pid, startMicroseconds: 100, boot: 42), parentPID: 1,
            ownerID: getuid(), name: "worker-\(pid)", executable: "/opt/homebrew/bin/node", command: nil,
            workingDirectory: project, kind: kind, isRelevant: true, memoryBytes: nil, cpuPercent: nil,
            cpuNanoseconds: nil, firstSeen: Date(), sockets: [],
            association: .init(path: project, confidence: .detected, reason: "Working directory matches project."))
    }

    private func setup(_ activities: [Activity], resistant: Set<Int32> = [], lifetime: Duration = .seconds(60)) async throws
        -> (AppModel, ProjectSnapshotProvider, [Int32: ProjectTarget]) {
        let targets = Dictionary(uniqueKeysWithValues: activities.map { ($0.identity.pid, ProjectTarget(resistant: resistant.contains($0.identity.pid))) })
        let provider = ProjectSnapshotProvider(activities)
        let controller = ProcessStopController(backend: ProjectBackend(targets: targets), reviewLifetime: lifetime)
        let model = AppModel(provider: provider, stopController: controller)
        model.refresh()
        try await waitForScan(model)
        return (model, provider, targets)
    }

    private func waitForScan(_ model: AppModel) async throws {
        for _ in 0..<1000 where model.isScanning { try await Task.sleep(for: .milliseconds(2)) }
        #expect(!model.isScanning)
    }

    private func waitForResult(_ model: AppModel) async throws {
        for _ in 0..<1000 where model.projectStop?.phase == .pending { try await Task.sleep(for: .milliseconds(2)) }
        #expect(model.projectStop?.phase == .result)
        try await waitForScan(model)
    }


    @Test func nativeBatchClosesProjectListenersAndPreservesOtherProject() async throws {
        let first = try ProjectServerFixture(), second = try ProjectServerFixture(), other = try ProjectServerFixture()
        let a = try await first.activity(project: "/projects/a")
        let b = try await second.activity(project: "/projects/a")
        let c = try await other.activity(project: "/projects/b")
        let provider = ProjectSnapshotProvider([a, b, c])
        let controller = ProcessStopController(backend: NativeProcessStopBackend(), waitDuration: .milliseconds(300))
        let model = AppModel(provider: provider, stopController: controller)
        defer { model.stopMonitoring() }
        model.refresh()
        try await waitForScan(model)
        await model.prepareProjectStop("/projects/a")
        try #require(model.projectStop?.eligible.count == 2)
        #expect(try first.listenerIsOpen())
        #expect(try second.listenerIsOpen())
        model.executeProjectStop()
        try await waitForResult(model)
        try #require(model.projectStop?.targets.allSatisfy { $0.outcome == .stopped } == true)
        #expect(try !first.listenerIsOpen())
        #expect(try !second.listenerIsOpen())
        #expect(try other.listenerIsOpen())
        #expect(try other.child.isRunning())
        try first.child.waitUntilExit()
        try second.child.waitUntilExit()
        await model.dismissProjectStop()
    }

    @Test func fullProjectIgnoresSearchAndExcludesOtherProjectsAndUnsupportedActivity() async throws {
        var members = (100..<120).map { activity(Int32($0)) }
        var conflict = activity(123)
        conflict.association.conflicts = ["/projects/b"]
        members += [activity(120, project: "/projects/b"), activity(121, kind: .database), activity(122, kind: .browser), conflict]
        let (model, _, targets) = try await setup(members)
        defer { model.stopMonitoring() }
        model.setInterfaceVisible(true)
        model.query = "worker-100"
        model.filter = .automation
        #expect(model.visibleActivities.isEmpty)
        await model.prepareProjectStop("/projects/a")
        #expect(model.projectStop?.targets.count == 23)
        #expect(model.projectStop?.eligible.count == 20) // Above the former 16-review limit.
        model.executeProjectStop()
        model.executeProjectStop() // Duplicate confirmation is ignored.
        await model.dismissProjectStop() // Pending requests cannot be dismissed.
        try await waitForResult(model)
        #expect(model.projectStop?.targets.filter { $0.outcome == .stopped }.count == 20)
        for pid: Int32 in 100..<120 { #expect(targets[pid]?.signals == [.terminate]) }
        for pid: Int32 in 120...123 { #expect(targets[pid]?.signals.isEmpty == true) }
    }

    @Test func cancellationReleasesReviewsAndBlocksIndividualActionsAcrossHosts() async throws {
        let a = activity(100)
        let (model, _, targets) = try await setup([a])
        defer { model.stopMonitoring() }
        await model.prepareProjectStop("/projects/a")
        model.selected = a
        await #expect(throws: StopFailure.busy) { try await model.prepareStop(for: a) }
        await model.prepareProjectStop("/projects/a") // Cannot replace another host's review.
        await model.dismissProjectStop()
        #expect(model.projectStop == nil)
        #expect(!model.projectStopVisible)
        #expect(targets[100]?.signals.isEmpty == true)
        await model.prepareProjectStop("/projects/a")
        #expect(model.projectStop?.eligible.count == 1)
        await model.dismissProjectStop()
        let single = try await model.prepareStop(for: a)
        await model.dismissStopReview(single, force: false)
    }

    @Test(arguments: ["added", "removed", "replaced", "reassigned", "conflict", "directory", "owner", "executable", "kind"])
    func changedScopeRequiresNewReview(change: String) async throws {
        let a = activity(100), b = activity(101)
        let (model, provider, targets) = try await setup([a, b])
        defer { model.stopMonitoring() }
        await model.prepareProjectStop("/projects/a")
        var changed = a
        var next = [a, b]
        switch change {
        case "added": next.append(activity(102))
        case "removed": next = [a]
        case "replaced": changed.identity.startMicroseconds = 200; next = [changed, b]
        case "reassigned": changed.association.path = "/projects/b"; next = [changed, b]
        case "conflict": changed.association.conflicts = ["/projects/b"]; next = [changed, b]
        case "directory": changed.workingDirectory = "/projects/b"; next = [changed, b]
        case "owner": changed.ownerID = getuid() + 1; next = [changed, b]
        case "kind": changed.kind = .browser; next = [changed, b]
        default: changed.executable = "/another/node"; next = [changed, b]
        }
        await provider.replace(next)
        model.executeProjectStop()
        try await waitForResult(model)
        #expect(model.projectStop?.error != nil)
        #expect(targets.values.allSatisfy { $0.signals.isEmpty })
    }

    @Test func refreshFailureAndExpiredReviewNeverSignal() async throws {
        let (model, provider, targets) = try await setup([activity(100)])
        defer { model.stopMonitoring() }
        await model.prepareProjectStop("/projects/a")
        await provider.fail()
        model.executeProjectStop()
        try await waitForResult(model)
        #expect(model.projectStop?.error != nil)
        #expect(targets[100]?.signals.isEmpty == true)
        await model.dismissProjectStop()
        await model.prepareProjectStop("/projects/a")
        #expect(model.projectStop?.error != nil)
        #expect(model.projectStop?.eligible.isEmpty == true)
        await model.dismissProjectStop()

        let (expiredModel, _, expiredTargets) = try await setup([activity(101)], lifetime: .milliseconds(1))
        defer { expiredModel.stopMonitoring() }
        await expiredModel.prepareProjectStop("/projects/a")
        try await Task.sleep(for: .milliseconds(10))
        expiredModel.executeProjectStop()
        try await waitForResult(expiredModel)
        #expect(expiredModel.projectStop?.targets.first?.outcome == .failed(.reviewExpired))
        #expect(expiredTargets[101]?.signals.isEmpty == true)
    }

    @Test func forceQuitRequiresSeparateReviewAndOnlyTargetsOriginalSurvivors() async throws {
        let a = activity(100), b = activity(101)
        let (model, provider, targets) = try await setup([a, b], resistant: [101])
        defer { model.stopMonitoring() }
        await model.prepareProjectStop("/projects/a")
        model.reviewProjectForceQuit()
        #expect(model.projectStop?.phase == .reviewing)
        model.executeProjectStop()
        try await waitForResult(model)
        #expect(targets[101]?.signals == [.terminate])
        #expect(model.projectStop?.survivors.count == 1)
        model.executeProjectStop() // Results do not authorize another request.
        model.reviewProjectForceQuit()
        model.cancelProjectForceQuit()
        #expect(targets[101]?.signals == [.terminate])
        // New activity is not silently added to the Force Quit selection.
        await provider.replace([b, activity(102)])
        model.reviewProjectForceQuit()
        model.executeProjectStop()
        try await waitForResult(model)
        #expect(targets[100]?.signals == [.terminate])
        #expect(targets[101]?.signals == [.terminate, .force])
        #expect(model.projectStop?.targets.allSatisfy { $0.outcome == .stopped } == true)
        await model.dismissProjectStop()
        #expect(model.processActions[b.id]?.review == nil)
    }


    @Test func changedSurvivorCannotBeForceQuitAndClosingClearsItsReview() async throws {
        let a = activity(100)
        let (model, provider, targets) = try await setup([a], resistant: [100])
        defer { model.stopMonitoring() }
        await model.prepareProjectStop("/projects/a")
        model.executeProjectStop()
        try await waitForResult(model)
        var replacement = a
        replacement.identity.startMicroseconds = 200
        await provider.replace([replacement])
        model.reviewProjectForceQuit()
        model.executeProjectStop()
        try await waitForResult(model)
        #expect(model.projectStop?.error != nil)
        #expect(targets[100]?.signals == [.terminate])
        await model.dismissProjectStop()
        #expect(model.processActions[a.id]?.review == nil)
    }

    @Test func existingIndividualReviewIsExcludedAndPreserved() async throws {
        let a = activity(100), b = activity(101)
        let (model, _, targets) = try await setup([a, b], resistant: [100])
        defer { model.stopMonitoring() }
        model.selected = a
        let single = try await model.prepareStop(for: a)
        #expect(model.projectStopDisabled)
        await model.prepareProjectStop("/projects/a")
        #expect(model.projectStop == nil) // Do not compete with an existing modal sheet.
        model.executeStop(single, force: false)
        for _ in 0..<500 where model.processActions[a.id]?.phase == .pending { try await Task.sleep(for: .milliseconds(2)) }
        try await waitForScan(model)
        await model.prepareProjectStop("/projects/a")
        #expect(model.projectStop?.eligible.count == 1)
        model.executeStop(single, force: false)
        #expect(targets[100]?.signals == [.terminate])
        model.executeProjectStop()
        try await waitForResult(model)
        #expect(targets[100]?.signals == [.terminate])
        #expect(targets[101]?.signals == [.terminate])
        await model.dismissProjectStop()
        #expect(model.processActions[a.id]?.review == single)
        model.executeStop(single, force: true)
        for _ in 0..<500 where model.processActions[a.id]?.phase == .pending { try await Task.sleep(for: .milliseconds(2)) }
        #expect(targets[100]?.signals == [.terminate, .force])
    }
}
