import AppKit
import SwiftUI
import LookoutCore
import CProcess

@main struct LookoutMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model = AppModel(projectRuleStore: ProjectRuleStore())
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var activityWindow: NSWindow?
    private var wakeObserver: NSObjectProtocol?
    private var occlusionObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        #if DEBUG
        if CommandLine.arguments.contains("--light") { NSApplication.shared.appearance = NSAppearance(named: .aqua) }
        else if CommandLine.arguments.contains("--dark") { NSApplication.shared.appearance = NSAppearance(named: .darkAqua) }
        if let index = CommandLine.arguments.firstIndex(of: "--capture"), CommandLine.arguments.indices.contains(index + 1) {
            captureForDevelopment(to: CommandLine.arguments[index + 1])
            return
        }
        #endif
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "binoculars", accessibilityDescription: "Lookout")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "Lookout — local development activity"
        item.button?.target = self
        item.button?.action = #selector(togglePopover)
        item.button?.setAccessibilityLabel("Lookout")
        statusItem = item
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PopoverView(model: model))
        popover.contentSize = NSSize(width: 460, height: model.panelHeight)
        model.dismiss = { [weak self] in self?.closeInterface() }
        model.openWindow = { [weak self] in self?.showActivityWindow() }
        installMenu()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.refresh() }
        }
        // Both hosting windows matter: a popover can remain visible while the activity window is covered.
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateVisibility() }
        }
        model.refresh()
        let firstLaunch = !UserDefaults.standard.bool(forKey: "hasOpenedLookout")
        let event = NSAppleEventManager.shared().currentAppleEvent
        if !LaunchIntent.isBackgroundLaunch(event) {
            UserDefaults.standard.set(true, forKey: "hasOpenedLookout")
        }
        switch LaunchIntent.presentation(arguments: CommandLine.arguments, firstLaunch: firstLaunch, event: event) {
        case .window: showActivityWindow()
        case .popover: togglePopover()
        case .background: break
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) { model.loginItem.refresh() }
    @objc private func togglePopover() {
        if activityWindow?.isVisible == true || activityWindow?.isMiniaturized == true { showActivityWindow(); return }
        guard let button = statusItem?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        let available = button.window?.screen?.visibleFrame.height ?? 800
        model.panelHeight = max(320, min(640, available - 70))
        popover.contentSize = NSSize(width: 460, height: model.panelHeight)
        NSApplication.shared.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        updateVisibility()
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Finder/Dock reopen should always reveal a stable, visible interface.
        showActivityWindow()
        return false
    }
    func popoverDidClose(_ notification: Notification) { updateVisibility() }
    func windowWillClose(_ notification: Notification) {
        updateVisibility(closingWindow: notification.object as? NSWindow)
        NSApplication.shared.setActivationPolicy(.accessory)
    }
    func windowDidMiniaturize(_ notification: Notification) { updateVisibility() }
    func windowDidDeminiaturize(_ notification: Notification) { updateVisibility() }
    func applicationDidHide(_ notification: Notification) { updateVisibility() }
    func applicationDidUnhide(_ notification: Notification) { updateVisibility() }
    func applicationWillTerminate(_ notification: Notification) {
        model.stopMonitoring()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    private func installMenu() {
        let menu = NSMenu(), application = NSMenuItem(), appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Lookout", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        application.submenu = appMenu; menu.addItem(application)
        let editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit; menu.addItem(editItem)
        let viewItem = NSMenuItem(), view = NSMenu(title: "View")
        let open = view.addItem(withTitle: "Open Lookout Window", action: #selector(showActivityWindow), keyEquivalent: "0")
        open.target = self
        let refresh = view.addItem(withTitle: "Refresh Activity", action: #selector(refreshActivity), keyEquivalent: "r")
        refresh.target = self
        view.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        viewItem.submenu = view; menu.addItem(viewItem)
        NSApplication.shared.mainMenu = menu
    }
    #if DEBUG
    private func captureForDevelopment(to path: String) {
        model.setInterfaceVisible(true)
        model.refresh()
        Task { @MainActor in
            while model.isScanning { try? await Task.sleep(for: .milliseconds(20)) }
            guard let snapshot = model.snapshot else {
                print("Native capture unavailable: collection did not complete.")
                NSApplication.shared.terminate(nil)
                return
            }
            if let index = CommandLine.arguments.firstIndex(of: "--query"), CommandLine.arguments.indices.contains(index + 1) { model.query = CommandLine.arguments[index + 1] }
            if CommandLine.arguments.contains("--preferences") { model.showingPreferences = true }
            if CommandLine.arguments.contains("--detail") { model.selected = model.visibleActivities.first { !$0.sockets.isEmpty } }
            let view = NSHostingView(rootView: PopoverView(model: model))
            let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 460, height: 640), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: CommandLine.arguments.contains("--dark") ? .darkAqua : .aqua)
            window.contentView = view
            window.orderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            view.layoutSubtreeIfNeeded()
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                if let png = bitmap.representation(using: .png, properties: [:]) {
                    do { try png.write(to: URL(fileURLWithPath: path)); print("Native capture saved.") }
                    catch { print("Native capture could not be written.") }
                }
            }
            var usage = lo_process_info()
            _ = lo_read_process(getpid(), &usage)
            print("Visible processes: \(snapshot.processCount); sockets: \(snapshot.socketCount); project groups: \(model.groups.count); app resident MB: \(Double(usage.resident_bytes) / 1_048_576)")
            window.orderOut(nil)
            NSApplication.shared.terminate(nil)
        }
    }
    #endif
    @objc private func refreshActivity() { model.refresh() }
    @objc private func showActivityWindow() {
        popover.performClose(nil)
        NSApplication.shared.setActivationPolicy(.regular)
        if activityWindow == nil {
            let available = NSScreen.main?.visibleFrame.height ?? 800
            model.panelHeight = max(320, min(640, available - 70))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: model.panelHeight), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Lookout"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: PopoverView(model: model, isPersistentWindow: true))
            window.center()
            activityWindow = window
        }
        activityWindow?.deminiaturize(nil)
        activityWindow?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        updateVisibility()
    }
    private func closeInterface() {
        if popover.isShown { popover.performClose(nil) }
        else { activityWindow?.performClose(nil) }
    }
    private func updateVisibility(closingWindow: NSWindow? = nil) {
        let popoverWindow = popover.contentViewController?.view.window
        model.setInterfaceVisible(InterfaceVisibility.isVisible(
            applicationHidden: NSApplication.shared.isHidden,
            window: .init(window: activityWindow, isShown: activityWindow?.isVisible == true && activityWindow !== closingWindow),
            popover: .init(window: popoverWindow, isShown: popover.isShown && popoverWindow !== closingWindow)))
    }
}
