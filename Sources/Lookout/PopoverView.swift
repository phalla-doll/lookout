import SwiftUI
import LookoutCore

struct PopoverView: View {
    @ObservedObject var model: AppModel
    var isPersistentWindow = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 0) {
            if model.showingPreferences { PreferencesView(model: model) }
            else if let activity = model.selected {
                ActivityDetailView(model: model, activity: activity, supportsStopReview: isPersistentWindow).id(activity.id)
            }
            else { projectOutline }
        }
        .fontDesign(.rounded)
        .frame(width: 460, height: model.panelHeight)
        .background(reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial))
        .background {
            VStack {
                Button("Focus search") {
                    model.selected = nil; model.showingPreferences = false; searchFocused = true
                }.keyboardShortcut("k", modifiers: .command)
                // A key equivalent also works when details/preferences have no focused SwiftUI control.
                Button("Back or close") { model.goBackOrDismiss() }.keyboardShortcut(.escape, modifiers: [])
            }.frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
        .sheet(isPresented: Binding(
            get: { isPersistentWindow && model.projectStopVisible },
            set: { visible in if !visible { Task { await model.dismissProjectStop() } } }
        )) { ProjectStopSheet(model: model) }
        .onChange(of: model.isInterfaceVisible, initial: true) { _, open in if open { searchFocused = true } }
    }

    private var projectOutline: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search projects, sessions, ports, or processes", text: $model.query)
                    .textFieldStyle(.plain).focused($searchFocused).accessibilityLabel("Search activity")
                if !model.query.isEmpty {
                    Button { model.query = ""; searchFocused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                } else {
                    HStack(spacing: 3) { Image(systemName: "command"); Text("K") }
                        .font(.system(size: 10, design: .rounded)).foregroundStyle(.tertiary)
                        .accessibilityElement(children: .ignore).accessibilityLabel("Command K")
                }
            }
            .font(.system(size: 13, design: .rounded)).padding(.horizontal, 12).padding(.vertical, 10)
            .background(.quaternary.opacity(0.5), in: Capsule())
            .padding(.horizontal, 16).padding(.bottom, 12)
            ActivityFilterBar(selection: $model.filter)
                .padding(.horizontal, 16).padding(.bottom, 14)
            if let error = model.scanError { staleBanner(error) }
            if model.filter == .automation, let discovery = model.snapshot?.agentBrowserDiscovery,
               discovery.isLimited || discovery.verifiedDaemons > 0 {
                Text(discovery.notice).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 8)
            }
            content
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Lookout").font(.system(size: 15, weight: .semibold, design: .rounded))
            Spacer()
            Group {
                if model.isInterfaceVisible {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in freshnessLabel }
                } else { freshnessLabel }
            }.accessibilityElement(children: .combine)
            Button { model.refresh() } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
                .buttonStyle(.borderless).disabled(model.isScanning).accessibilityLabel("Refresh activity").help("Refresh activity")
            Button { model.showingPreferences = true } label: { Image(systemName: "gearshape").frame(width: 24, height: 24) }
                .buttonStyle(.borderless).accessibilityLabel("Preferences").help("Preferences")
        }.padding(.leading, 17).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 12)
    }
    private var freshnessLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: model.scanError != nil ? "exclamationmark.circle" : "circle.fill")
                .font(.system(size: model.scanError != nil ? 10 : 5, design: .rounded))
                .foregroundStyle(model.scanError != nil ? Color.orange : Color.secondary)
            Text(freshness).font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary).monospacedDigit()
        }
    }
    private var freshness: String {
        if model.isScanning { return "Refreshing…" }
        guard let date = model.snapshot?.capturedAt else { return "First scan" }
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if model.scanError != nil { return seconds < 60 ? "Last scan \(seconds)s ago" : "Last scan \(seconds / 60)m ago" }
        return seconds < 3 ? "Updated just now" : "Updated \(seconds)s ago"
    }
    private func staleBanner(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(error).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            Button("Retry") { model.refresh() }.font(.system(size: 11, design: .rounded)).disabled(model.isScanning)
        }.padding(10).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 16).padding(.bottom, 8)
    }
    @ViewBuilder private var content: some View {
        if model.snapshot == nil && model.isScanning {
            emptyView(symbol: "binoculars", title: "Looking around…", description: "Scanning local processes and listening ports.") { ProgressView().controlSize(.small) }
        } else if model.groups.isEmpty {
            let searching = !model.query.isEmpty || model.filter != .projects
            emptyView(symbol: searching ? "magnifyingglass" : "binoculars", title: searching ? "No matching activity" : "All quiet here.", description: searching ? "Try another project, port, or process name." : model.scanError != nil ? "The first scan could not complete. Retry to inspect local activity." : "No development activity was found. Lookout will keep watching.") {
                HStack {
                    Button(searching ? "Clear search & filters" : "Refresh") {
                        if searching { model.query = ""; model.filter = .projects } else { model.refresh() }
                    }
                    if !searching { Button("All processes") { model.filter = .all } }
                }.controlSize(.small)
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(model.outlineRows) { row in
                        ActivityOutlineRowView(row: row, toggle: model.toggle, select: { model.selected = $0 },
                            stopProject: { path in
                                if !isPersistentWindow { model.openWindow?() }
                                Task { await model.prepareProjectStop(path) }
                            }, stopDisabled: model.projectStopDisabled)
                    }
                }.padding(.horizontal, 8).padding(.bottom, 12)
            }.accessibilityLabel("Activities grouped by project")
        }
    }
    private func emptyView<Actions: View>(symbol: String, title: String, description: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: symbol).font(.system(size: 29, weight: .light, design: .rounded)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold, design: .rounded))
            Text(description).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            actions().padding(.top, 2)
            Spacer()
        }.padding(35).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 5) {
                Circle().fill(.secondary).frame(width: 4, height: 4)
                Text("\(model.relevantActivities.count) activities · \(model.portCount) TCP bindings").monospacedDigit()
                Spacer()
                Text("Local preview").foregroundStyle(.tertiary)
                Menu {
                    Text("Lookout · Testing preview")
                    Button("Keep window open") { model.openWindow?() }
                    Button("Copy diagnostic summary") { model.copy(model.diagnosticSummary) }
                    Divider()
                    if let snapshot = model.snapshot {
                        Text("\(snapshot.processCount) visible processes")
                        Text(String(format: "Last scan: %.2f s", snapshot.scanDuration))
                        Divider()
                        ForEach(snapshot.warnings, id: \.self) { Text($0) }
                        Divider()
                    }
                    Button("Quit Lookout") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
                } label: { Image(systemName: "ellipsis").frame(width: 23, height: 20) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More options")
            }.font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 8)
        }
    }
}

private struct ActivityOutlineRowView: View {
    let row: ActivityOutlineRow
    let toggle: (String) -> Void
    let select: (Activity) -> Void
    let stopProject: (String) -> Void
    let stopDisabled: Bool

    var body: some View {
        switch row {
        case .group(let group, let expanded):
            HStack(spacing: 0) {
                ProjectGroupHeader(group: group, isExpanded: expanded) { toggle(group.id) }
                if let path = group.path {
                    Button(role: .destructive) { stopProject(path) } label: {
                        Image(systemName: "stop.circle").frame(width: 26, height: 26)
                    }
                    .buttonStyle(.borderless).disabled(stopDisabled)
                    .accessibilityLabel("Stop project \(group.name)…").help("Stop project…")
                    .padding(.trailing, 6)
                }
            }
        case .notice:
            Text("Project ownership needs a closer look.").font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 34).padding(.bottom, 4)
        case .activity(let activity):
            ActivityRow(activity: activity) { select(activity) }
        }
    }
}

private struct ProjectGroupHeader: View {
    let group: ProjectGroup
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold, design: .rounded))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0)).frame(width: 10)
                Image(systemName: group.id == "shared" ? "person.2" : group.path == nil ? "questionmark.folder" : "folder").font(.system(size: 13, design: .rounded))
                Text(group.name).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                Text("\(group.activities.count)").font(.system(size: 10, design: .rounded)).monospacedDigit()
                Spacer(minLength: 5)
                Text((group.hasMissingMemory && group.memoryBytes != nil ? "≥ " : "") + DisplayFormat.memory(group.memoryBytes))
                    .font(.system(size: 10, design: .rounded)).monospacedDigit()
            }.foregroundStyle(.secondary).padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 8).contentShape(Rectangle())
        }.buttonStyle(.plain).help(group.path.map(DisplayFormat.shortPath) ?? (group.id == "shared" ? "Explicitly shared activity; excluded from project Stop" : "Activity without verified project ownership"))
            .accessibilityLabel("\(group.name), \(group.activities.count) activities")
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
}

struct ActivityRow: View {
    let activity: Activity
    let select: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                Image(systemName: activity.kind.symbol).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
                    .frame(width: 26, height: 26).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(activity.name).font(.system(size: 12, weight: .medium, design: .rounded)).lineLimit(1).truncationMode(.middle)
                        if let port = activity.tcpPorts.first {
                            Text(verbatim: ":\(port)").font(.system(size: 10, design: .rounded)).monospacedDigit().foregroundStyle(.tint)
                            if activity.tcpPorts.count > 1 { Text("+\(activity.tcpPorts.count - 1)").font(.system(size: 9, design: .rounded)).foregroundStyle(.secondary) }
                        }
                    }
                    Text(subtitle).font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 5)
                Text(DisplayFormat.memory(activity.memoryBytes)).font(.system(size: 10, design: .rounded)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold, design: .rounded)).foregroundStyle(.tertiary).opacity(hovering ? 1 : 0)
            }.padding(.leading, 27).padding(.trailing, 8).padding(.vertical, 8).frame(minHeight: 47).contentShape(Rectangle())
                .background(hovering ? Color.primary.opacity(0.045) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(activity.name), process \(activity.identity.pid), TCP ports \(activity.tcpPorts.map(String.init).joined(separator: ", ")), \(subtitle), \(DisplayFormat.memory(activity.memoryBytes))")
            .accessibilityHint("Show activity details")
    }
    private var subtitle: String {
        if let session = activity.automationSession { return "Session daemon · \(session.label)" }
        if !activity.association.conflicts.isEmpty && activity.association.path == nil { return "Conflicting project evidence" }
        if let socket = activity.sockets.first(where: { $0.transport == .tcp }) { return socket.bindingLabel }
        if activity.sockets.contains(where: { $0.transport == .udp }) { return "UDP binding · no TCP listener" }
        return "No listening port · PID \(activity.identity.pid)"
    }
}
