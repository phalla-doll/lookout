import AppKit
import Combine
import LookoutCore

struct ProjectGroup: Identifiable {
    let id: String
    let name: String
    let path: String?
    let activities: [Activity]
    let memoryBytes: UInt64?
    let hasMissingMemory: Bool

    init(id: String, name: String, path: String?, activities: [Activity]) {
        self.id = id; self.name = name; self.path = path; self.activities = activities
        let values = activities.compactMap(\.memoryBytes)
        memoryBytes = values.isEmpty ? nil : values.reduce(0, +)
        hasMissingMemory = values.count != activities.count
    }
}

/// Each item is one child of the lazy stack, including activities in large expanded groups.
enum ActivityOutlineRow: Identifiable {
    enum ID: Hashable {
        case group(String), notice(String), activity(ProcessIdentity)
    }
    case group(ProjectGroup, expanded: Bool)
    case notice(groupID: String)
    case activity(Activity)

    var id: ID {
        switch self {
        case .group(let group, _): .group(group.id)
        case .notice(let groupID): .notice(groupID)
        case .activity(let activity): .activity(activity.id)
        }
    }
}

private struct ActivityPresentation {
    var visible: [Activity] = []
    var groups: [ProjectGroup] = []
    var rows: [ActivityOutlineRow] = []
}

enum ActivityFilter: String, CaseIterable, Identifiable {
    case projects = "Projects", automation = "Automation", all = "All processes"
    var id: Self { self }
}

struct ProcessActionState {
    enum Phase { case preparing, reviewing, pending, result }
    var phase: Phase
    var review: StopReview?
    var outcome: StopOutcome?
    var error: String?
}

@MainActor final class AppModel: ObservableObject {
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var isScanning = false
    @Published private(set) var scanError: String?
    @Published private(set) var projectStop: ProjectStopState?
    @Published var projectStopVisible = false
    @Published var processReviewVisible = false
    @Published private(set) var processActions: [ProcessIdentity: ProcessActionState] = [:]
    @Published private(set) var savedProjectRules: [DirectoryProjectRule] = []
    @Published private(set) var projectRuleError: String?
    @Published private(set) var isLoadingProjectRules = false
    @Published private(set) var isSavingProjectRules = false
    @Published var query = "" { didSet { if query != oldValue { invalidatePresentation() } } }
    @Published var filter = ActivityFilter.projects { didSet { if filter != oldValue { invalidatePresentation() } } }
    @Published var expanded: Set<String> = [] {
        didSet {
            guard expanded != oldValue else { return }
            if isInterfaceVisible && !presentationNeedsRebuild { presentation.rows = makeOutlineRows(presentation.groups) }
            else { presentationNeedsRebuild = true }
        }
    }
    @Published private var presentation = ActivityPresentation()
    private(set) var activities: [Activity] = []
    private(set) var relevantActivities: [Activity] = []
    private(set) var portCount = 0
    private var activitiesByID: [ProcessIdentity: Activity] = [:]
    private var orderedActivities: [Activity] = []
    @Published var selected: Activity?
    @Published var showingPreferences = false
    @Published var panelHeight: CGFloat = 640
    @Published private(set) var isInterfaceVisible = false
    @Published var openInterval: Double = UserDefaults.standard.double(forKey: "openInterval").nonzero(or: 3) {
        didSet { UserDefaults.standard.set(openInterval, forKey: "openInterval"); scheduleNext() }
    }
    @Published var closedInterval: Double = UserDefaults.standard.double(forKey: "closedInterval").nonzero(or: 30) {
        didSet { UserDefaults.standard.set(closedInterval, forKey: "closedInterval"); scheduleNext() }
    }
    private let provider: any SnapshotProvider
    let loginItem: LoginItemController
    private let stopController: ProcessStopController
    private let uptime: () -> TimeInterval
    private var lastScanFinished: TimeInterval?
    private var timer: Timer?
    private var groupOrder: [String] = []
    private var activityOrder: [ProcessIdentity] = []
    private var assignments: [ProcessIdentity: AssociationDestination] = [:]
    private let projectRuleStore: (any ProjectRulePersistence)?
    private var loadingProjectRules = false
    private var associationRevision: UInt64 = 0
    private var failedScans = 0
    private var didSetInitialExpansion = false
    private var presentationNeedsRebuild = true
    private var monitoringEnabled = true
    var dismiss: (() -> Void)?
    var openWindow: (() -> Void)?

    init(provider: any SnapshotProvider = SystemCollector(), uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         stopController: ProcessStopController = ProcessStopController(),
         loginItem: LoginItemController = LoginItemController(),
         projectRuleStore: (any ProjectRulePersistence)? = nil) {
        self.provider = provider
        self.loginItem = loginItem
        self.uptime = uptime
        self.stopController = stopController
        self.projectRuleStore = projectRuleStore
        if projectRuleStore != nil {
            isLoadingProjectRules = true
            Task { await loadProjectRules() }
        }
    }

    func stopUnavailability(for activity: Activity) async -> String? {
        guard !isLoadingProjectRules else { return "Wait for saved project rules to finish loading." }
        guard scanError == nil, activitiesByID[activity.id] != nil else { return "Refresh successfully before stopping this activity." }
        return await stopController.unavailabilityReason(for: activity)?.errorDescription
    }

    func prepareStop(for activity: Activity) async throws -> StopReview {
        guard projectStop == nil, !isLoadingProjectRules else { throw StopFailure.busy }
        guard scanError == nil, activitiesByID[activity.id] != nil else { throw StopFailure.inspectionUnavailable }
        if let state = processActions[activity.id], state.phase != .result { throw StopFailure.busy }
        // A new ordinary review replaces a completed result, never an in-flight request.
        let revision = associationRevision
        let old = processActions[activity.id]?.review
        processActions[activity.id] = .init(phase: .preparing)
        if let old { await stopController.discard(old) }
        do {
            let review = try await stopController.prepare(activity)
            guard selected?.id == activity.id, activitiesByID[activity.id] != nil, scanError == nil,
                  revision == associationRevision else {
                await stopController.discard(review)
                throw StopFailure.inspectionUnavailable
            }
            processActions[activity.id] = .init(phase: .reviewing, review: review)
            processReviewVisible = true
            return review
        } catch {
            let reason = (error as? StopFailure) ?? .inspectionUnavailable
            processActions[activity.id] = .init(phase: .result, error: reason.errorDescription)
            throw reason
        }
    }

    func dismissStopReview(_ review: StopReview, force: Bool) async {
        processReviewVisible = false
        guard !force, processActions[review.identity]?.phase == .reviewing,
              processActions[review.identity]?.review == review else { return }
        processActions.removeValue(forKey: review.identity)
        await stopController.discard(review)
    }

    func executeStop(_ review: StopReview, force: Bool) {
        guard projectStop == nil else { return }
        guard let current = processActions[review.identity], current.review == review else { return }
        guard force ? current.phase == .result && current.outcome == .stillRunning : current.phase == .reviewing else { return }
        processReviewVisible = false
        let revision = associationRevision
        // Set synchronously before dismissing the sheet so both hosts block duplicates.
        processActions[review.identity] = .init(phase: .pending, review: review)
        Task {
            guard revision == associationRevision else {
                await stopController.discard(review)
                processActions[review.identity] = .init(phase: .result,
                    error: "Project associations changed. Review this activity again before another request.")
                return
            }
            do {
                let result = try await (force ? stopController.requestForceQuit(review) : stopController.requestStop(review))
                let retain = !force && result == .stillRunning && revision == associationRevision
                if !force && result == .stillRunning && !retain { await stopController.discard(review) }
                processActions[review.identity] = .init(phase: .result,
                    review: retain ? review : nil, outcome: result)
            } catch {
                let reason = (error as? StopFailure) ?? .signalFailed
                processActions[review.identity] = .init(phase: .result, error: reason.errorDescription)
            }
            refresh()
        }
    }

    var selectedIsRunning: Bool { selected.map { activitiesByID[$0.id] != nil } ?? false }
    var visibleActivities: [Activity] { presentation.visible }
    var groups: [ProjectGroup] { presentation.groups }
    var outlineRows: [ActivityOutlineRow] { presentation.rows }

    func refresh() {
        guard monitoringEnabled, !isScanning else { return }
        timer?.invalidate()
        isScanning = true
        Task { await collectSnapshot() }
    }

    @discardableResult private func collectSnapshot() async -> Bool {
        var succeeded = false
        do {
            let fresh = try await provider.scan()
            snapshot = fresh
            scanError = nil
            failedScans = 0
            rebuildActivities()
            if let selected, let current = activitiesByID[selected.id] { self.selected = current }
            succeeded = true
        } catch {
            scanError = (error as? CollectionError)?.errorDescription ?? "The scan could not complete. Your last successful snapshot is retained."
            failedScans += 1
        }
        lastScanFinished = uptime()
        isScanning = false
        scheduleNext()
        return succeeded
    }
    func setInterfaceVisible(_ open: Bool) {
        guard open != isInterfaceVisible else { return }
        isInterfaceVisible = open
        if open && presentationNeedsRebuild { rebuildVisibleActivities() }
        scheduleNext()
    }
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
            self.assignProject(url.standardizedFileURL.resolvingSymlinksInPath().path, to: identity)
        }
    }
    func assignProject(_ path: String, to identity: ProcessIdentity) {
        guard activitiesByID[identity] != nil else { return }
        assignments[identity] = .project(path)
        projectAssociationsChanged()
    }

    func assignShared(to identity: ProcessIdentity) {
        guard activitiesByID[identity] != nil else { return }
        assignments[identity] = .shared
        projectAssociationsChanged()
    }

    func clearAssignment(for identity: ProcessIdentity) {
        guard assignments.removeValue(forKey: identity) != nil else { return }
        projectAssociationsChanged()
    }

    func loadProjectRules() async {
        guard let projectRuleStore, !isSavingProjectRules, !loadingProjectRules else { return }
        loadingProjectRules = true
        isLoadingProjectRules = true
        defer { isLoadingProjectRules = false; loadingProjectRules = false }
        do {
            let rules = try await projectRuleStore.load()
            savedProjectRules = rules
            projectRuleError = nil
            projectAssociationsChanged()
        } catch {
            projectRuleError = (error as? ProjectRuleFailure)?.errorDescription ?? ProjectRuleFailure.unreadableStore.errorDescription
        }
    }

    @discardableResult func saveProjectRules(_ proposed: [DirectoryProjectRule]) async -> Bool {
        guard let projectRuleStore, !isSavingProjectRules, !isLoadingProjectRules else { return false }
        isSavingProjectRules = true
        defer { isSavingProjectRules = false }
        do {
            try await projectRuleStore.save(proposed)
            savedProjectRules = proposed
            projectRuleError = nil
            projectAssociationsChanged()
            return true
        } catch {
            projectRuleError = (error as? ProjectRuleFailure)?.errorDescription ?? ProjectRuleFailure.unwritableStore.errorDescription
            return false
        }
    }

    private func projectAssociationsChanged() {
        associationRevision &+= 1
        if projectStop != nil {
            projectStop?.error = "Project associations changed. Review the project again before another request."
        }
        // Requests already sent retain their outcome. Unsent reviews lose authorization.
        for (identity, state) in processActions where state.phase != .pending {
            guard let review = state.review else { continue }
            processActions[identity] = .init(phase: .result, outcome: state.outcome,
                error: "Project associations changed. Review this activity again before another request.")
            processReviewVisible = false
            Task { await stopController.discard(review) }
        }
        rebuildActivities()
        if let selected, let current = activitiesByID[selected.id] { self.selected = current }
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
    private func rebuildActivities() {
        presentationNeedsRebuild = true
        let observed = snapshot?.activities ?? []
        let activeIDs = Set(observed.map(\.id))
        processActions = processActions.filter { id, state in
            activeIDs.contains(id) || selected?.id == id || state.phase != .result
        }
        assignments = assignments.filter { activeIDs.contains($0.key) }
        activities = ProjectRuleResolver.project(observed, temporary: assignments, rules: savedProjectRules)
        activitiesByID = Dictionary(uniqueKeysWithValues: activities.map { ($0.id, $0) })
        activityOrder.removeAll { !activeIDs.contains($0) }
        let existing = Set(activityOrder)
        activityOrder.append(contentsOf: activities.filter { !existing.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.id))
        orderedActivities = activityOrder.compactMap { activitiesByID[$0] }
        relevantActivities = activities.filter(\.isRelevant)
        portCount = relevantActivities.reduce(0) { count, activity in
            count + Set(activity.sockets.filter { $0.transport == .tcp }).count
        }
        updateGroupOrder()
        // Disclosure survives search/filter changes, but not the exit of an entire project.
        expanded.formIntersection(Set(groupOrder))
        if isInterfaceVisible { rebuildVisibleActivities() }
    }

    private func invalidatePresentation() {
        presentationNeedsRebuild = true
        if isInterfaceVisible { rebuildVisibleActivities() }
    }

    private func rebuildVisibleActivities() {
        let visible = orderedActivities.filter { activity in
            let passes: Bool
            switch filter {
            case .projects: passes = activity.isRelevant
            case .automation: passes = activity.kind == .browser
            case .all: passes = true
            }
            return passes && activity.matches(query)
        }
        let grouped = Dictionary(grouping: visible) { $0.association.groupID }
        let groups = groupOrder.compactMap { key -> ProjectGroup? in
            guard let rows = grouped[key], let first = rows.first else { return nil }
            return ProjectGroup(id: key, name: first.projectName, path: first.association.path, activities: rows)
        }
        if !didSetInitialExpansion && snapshot != nil {
            didSetInitialExpansion = true
            expanded = Set(groups.prefix(2).map(\.id))
        }
        // Publish a complete projection. Reading it during unrelated view updates does no collection work.
        presentation = ActivityPresentation(visible: visible, groups: groups, rows: makeOutlineRows(groups))
        presentationNeedsRebuild = false
    }

    private func makeOutlineRows(_ groups: [ProjectGroup]) -> [ActivityOutlineRow] {
        var rows: [ActivityOutlineRow] = []
        for group in groups {
            let isExpanded = expanded.contains(group.id) || !query.isEmpty || filter == .automation
            rows.append(.group(group, expanded: isExpanded))
            if isExpanded {
                if group.id == "unassigned" { rows.append(.notice(groupID: group.id)) }
                rows.append(contentsOf: group.activities.map(ActivityOutlineRow.activity))
            }
        }
        return rows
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


extension AppModel {
    /// Resolve from the complete snapshot, independently of search and presentation filters.
    private func projectMembers(_ path: String) -> [Activity] {
        activities.filter { $0.association.path == path }.sorted { $0.identity.pid < $1.identity.pid }
    }

    var projectStopDisabled: Bool {
        projectStop != nil || isLoadingProjectRules || isScanning || scanError != nil || processReviewVisible ||
            processActions.values.contains { $0.phase == .preparing || $0.phase == .reviewing }
    }

    func prepareProjectStop(_ path: String) async {
        guard projectStop == nil, !isLoadingProjectRules, !isScanning, !processReviewVisible,
              !processActions.values.contains(where: { $0.phase == .preparing || $0.phase == .reviewing }) else { return }
        let id = UUID()
        projectStop = ProjectStopState(id: id, path: path, associationRevision: associationRevision)
        projectStopVisible = true
        timer?.invalidate()
        isScanning = true
        guard await collectSnapshot() else {
            projectStop?.phase = .result
            projectStop?.error = "Refresh failed. No stop requests were sent. Close this review and try again."
            return
        }
        let members = projectMembers(path)
        projectStop?.targets = members.map { ProjectStopTarget(activity: $0) }
        for activity in members {
            var target = ProjectStopTarget(activity: activity)
            if !activity.association.conflicts.isEmpty {
                target.exclusion = "Excluded: conflicting project evidence"
            } else if let action = processActions[activity.id], action.phase != .result || action.review != nil {
                target.exclusion = "Excluded: another stop review or action is active"
            } else {
                do { target.review = try await stopController.prepare(activity) }
                catch { target.exclusion = (error as? StopFailure)?.errorDescription ?? "Process inspection unavailable" }
            }
            if let index = projectStop?.targets.firstIndex(where: { $0.id == activity.id }) {
                projectStop?.targets[index] = target
            }
        }
        projectStop?.phase = .reviewing
        if members.isEmpty { projectStop?.error = "No activity remains in this project." }
    }

    func dismissProjectStop() async {
        guard let state = projectStop, !state.busy else { return }
        // Reserve the global action until all controller handles have been released.
        projectStop?.phase = .preparing
        for target in state.targets {
            if let review = target.review {
                await stopController.discard(review)
                if processActions[target.id]?.review == review { processActions[target.id]?.review = nil }
            }
        }
        projectStop = nil
        projectStopVisible = false
    }

    func reviewProjectForceQuit() {
        guard projectStop?.phase == .result, projectStop?.error == nil,
              projectStop?.survivors.isEmpty == false else { return }
        projectStop?.phase = .reviewingForce
    }

    func cancelProjectForceQuit() {
        guard projectStop?.phase == .reviewingForce else { return }
        projectStop?.phase = .result
    }

    func executeProjectStop() {
        guard let state = projectStop, !isScanning, state.error == nil,
              state.phase == .reviewing || state.phase == .reviewingForce else { return }
        let force = state.phase == .reviewingForce
        let targets = force ? state.survivors : state.eligible
        guard !targets.isEmpty else { return }
        projectStop?.phase = .pending
        timer?.invalidate()
        isScanning = true
        Task {
            guard await collectSnapshot() else {
                projectStop?.error = "Refresh failed. No stop requests were sent. Close this review and try again."
                projectStop?.phase = .result
                return
            }
            let members = projectMembers(state.path)
            let scopeMatches = force || Set(members.map(\.id)) == Set(state.targets.map(\.id))
            let membershipMatches = targets.allSatisfy { target in
                guard let current = activitiesByID[target.id] else { return false }
                return current.association == target.activity.association &&
                    current.workingDirectory == target.activity.workingDirectory &&
                    current.ownerID == target.activity.ownerID && current.executable == target.activity.executable &&
                    current.kind == target.activity.kind && current.automationSession == target.activity.automationSession
            }
            guard scopeMatches && membershipMatches && state.associationRevision == associationRevision else {
                projectStop?.error = "Project activity changed. No stop requests were sent. Close this review and review the project again."
                projectStop?.phase = .result
                return
            }
            let controller = stopController
            await withTaskGroup(of: (ProcessIdentity, StopOutcome).self) { group in
                for target in targets {
                    guard let review = target.review else { continue }
                    processActions[target.id] = .init(phase: .pending, review: review)
                    group.addTask {
                        do {
                            let outcome = try await (force ? controller.requestForceQuit(review) : controller.requestStop(review))
                            return (target.id, outcome)
                        } catch { return (target.id, .failed((error as? StopFailure) ?? .signalFailed)) }
                    }
                }
                for await (identity, outcome) in group {
                    guard let index = projectStop?.targets.firstIndex(where: { $0.id == identity }) else { continue }
                    let retained = !force && outcome == .stillRunning ? projectStop?.targets[index].review : nil
                    projectStop?.targets[index].outcome = outcome
                    projectStop?.targets[index].review = retained
                    processActions[identity] = .init(phase: .result, review: retained, outcome: outcome)
                }
            }
            projectStop?.phase = .result
            refresh()
        }
    }
}
