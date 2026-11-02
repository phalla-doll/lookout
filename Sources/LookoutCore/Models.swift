import Foundation

public struct ProcessIdentity: Hashable, Sendable, Codable {
    public var pid: Int32
    public var startMicroseconds: UInt64?
    public var boot: UInt64
    public var isVerified: Bool { startMicroseconds != nil && boot != 0 }
    public init(pid: Int32, startMicroseconds: UInt64?, boot: UInt64) {
        self.pid = pid; self.startMicroseconds = startMicroseconds; self.boot = boot
    }
}

public enum ActivityKind: String, Sendable, Codable {
    case server, worker, browser, database, process
    public var symbol: String {
        switch self {
        case .server: "terminal"
        case .worker: "bolt"
        case .browser: "globe"
        case .database: "externaldrive"
        case .process: "app.dashed"
        }
    }
}

public struct SocketRecord: Hashable, Identifiable, Sendable, Codable {
    public enum Transport: String, Sendable, Codable { case tcp = "TCP", udp = "UDP" }
    public var transport: Transport
    public var family: String
    public var address: String
    public var port: Int
    public var id: String { "\(transport.rawValue)|\(family)|\(address)|\(port)" }
    public var bindingLabel: String {
        if ["*", "0.0.0.0", "::"].contains(address) { return "All interfaces" }
        if address == "::1" || address.hasPrefix("127.") { return "Local only" }
        return "Bound to interface"
    }
    public var endpoint: String { "\(address.contains(":") ? "[\(address)]" : address):\(port)" }
    public func webURL(scheme: String) -> URL? {
        guard transport == .tcp, ["http", "https"].contains(scheme) else { return nil }
        let host = ["*", "0.0.0.0"].contains(address) ? "127.0.0.1" : address == "::" ? "::1" : address
        var parts = URLComponents()
        parts.scheme = scheme; parts.host = host.contains(":") ? "[\(host)]" : host; parts.port = port
        return parts.url
    }
    public init(transport: Transport, family: String, address: String, port: Int) {
        self.transport = transport; self.family = family; self.address = address; self.port = port
    }
}

public struct ProjectAssociation: Hashable, Sendable, Codable {
    public enum Confidence: String, Sendable, Codable { case explicit = "Explicit", detected = "Detected", inferred = "Inferred" }
    public var destination: AssociationDestination?
    public var path: String? {
        get { if case .project(let path) = destination { return path }; return nil }
        set { destination = newValue.map(AssociationDestination.project) }
    }
    public var isShared: Bool { destination == .shared }
    public var confidence: Confidence?
    public var reason: String
    public var conflicts: [String]
    public var groupID: String { isShared ? "shared" : path ?? "unassigned" }
    public var name: String { isShared ? "Shared" : path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Unassigned" }
    public static let unassigned = ProjectAssociation(path: nil, confidence: nil, reason: "No reliable project evidence is available.", conflicts: [])
    public init(path: String?, confidence: Confidence?, reason: String, conflicts: [String] = []) {
        self.init(destination: path.map(AssociationDestination.project), confidence: confidence, reason: reason, conflicts: conflicts)
    }
    public init(destination: AssociationDestination?, confidence: Confidence?, reason: String, conflicts: [String] = []) {
        self.destination = destination; self.confidence = confidence; self.reason = reason; self.conflicts = conflicts
    }

    private enum CodingKeys: String, CodingKey { case path, destination, confidence, reason, conflicts }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        destination = try values.decodeIfPresent(AssociationDestination.self, forKey: .destination)
        if destination == nil { destination = try values.decodeIfPresent(String.self, forKey: .path).map(AssociationDestination.project) }
        confidence = try values.decodeIfPresent(Confidence.self, forKey: .confidence)
        reason = try values.decode(String.self, forKey: .reason)
        conflicts = try values.decode([String].self, forKey: .conflicts)
    }
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        // Retain the inspector's existing project path field for consumers.
        try values.encodeIfPresent(path, forKey: .path)
        try values.encodeIfPresent(destination, forKey: .destination)
        try values.encodeIfPresent(confidence, forKey: .confidence)
        try values.encode(reason, forKey: .reason)
        try values.encode(conflicts, forKey: .conflicts)
    }
}

public struct Activity: Identifiable, Sendable, Codable {
    public var identity: ProcessIdentity
    public var parentPID: Int32?
    public var ownerID: UInt32?
    public var name: String
    public var executable: String?
    public var command: String?
    public var workingDirectory: String?
    public var kind: ActivityKind
    public var isRelevant: Bool
    public var memoryBytes: UInt64?
    public var cpuPercent: Double?
    public var cpuNanoseconds: UInt64?
    public var firstSeen: Date
    public var sockets: [SocketRecord]
    public var association: ProjectAssociation
    public var automationSession: AutomationSession? = nil
    public var id: ProcessIdentity { identity }
    public var startDate: Date? { identity.startMicroseconds.map { Date(timeIntervalSince1970: Double($0) / 1_000_000) } }
    public var projectName: String { association.name }
    public var tcpPorts: [Int] { Array(Set(sockets.filter { $0.transport == .tcp }.map(\.port))).sorted() }
    public func matches(_ query: String) -> Bool {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        return [name, automationSession?.label ?? "", executable ?? "", command ?? "", workingDirectory ?? "", projectName, String(identity.pid)]
            .joined(separator: " ").localizedCaseInsensitiveContains(query)
            || sockets.contains { String($0.port).localizedCaseInsensitiveContains(query) }
    }
}

public struct Snapshot: Sendable, Codable {
    public var activities: [Activity]
    public var capturedAt: Date
    public var scanDuration: Double
    public var warnings: [String]
    public var agentBrowserDiscovery: AgentBrowserDiscoverySummary?
    public var processCount: Int { activities.count }
    public var socketCount: Int { activities.reduce(0) { $0 + $1.sockets.count } }
    public init(activities: [Activity], capturedAt: Date, scanDuration: Double, warnings: [String], agentBrowserDiscovery: AgentBrowserDiscoverySummary? = nil) {
        self.activities = activities; self.capturedAt = capturedAt; self.scanDuration = scanDuration; self.warnings = warnings
        self.agentBrowserDiscovery = agentBrowserDiscovery
    }
}

public protocol SnapshotProvider: Sendable {
    func scan() async throws -> Snapshot
}

public enum CollectionError: Error, LocalizedError, Sendable {
    case processUnavailable, socketsUnavailable, timedOut, outputTooLarge, commandFailed, scanInProgress
    public var errorDescription: String? {
        switch self {
        case .processUnavailable: "Process inspection is unavailable. Your last successful snapshot is retained."
        case .socketsUnavailable: "Socket inspection is unavailable. Your last successful snapshot is retained."
        case .timedOut: "The scan timed out. Your last successful snapshot is retained."
        case .outputTooLarge: "The scan exceeded its output limit. Your last successful snapshot is retained."
        case .commandFailed: "A system collection tool could not run. Your last successful snapshot is retained."
        case .scanInProgress: "A scan is already running."
        }
    }
}
