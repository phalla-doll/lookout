import Foundation
import CProcess
import Darwin

public actor SystemCollector: SnapshotProvider {
    private var previous: [ProcessIdentity: (UInt64, Double)] = [:]
    private var firstSeen: [ProcessIdentity: Date] = [:]
    private var locator = ProjectLocator()
    private let boot = lo_boot_identity()
    private var isScanning = false
    private let collectSockets: @Sendable () async throws -> CommandResult
    private let agentBrowserDiscovery: AgentBrowserDiscovery

    public init(agentBrowserDirectories: [URL]? = nil) {
        collectSockets = Self.scanSockets
        agentBrowserDiscovery = AgentBrowserDiscovery(roots: agentBrowserDirectories ?? AgentBrowserDiscovery.defaultRoots)
    }

    init(collectSockets: @escaping @Sendable () async throws -> CommandResult) {
        self.collectSockets = collectSockets
        agentBrowserDiscovery = AgentBrowserDiscovery(roots: [])
    }

    var retainedFirstSeenCount: Int { firstSeen.count }

    private static func scanSockets() async throws -> CommandResult {
        try await CommandRunner.run("/usr/sbin/lsof", arguments: ["-nP", "-iTCP", "-sTCP:LISTEN", "-iUDP", "-F0pftPnT"])
    }

    public func scan() async throws -> Snapshot {
        guard !isScanning else { throw CollectionError.scanInProgress }
        isScanning = true
        defer { isScanning = false }
        let began = ProcessInfo.processInfo.systemUptime, now = Date()
        var pids = [Int32](repeating: 0, count: max(512, Int(lo_list_pids(nil, 0)) + 256))
        var count = lo_list_pids(&pids, Int32(pids.count))
        if count >= pids.count {
            pids = .init(repeating: 0, count: pids.count * 2)
            count = lo_list_pids(&pids, Int32(pids.count))
        }
        guard count > 0, count < pids.count else { throw CollectionError.processUnavailable }
        try Task.checkCancellation()
        var activities: [Activity] = []
        // Commit history only with a successful snapshot; failed scans must not grow it.
        var observedFirstSeen: [ProcessIdentity: Date] = [:]
        for pid in Set(pids.prefix(Int(count))).sorted() where pid > 0 && pid != getpid() {
            try Task.checkCancellation()
            var info = lo_process_info()
            guard lo_read_process(pid, &info) != 0 else { continue }
            let identity = Self.identity(info, boot: boot)
            let path = info.flags & 2 != 0 ? Self.string(info.executable) : nil
            let cwd = info.flags & 4 != 0 ? Self.string(info.cwd) : nil
            let name = Self.string(info.name)
            let args = info.flags & 1 != 0 && info.uid == getuid() ? Self.arguments(pid) : nil
            let command = args.flatMap(CommandRedactor.redact)
            let description = ProcessDescription(name: name.isEmpty ? "Process \(pid)" : name, executable: path, arguments: args ?? [])
            let hasResources = info.flags & 8 != 0
            let cpuTime = hasResources ? info.cpu_nanoseconds : nil
            var cpu: Double?
            if let old = previous[identity], let cpuTime, cpuTime >= old.0, began > old.1 {
                cpu = Double(cpuTime - old.0) / 1e9 / (began - old.1) * 100
            }
            let seen = firstSeen[identity] ?? now
            observedFirstSeen[identity] = seen
            let project = cwd.flatMap { locator.project(containing: $0) }
            activities.append(Activity(identity: identity, parentPID: info.flags & 1 != 0 ? info.parent_pid : nil,
                ownerID: info.flags & 1 != 0 ? info.uid : nil, name: description.name,
                executable: path, command: command, workingDirectory: cwd, kind: description.kind,
                isRelevant: description.isRelevant, memoryBytes: hasResources ? info.resident_bytes : nil,
                cpuPercent: cpu, cpuNanoseconds: cpuTime, firstSeen: seen, sockets: [],
                association: AttributionResolver.resolve(direct: project.map { [$0] } ?? [])))
        }
        guard !activities.isEmpty else { throw CollectionError.processUnavailable }
        // One invocation amortizes macOS socket enumeration across both protocols.
        let socketResult = try await collectSockets()
        // Exit 1 is an empty match only when the tool also emitted no diagnostics.
        guard socketResult.status == 0 || (socketResult.status == 1 && socketResult.data.isEmpty && !socketResult.hadStandardError) else {
            throw CollectionError.socketsUnavailable
        }
        let sockets = SocketParser.parse(socketResult.data)
        var verified: [Activity] = []
        for var activity in activities {
            try Task.checkCancellation()
            var current = lo_process_identity()
            guard lo_read_identity(activity.identity.pid, &current) != 0 else { continue }
            let start = current.start_seconds > 0 ? current.start_seconds * 1_000_000 + current.start_microseconds : nil
            guard ProcessIdentity(pid: current.pid, startMicroseconds: start, boot: boot) == activity.identity else { continue }
            if activity.identity.isVerified { activity.sockets = sockets[activity.identity.pid] ?? [] }
            if activity.sockets.contains(where: { $0.transport == .tcp }), (activity.kind == .process || activity.kind == .worker) { activity.kind = .server }
            let systemPath = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"].contains { activity.executable?.hasPrefix($0) == true }
            activity.isRelevant = activity.isRelevant || (!activity.sockets.isEmpty && activity.ownerID == getuid() && !systemPath)
            verified.append(activity)
        }
        // Resolve only verified, observed parent identities from this snapshot. Repeat for bounded ancestry.
        for _ in 0..<8 {
            let byPID = Dictionary(uniqueKeysWithValues: verified.map { ($0.identity.pid, $0) })
            var changed = false
            for index in verified.indices where verified[index].association.path == nil && verified[index].association.conflicts.isEmpty {
                guard let parentPID = verified[index].parentPID, let parent = byPID[parentPID],
                      parent.identity.isVerified, verified[index].identity.isVerified,
                      let parentStart = parent.identity.startMicroseconds, let childStart = verified[index].identity.startMicroseconds,
                      parentStart <= childStart, parent.association.path != nil else { continue }
                verified[index].association = AttributionResolver.resolve(direct: [], parent: parent.association)
                changed = true
            }
            if !changed { break }
        }
        let automation = try agentBrowserDiscovery.scan(verified)
        for index in verified.indices {
            if let session = automation.sessions[verified[index].id] {
                verified[index].automationSession = session
                verified[index].name = "agent-browser · \(session.name)"
                verified[index].kind = .browser
                verified[index].isRelevant = true
            }
        }
        let alive = Set(verified.map(\.identity))
        firstSeen = observedFirstSeen.filter { alive.contains($0.key) }
        previous = Dictionary(uniqueKeysWithValues: verified.compactMap { a in a.cpuNanoseconds.map { (a.identity, ($0, began)) } })
        var warnings: [String] = []
        if socketResult.hadStandardError { warnings.append("Socket collection reported a limitation. Some bindings may be unavailable.") }
        let unavailable = verified.filter { $0.workingDirectory == nil }.count
        if unavailable > 0 { warnings.append("Working directories unavailable for \(unavailable) processes. Associations use only accessible evidence.") }
        warnings.append("Visibility is limited to what macOS permits for the current user.")
        if automation.summary.isLimited { warnings.append(automation.summary.notice) }
        return Snapshot(activities: verified, capturedAt: Date(), scanDuration: ProcessInfo.processInfo.systemUptime - began,
                        warnings: warnings, agentBrowserDiscovery: automation.summary)
    }

    private static func identity(_ info: lo_process_info, boot: UInt64) -> ProcessIdentity {
        .init(pid: info.pid, startMicroseconds: info.flags & 1 != 0 && info.start_seconds > 0 ? info.start_seconds * 1_000_000 + info.start_microseconds : nil, boot: boot)
    }
    private static func string<T>(_ value: T) -> String {
        withUnsafeBytes(of: value) { bytes in String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) }
    }
    private static func arguments(_ pid: Int32) -> [String]? {
        var count = 0
        guard let pointer = lo_copy_arguments(pid, &count) else { return nil }
        defer { lo_free_arguments(pointer, count) }
        return UnsafeRawBufferPointer(start: pointer, count: count).split(separator: 0, omittingEmptySubsequences: false).dropLast().map { String(decoding: $0, as: UTF8.self) }
    }
}

/// Shares transient command processing between classification and display naming.
/// Neither argv nor its normalized text is retained between scans.
struct ProcessDescription {
    let name: String
    let kind: ActivityKind
    let isRelevant: Bool

    init(name: String, executable: String?, arguments: [String]) {
        let text = arguments.joined(separator: " ").lowercased()
        let classification = Self.classify(name: name, executable: executable, text: text)
        kind = classification.0
        isRelevant = classification.1
        self.name = Self.displayName(name: name, text: text, kind: kind)
    }

    private static func displayName(name: String, text: String, kind: ActivityKind) -> String {
        if text.contains("vite/bin") || text.contains("/vite ") { return "Vite dev server" }
        if text.contains("next dev") || text.contains("next-server") { return "Next.js server" }
        if text.contains("uvicorn") { return "Python API server" }
        if text.contains("http.server") { return "Python web server" }
        if text.contains("mcp-server") || text.contains("/mcp/") { return "MCP server" }
        if kind == .browser { return "Headless browser" }
        return name
    }
    private static func classify(name: String, executable: String?, text: String) -> (ActivityKind, Bool) {
        let basename = executable.map { ($0 as NSString).lastPathComponent.lowercased() } ?? name.lowercased()
        if ["postgres", "redis-server", "mysqld", "mongod"].contains(basename) { return (.database, true) }
        if (basename.contains("chrome") || basename.contains("chromium") || basename.contains("firefox")) && (text.contains("--headless") || text.contains("--remote-debugging") || text.contains("playwright")) { return (.browser, true) }
        if basename.contains("agent-browser") { return (.browser, true) }
        if ["node", "nodejs", "bun", "deno", "ruby", "python", "python3", "uv", "uvicorn", "puma", "sidekiq"].contains(basename)
            || basename.hasPrefix("python3.") || ["vite", "uvicorn", "webpack", "mcp-server"].contains(where: text.contains) { return (.worker, true) }
        return (.process, false)
    }
}
