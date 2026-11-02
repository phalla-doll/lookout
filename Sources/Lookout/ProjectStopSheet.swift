import SwiftUI
import LookoutCore

struct ProjectStopSheet: View {
    @ObservedObject var model: AppModel
    @FocusState private var cancelFocused: Bool

    var body: some View {
        if let state = model.projectStop {
            VStack(alignment: .leading, spacing: 14) {
                Label(title(state), systemImage: "stop.circle")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                Text(state.name).font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(DisplayFormat.shortPath(state.path)).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                if let error = state.error {
                    Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if state.busy {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(state.phase == .preparing ? "Checking project activity…" : "Stopping processes and checking outcomes…")
                    }
                }
                if state.phase == .reviewingForce {
                    Text("Force Quit immediately ends the listed survivors. Unsaved work may be lost or data left incomplete.")
                } else if state.phase == .reviewing {
                    Text("Requests termination of the eligible processes below. Unsaved work and active tasks may be interrupted.")
                    Text("Includes project activity hidden by search or filters. Excluded activity and replacement processes will not be stopped.")
                        .foregroundStyle(.secondary)
                } else if state.phase == .result {
                    Text(summary(state)).fontWeight(.medium)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(state.phase == .reviewingForce ? state.survivors : state.targets) { target in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(target.activity.name).fontWeight(.semibold)
                                    Spacer()
                                    Text("PID \(target.id.pid)").monospacedDigit().foregroundStyle(.secondary)
                                }
                                if !target.activity.tcpPorts.isEmpty {
                                    Text("TCP \(target.activity.tcpPorts.map(String.init).joined(separator: ", "))")
                                        .foregroundStyle(.secondary)
                                }
                                Text(state.phase == .reviewingForce ? "Still running · selected for Force Quit" : target.message)
                                    .foregroundStyle(target.exclusion == nil ? Color.secondary : Color.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                                if state.phase == .reviewing {
                                    Text(target.activity.association.reason).foregroundStyle(.secondary)
                                        .font(.system(size: 10, design: .rounded))
                                }
                            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }.frame(minHeight: 80, maxHeight: 260)
                HStack {
                    Spacer()
                    if state.phase == .reviewingForce {
                        Button("Cancel") { model.cancelProjectForceQuit() }
                            .keyboardShortcut(.defaultAction).focused($cancelFocused)
                        Button("Force Quit \(state.survivors.count) processes", role: .destructive) { model.executeProjectStop() }
                            .disabled(model.isScanning)
                    } else {
                        Button(state.phase == .result ? "Done" : "Cancel") {
                            Task { await model.dismissProjectStop() }
                        }.keyboardShortcut(.defaultAction).focused($cancelFocused).disabled(state.busy)
                        if state.phase == .reviewing {
                            Button("Stop \(state.eligible.count) processes", role: .destructive) { model.executeProjectStop() }
                                .disabled(state.eligible.isEmpty || model.isScanning || state.error != nil)
                        } else if state.phase == .result, !state.survivors.isEmpty, state.error == nil {
                            Button("Force Quit remaining…", role: .destructive) { model.reviewProjectForceQuit() }
                        }
                    }
                }
            }
            .font(.system(size: 12, design: .rounded))
            .padding(24).frame(width: 440, height: 560)
            .interactiveDismissDisabled()
            .onAppear { cancelFocused = true }
            .onExitCommand {
                if state.phase == .reviewingForce { model.cancelProjectForceQuit() }
                else if !state.busy { Task { await model.dismissProjectStop() } }
            }
        }
    }

    private func title(_ state: ProjectStopState) -> String {
        switch state.phase {
        case .preparing, .reviewing: return "Stop project activity?"
        case .pending: return "Stopping project activity"
        case .result: return "Project stop results"
        case .reviewingForce: return "Force quit remaining processes?"
        }
    }

    private func summary(_ state: ProjectStopState) -> String {
        let stopped = state.targets.filter { $0.outcome == .stopped }.count
        let running = state.targets.filter { $0.outcome == .stillRunning }.count
        let excluded = state.targets.filter { $0.exclusion != nil }.count
        let other = state.targets.filter { $0.outcome != nil && $0.outcome != .stopped && $0.outcome != .stillRunning }.count
        return "\(stopped) stopped · \(running) still running · \(excluded) excluded" + (other > 0 ? " · \(other) need attention" : "")
    }
}
