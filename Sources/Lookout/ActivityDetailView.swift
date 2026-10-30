import SwiftUI
import LookoutCore

struct ActivityDetailView: View {
    @ObservedObject var model: AppModel
    let activity: Activity
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.selected = nil } label: { Label("Back", systemImage: "chevron.left") }.buttonStyle(.borderless)
                Spacer()
                Text("Activity details").font(.system(size: 11)).foregroundStyle(.secondary)
            }.padding(.horizontal, 13).padding(.vertical, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    HStack(spacing: 11) {
                        Image(systemName: activity.kind.symbol).font(.system(size: 18)).foregroundStyle(.secondary)
                            .frame(width: 38, height: 38).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(activity.name).font(.system(size: 17, weight: .semibold)).textSelection(.enabled)
                            Text(verbatim: "\(model.selectedIsRunning ? "Observed running" : "No longer observed") · PID \(activity.identity.pid)")
                                .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    if !model.selectedIsRunning {
                        notice("This process is no longer in the latest snapshot. These are its last observed details.", symbol: "clock")
                    }
                    if model.scanError != nil {
                        notice("These details may be stale because the last scan failed.", symbol: "exclamationmark.triangle")
                    }
                    section("Project association") {
                        detailRow("Project", activity.projectName)
                        detailRow("Confidence", activity.association.confidence?.rawValue ?? "Unassigned")
                        Text(activity.association.reason).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if let path = activity.association.path {
                            selectableValue(DisplayFormat.shortPath(path))
                            Button("Reveal project in Finder") { model.reveal(path) }.controlSize(.small)
                        }
                        ForEach(activity.association.conflicts, id: \.self) { path in
                            Label(DisplayFormat.shortPath(path), systemImage: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        if model.selectedIsRunning {
                            Button(activity.association.path == nil ? "Assign project…" : "Change temporary assignment…") { model.assignProject(to: activity.identity) }
                                .buttonStyle(.borderless).font(.system(size: 11))
                        }
                    }
                    section("Process identity") {
                        detailRow("Process ID", String(activity.identity.pid))
                        detailRow("Owner", activity.ownerID.map { $0 == getuid() ? "You · UID \($0)" : "UID \($0)" } ?? "Unavailable")
                        detailRow("Runtime", DisplayFormat.runtime(since: activity.startDate))
                        detailRow("First seen", activity.firstSeen.formatted(date: .abbreviated, time: .standard))
                        detailRow("Observed parent", activity.parentPID.map { "PID \($0) · launch history unknown" } ?? "Unavailable")
                        detailRow("Start identity", activity.identity.isVerified ? "Verified in current boot" : "Unavailable")
                        Text("Executable").font(.system(size: 10)).foregroundStyle(.secondary)
                        selectableValue(activity.executable ?? "Unavailable")
                        Text("Working directory").font(.system(size: 10)).foregroundStyle(.secondary)
                        selectableValue(activity.workingDirectory.map(DisplayFormat.shortPath) ?? "Unavailable · not provided by macOS")
                    }
                    section("Command · redacted") {
                        selectableValue(activity.command ?? "Command unavailable")
                        Button {
                            guard let command = activity.command else { return }
                            model.copy(command); copied = true
                        } label: { Label(copied ? "Copied" : "Copy redacted command", systemImage: copied ? "checkmark" : "doc.on.doc") }
                            .buttonStyle(.borderless).font(.system(size: 11)).disabled(activity.command == nil)
                        Text("Credential arguments are hidden. Some command formats cannot be displayed safely.")
                            .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    section("Ports & bindings") {
                        if activity.sockets.isEmpty {
                            Text("No listening TCP or bound UDP sockets observed.").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        ForEach(activity.sockets) { socket in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(socket.transport.rawValue) · \(socket.family)").font(.system(size: 11, weight: .medium))
                                    Spacer()
                                    Button { model.copy(socket.endpoint) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy endpoint").accessibilityLabel("Copy \(socket.endpoint)")
                                }
                                Text(socket.endpoint).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                HStack {
                                    Text(socket.bindingLabel).font(.system(size: 10)).foregroundStyle(.secondary)
                                    Spacer()
                                    if socket.transport == .tcp {
                                        Menu("Open service") {
                                            ForEach(["http", "https"], id: \.self) { scheme in
                                                if let url = socket.webURL(scheme: scheme) {
                                                    Button("Open \(scheme.uppercased())") { NSWorkspace.shared.open(url) }
                                                }
                                            }
                                        }.controlSize(.small).fixedSize()
                                    }
                                }
                            }.padding(9).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                        }
                        if activity.sockets.contains(where: { $0.bindingLabel == "All interfaces" }) {
                            Text("Binding to all interfaces does not establish internet reachability.").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    section("Resources") {
                        detailRow("Resident memory estimate", DisplayFormat.memory(activity.memoryBytes))
                        detailRow("CPU", activity.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "Unavailable until measured")
                        Text("CPU can exceed 100% across multiple cores. Summed resident memory may include shared pages more than once.")
                            .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "eye").foregroundStyle(.secondary)
                Text("Monitoring only in this build").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button("Stop process…", role: .destructive) {}.controlSize(.small).disabled(true)
                    .help("Stop controls will be enabled after targeted shutdown verification.")
            }.padding(12)
        }
    }
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) { Text(title).font(.system(size: 11, weight: .semibold)); content() }
    }
    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
    }
    private func selectableValue(_ value: String) -> some View {
        Text(value).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .padding(9).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
    private func notice(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 11)).foregroundStyle(.secondary).padding(10)
            .frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }
}

struct PreferencesView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { model.showingPreferences = false } label: { Label("Back", systemImage: "chevron.left") }.buttonStyle(.borderless)
                Spacer()
                Text("Preferences").font(.system(size: 12, weight: .medium))
            }.padding(14)
            Divider()
            Form {
                Section("Monitoring") {
                    Picker("While open", selection: $model.openInterval) { Text("Every 3 seconds").tag(3.0); Text("Every 5 seconds").tag(5.0) }
                    Picker("While closed", selection: $model.closedInterval) { Text("Every 15 seconds").tag(15.0); Text("Every 30 seconds").tag(30.0) }
                    Text("Slow or failed scans back off automatically. Monitoring continues while Lookout is in the menu bar.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Section("Privacy & access") {
                    Text("Lookout uses the process information available to your macOS user. Missing fields remain unavailable.")
                    Text("Commands are redacted before display or copying. This build stores no activity history and sends no telemetry.")
                }
                Section("About this build") {
                    Text("Testing alpha · Project outline")
                    Button("Keep window open") { model.openWindow?() }
                    Button("Copy diagnostic summary") { model.copy(model.diagnosticSummary) }
                    Text("Diagnostics contain system version, scan counts, timing, and availability. Project paths and commands are excluded.").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text("Session-specific grouping, stop controls, saved project rules, history, and launch at login are planned for later milestones.")
                }
            }.formStyle(.grouped).font(.system(size: 12))
            Spacer(minLength: 0)
            Divider()
            HStack { Text("Lookout 0.1.0").font(.system(size: 10)).foregroundStyle(.secondary); Spacer(); Button("Quit Lookout") { NSApplication.shared.terminate(nil) }.controlSize(.small) }.padding(14)
        }
    }
}
