import SwiftUI
import LookoutCore

struct ActivityDetailView: View {
    @ObservedObject var model: AppModel
    let activity: Activity
    @State private var copied = false
    @State private var showingProcessDetails = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            navigation
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    summary
                    if !model.selectedIsRunning {
                        notice("This process is no longer in the latest snapshot. These are its last observed details.", symbol: "clock")
                    }
                    if model.scanError != nil {
                        notice("These details may be stale because the last scan failed.", symbol: "exclamationmark.triangle")
                    }
                    resources
                    connections
                    project
                    command
                    processDetails
                }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel("Activity details")
            footer
        }
        .onChange(of: activity.command) { _, _ in copied = false }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }

    private var navigation: some View {
        HStack {
            Button { model.selected = nil } label: {
                Label("Back", systemImage: "chevron.left")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12).frame(height: 30)
                    .modifier(DetailNavigationSurface())
            }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("Back to activities")
            Spacer()
            Text("Activity details").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: activity.kind.symbol)
                .font(.system(size: 21, weight: .regular, design: .rounded)).foregroundStyle(.secondary)
                .frame(width: 48, height: 48)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(activity.name).font(.system(size: 21, weight: .semibold, design: .rounded))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Image(systemName: model.selectedIsRunning ? "circle.fill" : "clock")
                        .font(.system(size: model.selectedIsRunning ? 5 : 10, design: .rounded))
                        .foregroundStyle(model.scanError != nil ? Color.orange : .secondary)
                    Text(model.selectedIsRunning ? "Observed running" : "No longer observed")
                    Text("·")
                    Text(verbatim: "PID \(activity.identity.pid)").monospacedDigit()
                }.font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 4).padding(.bottom, 4)
    }

    private var resources: some View {
        HStack(spacing: 0) {
            metric("Memory", value: activity.memoryBytes == nil ? "—" : DisplayFormat.memory(activity.memoryBytes))
                .help("Resident memory estimate. Shared pages can be counted more than once across processes.")
            Divider().frame(height: 28)
            metric("CPU", value: activity.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—")
                .help(activity.cpuPercent == nil ? "Unavailable until measured" : "CPU can exceed 100% across multiple cores.")
            Divider().frame(height: 28)
            metric("Runtime", value: !model.selectedIsRunning || activity.startDate == nil ? "—" : DisplayFormat.runtime(since: activity.startDate))
                .help(model.selectedIsRunning ? "Elapsed time since process start." : "Final runtime is unavailable after the process is no longer observed.")
        }.padding(.vertical, 14).background { cardSurface }
    }

    private var connections: some View {
        card("Ports & bindings", symbol: "network", badge: String(activity.sockets.count)) {
            if activity.sockets.isEmpty {
                HStack(spacing: 9) {
                    Image(systemName: "network").font(.system(size: 16, design: .rounded)).foregroundStyle(.tertiary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No open ports").font(.system(size: 12, weight: .medium, design: .rounded))
                        caption("No listening TCP or bound UDP sockets observed.")
                    }
                }.padding(.vertical, 3)
            }
            ForEach(Array(activity.sockets.enumerated()), id: \.element.id) { index, socket in
                if index > 0 { Divider().padding(.vertical, 3) }
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(socket.endpoint).font(.system(size: 13, weight: .medium, design: .rounded))
                            .monospacedDigit().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        badge("\(socket.transport.rawValue) · \(socket.family)")
                    }
                    HStack(spacing: 8) {
                        Text(socket.bindingLabel).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button { model.copy(socket.endpoint) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(DetailCapsuleButtonStyle()).focusEffectDisabled()
                            .help("Copy endpoint").accessibilityLabel("Copy \(socket.endpoint)")
                        if socket.transport == .tcp {
                            Menu {
                                ForEach(["http", "https"], id: \.self) { scheme in
                                    if let url = socket.webURL(scheme: scheme) {
                                        Button("Open \(scheme.uppercased())") { NSWorkspace.shared.open(url) }
                                    }
                                }
                            } label: {
                                Label("Open service", systemImage: "arrow.up.right")
                            }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                                .font(.system(size: 11, weight: .medium, design: .rounded)).controlSize(.small).fixedSize()
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(.quaternary.opacity(0.5), in: Capsule()).focusEffectDisabled()
                                .accessibilityLabel("Open service at \(socket.endpoint)")
                        }
                    }
                }
            }
            if activity.sockets.contains(where: { $0.bindingLabel == "All interfaces" }) {
                caption("Binding to all interfaces does not establish internet reachability.")
            }
        }
    }

    private var project: some View {
        card("Project association", symbol: "folder", badge: activity.association.confidence?.rawValue ?? "Unassigned") {
            VStack(alignment: .leading, spacing: 5) {
                Text(activity.projectName).font(.system(size: 14, weight: .semibold, design: .rounded))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let path = activity.association.path { selectableValue(DisplayFormat.shortPath(path)) }
            }
            caption(activity.association.reason)
            ForEach(activity.association.conflicts, id: \.self) { path in
                Label(DisplayFormat.shortPath(path), systemImage: "exclamationmark.circle")
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let path = activity.association.path {
                    Button { model.reveal(path) } label: { Label("Reveal in Finder", systemImage: "folder") }
                        .buttonStyle(DetailCapsuleButtonStyle()).focusEffectDisabled()
                        .accessibilityLabel("Reveal project in Finder")
                }
                if model.selectedIsRunning {
                    Button(activity.association.path == nil ? "Assign project…" : "Change project…") { model.assignProject(to: activity.identity) }
                        .buttonStyle(DetailCapsuleButtonStyle()).focusEffectDisabled()
                        .help("This assignment lasts for this process identity only.")
                        .accessibilityLabel(activity.association.path == nil ? "Assign project temporarily" : "Change temporary project assignment")
                }
            }
        }
    }

    private var command: some View {
        card("Command", symbol: "terminal", badge: "Redacted") {
            selectableValue(activity.command ?? "Command unavailable")
                .padding(11).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 11))
            HStack(alignment: .center, spacing: 12) {
                caption("Credential arguments are hidden.")
                Spacer(minLength: 0)
                Button {
                    guard let command = activity.command else { return }
                    model.copy(command); copied = true
                } label: { Label(copied ? "Copied" : "Copy command", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(DetailCapsuleButtonStyle()).focusEffectDisabled().disabled(activity.command == nil)
                    .accessibilityLabel(copied ? "Copied redacted command" : "Copy redacted command")
            }
            caption("Some command formats cannot be displayed safely.")
        }
    }

    private var processDetails: some View {
        DisclosureGroup(isExpanded: $showingProcessDetails) {
            VStack(alignment: .leading, spacing: 12) {
                detailRow("Process ID", String(activity.identity.pid))
                detailRow("Owner", activity.ownerID.map { $0 == getuid() ? "You · UID \($0)" : "UID \($0)" } ?? "Unavailable")
                detailRow("First seen", activity.firstSeen.formatted(date: .abbreviated, time: .standard))
                detailRow("Observed parent", activity.parentPID.map { "PID \($0)" } ?? "Unavailable")
                detailRow("Start identity", activity.identity.isVerified ? "Verified in current boot" : "Unavailable")
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    caption("Executable")
                    selectableValue(activity.executable ?? "Unavailable")
                }
                VStack(alignment: .leading, spacing: 6) {
                    caption("Working directory")
                    selectableValue(activity.workingDirectory.map(DisplayFormat.shortPath) ?? "Unavailable · not provided by macOS")
                }
                caption("The observed parent does not establish launch history. CPU can exceed 100% across cores; resident memory estimates can include shared pages.")
            }.padding(.top, 12)
        } label: {
            Label("Process details", systemImage: "info.circle")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
        }.tint(.primary).focusEffectDisabled().padding(14).background { cardSurface }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                Label("Monitoring only", systemImage: "eye")
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                Spacer()
                Button("Stop process…", role: .destructive) {}
                    .buttonStyle(DetailCapsuleButtonStyle()).disabled(true)
                    .help("Stop controls will be enabled after targeted shutdown verification.")
            }.padding(.horizontal, 16).padding(.vertical, 11)
        }
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(reduceTransparency ? Color(nsColor: .controlBackgroundColor) : colorScheme == .dark ? .white.opacity(0.035) : .white.opacity(0.5))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(contrast == .increased ? 0.3 : 0.055), lineWidth: 1) }
            .allowsHitTesting(false)
    }
    private func card<Content: View>(_ title: String, symbol: String, badge value: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: symbol).foregroundStyle(.secondary)
                Text(title).fontWeight(.semibold)
                Spacer(minLength: 4)
                if let value { badge(value) }
            }.font(.system(size: 12, design: .rounded))
            content()
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background { cardSurface }
    }
    private func metric(_ label: String, value: String) -> some View {
        VStack(spacing: 5) {
            Text(value).font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label): \(value == "—" ? "Unavailable" : value)")
    }
    private func badge(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.quaternary.opacity(0.4), in: Capsule()).fixedSize()
    }
    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled).monospacedDigit()
        }.font(.system(size: 11, design: .rounded)).fixedSize(horizontal: false, vertical: true)
    }
    private func selectableValue(_ value: String) -> some View {
        Text(value).font(.system(size: 11, design: .rounded)).textSelection(.enabled).lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }
    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func notice(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary).padding(10)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct DetailCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(isEnabled ? .primary : .secondary)
            .padding(.horizontal, 11).frame(minHeight: 28)
            .background(.quaternary.opacity(configuration.isPressed ? 0.8 : 0.5), in: Capsule())
            .opacity(isEnabled ? 1 : 0.45).contentShape(Capsule())
    }
}

private struct DetailNavigationSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content.background(.quaternary.opacity(0.5), in: Capsule())
        }
    }
}

struct PreferencesView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.showingPreferences = false } label: { Label("Back", systemImage: "chevron.left") }.buttonStyle(.borderless)
                Spacer()
                Text("Preferences").font(.system(size: 12, weight: .medium, design: .rounded))
            }.padding(14)
            Divider()
            Form {
                Section("Monitoring") {
                    Picker("While open", selection: $model.openInterval) { Text("Every 3 seconds").tag(3.0); Text("Every 5 seconds").tag(5.0) }
                    Picker("While closed", selection: $model.closedInterval) { Text("Every 15 seconds").tag(15.0); Text("Every 30 seconds").tag(30.0) }
                    Text("Slow or failed scans back off automatically. Monitoring continues while Lookout is in the menu bar.")
                        .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                }
                Section("Privacy & access") {
                    Text("Lookout uses the process information available to your macOS user. Missing fields remain unavailable.")
                    Text("Commands are redacted before display or copying. This build stores no activity history and sends no telemetry.")
                }
                Section("About this build") {
                    Text("Testing alpha · Project outline")
                    Button("Keep window open") { model.openWindow?() }
                    Button("Copy diagnostic summary") { model.copy(model.diagnosticSummary) }
                    Text("Diagnostics contain system version, scan counts, timing, and availability. Project paths and commands are excluded.").font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                    Text("Session-specific grouping, stop controls, saved project rules, history, and launch at login are planned for later milestones.")
                }
            }.formStyle(.grouped).font(.system(size: 12, design: .rounded))
            Spacer(minLength: 0)
            Divider()
            HStack { Text("Lookout 0.1.0").font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary); Spacer(); Button("Quit Lookout") { NSApplication.shared.terminate(nil) }.controlSize(.small) }.padding(14)
        }
    }
}
