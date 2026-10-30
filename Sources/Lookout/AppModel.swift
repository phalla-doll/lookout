import AppKit
import Combine
import LookoutCore

struct ProjectGroup: Identifiable {
    var id: String
    var name: String
    var path: String?
    var activities: [Activity]
    var memoryBytes: UInt64? {
        let values = activities.compactMap(\.memoryBytes)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
    var hasMissingMemory: Bool { activities.contains { $0.memoryBytes == nil } }
    var ports: [Int] { Array(Set(activities.flatMap(\.tcpPorts))).sorted() }
}

enum ActivityFilter: String, CaseIterable, Identifiable {
    case projects = "Projects", automation = "Automation", all = "All processes"
    var id: Self { self }
}

@MainActor final class AppModel: ObservableObject {
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var isScanning = false
    @Published private(set) var scanError: String?
    @Published var query = ""
    @Published var filter = ActivityFilter.projects
    @Published var expanded: Set<String> = []
    @Published var selected: Activity?
    @Published var showingPreferences = false
    @Published var panelHeight: CGFloat = 640
    @Published var isInterfaceVisible = false
    @Published var openInterval: Double = UserDefaults.standard.double(forKey: "openInterval").nonzero(or: 3) {
        didSet { UserDefaults.standard.set(openInterval, forKey: "openInterval"); scheduleNext() }
    }
    @Published var closedInterval: Double = UserDefaults.standard.double(forKey: "closedInterval").nonzero(or: 30) {
        didSet { UserDefaults.standard.set(closedInterval, forKey: "closedInterval"); scheduleNext() }
    }
    private let provider: any SnapshotProvider
    private let uptime: () -> TimeInterval
    private var lastScanFinished: TimeInterval?
    private var timer: Timer?
    private var groupOrder: [String] = []
    private var activityOrder: [ProcessIdentity] = []
    private var assignments: [ProcessIdentity: String] = [:]
    private var failedScans = 0
    private var didSetInitialExpansion = false
    private var monitoringEnabled = true
    var dismiss: (() -> Void)?
    var openWindow: (() -> Void)?

    init(provider: any SnapshotProvider = SystemCollector(), uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.provider = provider
        self.uptime = uptime
    }

    var activities: [Activity] {
        (snapshot?.activities ?? []).map { activity in
            var activity = activity
            if let path = assignments[activity.identity] {
                activity.association = AttributionResolver.resolve(manual: path, direct: activity.association.path.map { [$0] } ?? [])
            }
            return activity
        }
    }
    var selectedIsRunning: Bool { selected.map { selected in snapshot?.activities.contains { $0.id == selected.id } == true } ?? false }
    var relevantActivities: [Activity] { activities.filter(\.isRelevant) }
    var visibleActivities: [Activity] {
        let order = Dictionary(uniqueKeysWithValues: activityOrder.enumerated().map { ($1, $0) })
        return activities.filter { activity in
            let passes: Bool
            switch filter {
            case .projects: passes = activity.isRelevant
            case .automation: passes = activity.kind == .browser
            case .all: passes = true
            }
            return passes && activity.matches(query)
        }.sorted { order[$0.id, default: .max] < order[$1.id, default: .max] }
    }
    var groups: [ProjectGroup] {
        let grouped = Dictionary(grouping: visibleActivities) { $0.association.groupID }
        return groupOrder.compactMap { key in
            guard let rows = grouped[key], let first = rows.first else { return nil }
            return ProjectGroup(id: key, name: first.projectName, path: first.association.path, activities: rows)
        }
    }
    var portCount: Int { Set(relevantActivities.flatMap { a in a.sockets.filter { $0.transport == .tcp }.map { "\(a.id.pid)|\($0.id)" } }).count }

    func refresh() {
        guard monitoringEnabled, !isScanning else { return }
        timer?.invalidate()
        isScanning = true
        Task { [weak self, provider] in
            do {
                let fresh = try await provider.scan()
                guard let self else { return }
                self.snapshot = fresh
                self.scanError = nil
                self.failedScans = 0
                let activeIDs = Set(fresh.activities.map(\.id))
                self.assignments = self.assignments.filter { activeIDs.contains($0.key) }
                self.activityOrder.removeAll { !activeIDs.contains($0) }
                let existing = Set(self.activityOrder)
                self.activityOrder.append(contentsOf: fresh.activities.filter { !existing.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.id))
                self.updateGroupOrder()
                if !self.didSetInitialExpansion {
                    self.expanded = Set(self.groups.prefix(2).map(\.id))
                    self.didSetInitialExpansion = true
                }
                if let selected = self.selected, let current = self.activities.first(where: { $0.id == selected.id }) { self.selected = current }
            } catch {
                guard let self else { return }
                // CollectionError is intentionally sanitized; arbitrary provider errors never reach the UI.
                self.scanError = (error as? CollectionError)?.errorDescription ?? "The scan could not complete. Your last successful snapshot is retained."
                self.failedScans += 1
            }
            guard let self else { return }
            self.lastScanFinished = self.uptime()
            self.isScanning = false
            self.scheduleNext()
        }
    }
    func setInterfaceVisible(_ open: Bool) { isInterfaceVisible = open; scheduleNext() }
    func stopMonitoring() { monitoringEnabled = false; timer?.invalidate(); timer = nil }
    func toggle(_ group: String) {
        if expanded.contains(group) { expanded.remove(group) } else { expanded.insert(group) }
    }
    func assignProject(to identity: ProcessIdentity) {
        let panel = NSOpenPanel()
        panel.title = "Assign project"
        panel.message = "Choose a project folder. This assignment lasts for this process identity only."
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = "Assign project"
        // A native panel can dismiss a transient popover; retain the selected identity independently.
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            self.assignments[identity] = url.standardizedFileURL.resolvingSymlinksInPath().path
            self.updateGroupOrder()
            if let updated = self.activities.first(where: { $0.id == identity }) { self.selected = updated }
        }
    }
    func reveal(_ path: String) {
        guard FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
    func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    var diagnosticSummary: String {
        DiagnosticSummary.make(snapshot: snapshot, isScanning: isScanning, scanError: scanError, openInterval: openInterval, closedInterval: closedInterval)
    }
    func goBackOrDismiss() {
        if showingPreferences { showingPreferences = false }
        else if selected != nil { selected = nil }
        else if !query.isEmpty { query = "" }
        else { dismiss?() }
    }
    private func updateGroupOrder() {
        let current = Dictionary(grouping: activities) { $0.association.groupID }
        groupOrder.removeAll { current[$0] == nil }
        let existing = Set(groupOrder)
        let added = current.keys.filter { !existing.contains($0) }.sorted { a, b in
            if a == "unassigned" { return false }; if b == "unassigned" { return true }
            return (current[a]?.first?.projectName ?? a).localizedStandardCompare(current[b]?.first?.projectName ?? b) == .orderedAscending
        }
        groupOrder.append(contentsOf: added)
        if let index = groupOrder.firstIndex(of: "unassigned") { groupOrder.remove(at: index); groupOrder.append("unassigned") }
    }
    private func scheduleNext() {
        timer?.invalidate()
        guard monitoringEnabled, !isScanning else { return }
        let interval = isInterfaceVisible ? openInterval : closedInterval
        let backoff = failedScans > 0 ? min(60, interval * pow(2, Double(min(failedScans, 4)))) : max(interval, (snapshot?.scanDuration ?? 0) * 2)
        let elapsed = lastScanFinished.map { max(0, uptime() - $0) } ?? 0
        timer = Timer.scheduledTimer(withTimeInterval: max(0.2, backoff - elapsed), repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = 0.3
    }
}

private extension Double { func nonzero(or fallback: Double) -> Double { self > 0 ? self : fallback } }

enum DisplayFormat {
    static func memory(_ bytes: UInt64?) -> String {
        guard let bytes else { return "Unavailable" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }
    static func runtime(since date: Date?) -> String {
        guard let date else { return "Unavailable" }
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
        return "\(seconds / 3600)h \((seconds % 3600) / 60)m"
    }
    static func shortPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
