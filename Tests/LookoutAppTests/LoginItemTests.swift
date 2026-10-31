import Foundation
import Testing
@testable import Lookout

@MainActor private final class FakeLoginItemService: LoginItemService {
    var status: LoginItemStatus = .notRegistered
    var unavailabilityReason: String?
    var registeredStatus: LoginItemStatus = .enabled
    var registerError: Error?
    var unregisterError: Error?
    var registerCalls = 0
    var unregisterCalls = 0
    var settingsCalls = 0
    var suspendUnregister = false
    var pendingUnregister: CheckedContinuation<Void, Never>?

    func register() throws {
        registerCalls += 1
        if let registerError { throw registerError }
        status = registeredStatus
    }
    func unregister() async throws {
        unregisterCalls += 1
        if suspendUnregister { await withCheckedContinuation { pendingUnregister = $0 } }
        if let unregisterError { throw unregisterError }
        status = .notRegistered
    }
    func openSettings() { settingsCalls += 1 }
}

@MainActor struct LoginItemTests {
    @Test func readingStatusNeverRegistersAndExternalChangesAreAuthoritative() async {
        let service = FakeLoginItemService()
        let observed = LoginItemController(service: service)
        #expect(observed.status == .notRegistered)
        service.status = .enabled
        observed.refresh()
        #expect(observed.status == .enabled)
        service.status = .requiresApproval
        observed.refresh()
        #expect(observed.status == .requiresApproval)
        await observed.setEnabled(true)
        #expect(service.registerCalls == 0)
        #expect(service.unregisterCalls == 0)
        service.status = .notRegistered
        observed.refresh()
        #expect(!observed.status.isRegistered)
        #expect(service.registerCalls == 0)
    }

    @Test func enablingUsesReturnedStatusIncludingApprovalAndMissingRegistration() async {
        for status in [LoginItemStatus.enabled, .requiresApproval, .notRegistered, .notFound] {
            let service = FakeLoginItemService()
            service.registeredStatus = status
            let controller = LoginItemController(service: service)
            await controller.setEnabled(true)
            #expect(controller.status == status)
            #expect(service.registerCalls == 1)
            #expect(!controller.isUpdating)
            #expect((controller.errorMessage == nil) == status.isRegistered)
        }
    }

    @Test func disablingEnabledOrPendingItemsUnregistersWithoutReregistering() async {
        for status in [LoginItemStatus.enabled, .requiresApproval] {
            let service = FakeLoginItemService()
            service.status = status
            let controller = LoginItemController(service: service)
            await controller.setEnabled(false)
            #expect(controller.status == .notRegistered)
            #expect(controller.errorMessage == nil)
            #expect(service.unregisterCalls == 1)
            await controller.setEnabled(false)
            #expect(service.unregisterCalls == 1)
            #expect(service.registerCalls == 0)
        }
    }

    @Test func failuresKeepSystemStateAndHideFrameworkErrorDetails() async {
        let sentinel = "PRIVATE_LOGIN_ERROR_SENTINEL"
        let failure = NSError(domain: sentinel, code: 1, userInfo: [NSLocalizedDescriptionKey: sentinel])
        let service = FakeLoginItemService()
        service.registerError = failure
        let observed = LoginItemController(service: service)
        await observed.setEnabled(true)
        #expect(observed.status == .notRegistered)
        #expect(observed.errorMessage?.contains("Could not enable") == true)
        #expect(observed.errorMessage?.contains(sentinel) == false)
        service.status = .enabled
        service.unregisterError = failure
        await observed.setEnabled(false)
        #expect(observed.status == .enabled)
        #expect(observed.errorMessage?.contains("Could not disable") == true)
        #expect(observed.errorMessage?.contains(sentinel) == false)
        #expect(!observed.isUpdating)
    }

    @Test func developmentLocationsAndUnknownStatusCannotChangeRegistration() async {
        let service = FakeLoginItemService()
        service.unavailabilityReason = "Install the app first."
        let controller = LoginItemController(service: service)
        await controller.setEnabled(true)
        #expect(controller.unavailabilityReason != nil)
        #expect(service.registerCalls == 0)
        service.unavailabilityReason = nil
        service.status = .unknown
        await controller.setEnabled(true)
        #expect(service.registerCalls == 0)
        controller.openSettings()
        #expect(service.settingsCalls == 1)
    }

    @Test func inFlightUnregistrationRejectsDuplicateAndOppositeRequests() async throws {
        let service = FakeLoginItemService()
        service.status = .enabled
        service.suspendUnregister = true
        let controller = LoginItemController(service: service)
        let request = Task { await controller.setEnabled(false) }
        for _ in 0..<100 where service.pendingUnregister == nil { await Task.yield() }
        let pending = try #require(service.pendingUnregister)
        #expect(controller.isUpdating)
        await controller.setEnabled(false)
        await controller.setEnabled(true)
        #expect(service.unregisterCalls == 1)
        #expect(service.registerCalls == 0)
        pending.resume()
        await request.value
        #expect(controller.status == .notRegistered)
        #expect(!controller.isUpdating)
    }

    @Test func installedLocationCheckUsesDirectoryBoundariesAndResolvesSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let applications = root.appendingPathComponent("Applications")
        try FileManager.default.createDirectory(at: applications, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let external = root.appendingPathComponent("build/Lookout.app")
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let linked = applications.appendingPathComponent("Linked.app")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: external)
        let roots = [applications]
        #expect(SystemLoginItemService.isInstalledApp(applications.appendingPathComponent("Lookout.app"), applicationsDirectories: roots))
        #expect(SystemLoginItemService.isInstalledApp(applications.appendingPathComponent("Utilities/Lookout.app"), applicationsDirectories: roots))
        #expect(!SystemLoginItemService.isInstalledApp(root.appendingPathComponent("ApplicationsOther/Lookout.app"), applicationsDirectories: roots))
        #expect(!SystemLoginItemService.isInstalledApp(external, applicationsDirectories: roots))
        #expect(!SystemLoginItemService.isInstalledApp(linked, applicationsDirectories: roots))
        #expect(!SystemLoginItemService.isInstalledApp(applications.appendingPathComponent("Lookout"), applicationsDirectories: roots))
    }
}
