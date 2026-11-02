import SwiftUI

struct PreferencesView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var loginItem: LoginItemController
    @State private var copiedDiagnostics = false

    init(model: AppModel) {
        self.model = model
        self.loginItem = model.loginItem
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            navigation
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    startup
                    monitoring
                    privacy
                    about
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel("Preferences")
            footer
        }
        .onAppear { loginItem.refresh() }
        .task(id: copiedDiagnostics) {
            guard copiedDiagnostics else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copiedDiagnostics = false }
        }
    }

    private var startup: some View {
        card("Startup", symbol: "power") {
            Toggle("Launch at login", isOn: Binding(
                get: { loginItem.status.isRegistered },
                set: { enabled in Task { await loginItem.setEnabled(enabled) } }
            ))
            .toggleStyle(.switch)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .disabled(loginItem.isUpdating || loginItem.unavailabilityReason != nil || loginItem.status == .unknown)
            .accessibilityValue(startupAccessibilityValue)
            caption(startupDescription)
            if let error = loginItem.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if loginItem.status == .requiresApproval || loginItem.status == .unknown || loginItem.errorMessage != nil ||
                (loginItem.unavailabilityReason != nil && loginItem.status.isRegistered) {
                Button("Open Login Items Settings") { loginItem.openSettings() }
                    .buttonStyle(LookoutCapsuleButtonStyle())
            }
        }
    }

    private var startupAccessibilityValue: String {
        switch loginItem.status {
        case .unknown: "Unavailable"
        case .requiresApproval: "Requires approval in System Settings"
        default: loginItem.status.isRegistered ? "On" : "Off"
        }
    }

    private var startupDescription: String {
        if let reason = loginItem.unavailabilityReason { return reason }
        if loginItem.isUpdating { return "Updating launch at login…" }
        switch loginItem.status {
        case .notRegistered: return "Off. Enable to start Lookout in the menu bar when you sign in."
        case .enabled: return "On. Lookout starts in the menu bar without opening its window."
        case .requiresApproval: return "Registered, but macOS approval is required. Allow Lookout in Login Items to start it at login."
        case .notFound: return "macOS has no login item for this copy. Enable to register it."
        case .unknown: return "Login item status is unavailable. Check Login Items in System Settings."
        }
    }

    private var navigation: some View {
        HStack {
            Button { model.showingPreferences = false } label: {
                Label("Back", systemImage: "chevron.left")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12).frame(height: 30)
                    .modifier(LookoutNavigationSurface())
            }
            .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("Back to activities")
            Spacer()
            Text("Preferences")
                .font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var monitoring: some View {
        card("Monitoring", symbol: "waveform.path") {
            intervalRow("While visible", selection: $model.openInterval, options: [3, 5])
            Divider()
            intervalRow("In background", selection: $model.closedInterval, options: [15, 30])
            caption("Covered, minimized, and closed windows use the background interval. Slow or failed scans back off.")
                .padding(.top, 2)
        }
    }

    private var privacy: some View {
        card("Privacy & access", symbol: "hand.raised") {
            informationRow("Your macOS access", symbol: "eye", description: "Uses information available to your macOS user. Stopping supported activity requires an explicit review; missing identity or protection checks disable the action.")
            Divider()
            informationRow("Private by default", symbol: "lock", description: "Commands are redacted before display or copying. No activity history or telemetry.")
        }
    }

    private var about: some View {
        card("About Lookout", symbol: "info.circle", badge: "Testing alpha") {
            HStack(spacing: 8) {
                Button { model.openWindow?() } label: {
                    Label("Keep window open", systemImage: "macwindow")
                }
                Button {
                    model.copy(model.diagnosticSummary)
                    copiedDiagnostics = true
                } label: {
                    Label(copiedDiagnostics ? "Copied" : "Copy diagnostics", systemImage: copiedDiagnostics ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel(copiedDiagnostics ? "Copied diagnostic summary" : "Copy diagnostic summary")
            }
            .buttonStyle(LookoutCapsuleButtonStyle()).focusEffectDisabled()
            caption("Diagnostics include system version, scan counts, timing, and availability. Project paths and commands are excluded.")
            DisclosureGroup {
                caption("Project rows offer reviewed stopping of supported processes. Session shutdown, verified browser/helper membership, saved project rules, and history are planned for later milestones.")
                    .padding(.top, 6)
            } label: {
                Text("Coming later").font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
            }
            .tint(.secondary)
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                Text("Lookout \(version)")
                    .font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
                Spacer()
                Button("Quit Lookout") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(LookoutCapsuleButtonStyle()).focusEffectDisabled()
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
        }
    }

    private func card<Content: View>(_ title: String, symbol: String, badge: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: symbol)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.quaternary.opacity(0.4), in: Capsule()).fixedSize()
                }
            }
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background { LookoutCardSurface() }
    }

    private func intervalRow(_ title: String, selection: Binding<Double>, options: [Double]) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 12, weight: .medium, design: .rounded))
            Spacer(minLength: 0)
            Menu {
                Picker(title, selection: selection) {
                    ForEach(options, id: \.self) { interval in
                        Text("Every \(Int(interval)) seconds").tag(interval)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("Every \(Int(selection.wrappedValue)) seconds").monospacedDigit()
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .padding(.horizontal, 10).frame(height: 28)
            .background(.quaternary.opacity(0.5), in: Capsule())
            .accessibilityLabel("Refresh interval \(title.lowercased())")
            .accessibilityValue("Every \(Int(selection.wrappedValue)) seconds")
        }
    }

    private func informationRow(_ title: String, symbol: String, description: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, design: .rounded)).foregroundStyle(.secondary)
                .frame(width: 18, height: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .medium, design: .rounded))
                caption(description)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
