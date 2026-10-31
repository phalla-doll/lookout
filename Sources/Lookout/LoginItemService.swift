import Combine
import Foundation
import ServiceManagement

enum LoginItemStatus {
    case notRegistered, enabled, requiresApproval, notFound, unknown

    var isRegistered: Bool { self == .enabled || self == .requiresApproval }
}

@MainActor protocol LoginItemService {
    var status: LoginItemStatus { get }
    var unavailabilityReason: String? { get }
    func register() throws
    func unregister() async throws
    func openSettings()
}

@MainActor struct SystemLoginItemService: LoginItemService {
    private let bundle = Bundle.main

    var status: LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .unknown
        }
    }

    var unavailabilityReason: String? {
        let roots = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                     FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
        guard bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              Self.isInstalledApp(bundle.bundleURL, applicationsDirectories: roots) else {
            return "Install Lookout in Applications before enabling launch at login."
        }
        return nil
    }

    static func isInstalledApp(_ bundleURL: URL, applicationsDirectories: [URL]) -> Bool {
        let path = bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        guard path.pathExtension == "app" else { return false }
        return applicationsDirectories.contains { root in
            let components = root.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            return path.pathComponents.count > components.count && path.pathComponents.starts(with: components)
        }
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() async throws { try await SMAppService.mainApp.unregister() }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// macOS owns the preference. Reading it never registers or repairs a login item.
@MainActor final class LoginItemController: ObservableObject {
    @Published private(set) var status: LoginItemStatus
    @Published private(set) var unavailabilityReason: String?
    @Published private(set) var isUpdating = false
    @Published private(set) var errorMessage: String?
    private let service: any LoginItemService

    init(service: any LoginItemService = SystemLoginItemService()) {
        self.service = service
        status = service.status
        unavailabilityReason = service.unavailabilityReason
    }

    func refresh() {
        status = service.status
        unavailabilityReason = service.unavailabilityReason
    }

    func setEnabled(_ enabled: Bool) async {
        guard !isUpdating else { return }
        refresh()
        errorMessage = nil
        guard unavailabilityReason == nil, status != .unknown else { return }
        // Approval is a system decision; registering again must not bypass it.
        guard enabled ? !status.isRegistered : status != .notRegistered else { return }
        isUpdating = true
        defer { refresh(); isUpdating = false }
        do {
            if enabled { try service.register() }
            else { try await service.unregister() }
            refresh()
            if (enabled && !status.isRegistered) || (!enabled && status != .notRegistered) {
                errorMessage = "macOS has not confirmed the change. Check Login Items in System Settings."
            }
        } catch {
            // Framework errors may contain paths or other system details.
            errorMessage = enabled
                ? "Could not enable launch at login. Check Login Items in System Settings and try again."
                : "Could not disable launch at login. Check Login Items in System Settings and try again."
        }
    }

    func openSettings() { service.openSettings() }
}
