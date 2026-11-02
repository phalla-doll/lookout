import SwiftUI
import LookoutCore

private struct StopAssessmentKey: Hashable {
    let identity: ProcessIdentity
    let capturedAt: Date?
}

struct ActivityDetailView: View {
    @ObservedObject var model: AppModel
    let activity: Activity
    var supportsStopReview = false
    @State private var copied = false
    @State private var showingProcessDetails = false
    @State private var stopReview: StopReview?
    @State private var reviewIsForce = false
    @State private var stopUnavailable: String? = "Checking whether stopping is available…"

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
                    if let message = actionMessage {
                        notice(message, symbol: "info.circle")
                    }
                    resources
                    if let session = activity.automationSession {
                        card("Automation session", symbol: "globe", badge: "Daemon verified") {
                            selectableValue(session.label)
                            caption("agent-browser \(session.version). The local socket owner matches this process identity.")
                            caption("Browser and helper membership is unavailable. Session shutdown is not available.")
                        }
                    }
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
        .task(id: StopAssessmentKey(identity: activity.id, capturedAt: model.snapshot?.capturedAt)) {
            stopUnavailable = "Checking whether stopping is available…"
            let reason = await model.stopUnavailability(for: activity)
            if !Task.isCancelled { stopUnavailable = reason }
        }
        .sheet(item: $stopReview, onDismiss: {
            if let review = model.processActions[activity.id]?.review {
                Task { await model.dismissStopReview(review, force: reviewIsForce) }
            }
        }) { review in
            StopReviewSheet(review: review, force: reviewIsForce) {
                Task {
                    await model.dismissStopReview(review, force: reviewIsForce)
                    stopReview = nil
                }
            } confirm: {
                model.executeStop(review, force: reviewIsForce)
                stopReview = nil
            }
        }
        .onChange(of: activity.command) { _, _ in copied = false }
        .onChange(of: model.processReviewVisible) { _, visible in
            if !visible { stopReview = nil }
        }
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
                    .modifier(LookoutNavigationSurface())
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
                            .buttonStyle(LookoutCapsuleButtonStyle()).focusEffectDisabled()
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
                        .buttonStyle(LookoutCapsuleButtonStyle()).focusEffectDisabled()
                        .accessibilityLabel("Reveal project in Finder")
                }
                if model.selectedIsRunning {
                    Button(activity.association.path == nil ? "Assign project…" : "Change project…") { model.assignProject(to: activity.identity) }
                        .buttonStyle(LookoutCapsuleButtonStyle()).focusEffectDisabled()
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
                    .buttonStyle(LookoutCapsuleButtonStyle()).focusEffectDisabled().disabled(activity.command == nil)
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
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    if actionState?.phase == .pending || actionState?.phase == .preparing {
                        ProgressView().controlSize(.small)
                        Text(actionState?.phase == .pending ? "Checking stop outcome…" : "Preparing review…")
                    } else {
                        Label("Process controls", systemImage: "hand.raised")
                    }
                    Spacer()
                    if !supportsStopReview {
                        Button("Review in window…") { model.openWindow?() }
                            .buttonStyle(LookoutCapsuleButtonStyle())
                            .disabled(stopUnavailable != nil || !model.selectedIsRunning || actionState?.phase == .pending || actionState?.phase == .preparing)
                    } else if let state = actionState, state.outcome == .stillRunning, let review = state.review {
                        Button("Force Quit…", role: .destructive) { model.processReviewVisible = true; reviewIsForce = true; stopReview = review }
                            .buttonStyle(LookoutCapsuleButtonStyle())
                            .disabled(stopUnavailable != nil || !model.selectedIsRunning)
                    } else {
                        Button("Stop process…", role: .destructive) {
                            Task {
                                do {
                                    reviewIsForce = false
                                    stopReview = try await model.prepareStop(for: activity)
                                } catch { /* The model retains a sanitized, visible reason. */ }
                            }
                        }
                        .buttonStyle(LookoutCapsuleButtonStyle())
                        .disabled(stopUnavailable != nil || !model.selectedIsRunning || actionState?.phase == .preparing || actionState?.phase == .pending || actionState?.phase == .reviewing)
                    }
                }.font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                if let reason = stopUnavailable, model.selectedIsRunning {
                    Text(reason).font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(.horizontal, 16).padding(.vertical, 11).disabled(model.projectStop != nil)
        }
    }

    private var actionState: ProcessActionState? { model.processActions[activity.id] }
    private var actionMessage: String? {
        if let error = actionState?.error { return error }
        switch actionState?.outcome {
        case .stopped: return "Stopped. The selected process has exited."
        case .stillRunning:
            return actionState?.review != nil
                ? "This process is still running after the stop request. Force Quit is available through a separate review."
                : "This process is still running. Review its current activity before trying again."
        case .identityChanged: return "The process identity or executable changed. No replacement was targeted. Review its current activity before trying again."
        case .outcomeUnavailable: return "The stop outcome could not be verified. Refresh and inspect the activity before taking further action."
        case .failed(let reason): return reason.errorDescription
        case nil: return nil
        }
    }

    private var cardSurface: some View { LookoutCardSurface() }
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
