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

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = AppModel()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var previewWindow: NSWindow?
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        #if DEBUG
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
        model.dismiss = { [weak self] in self?.popover.performClose(nil) }
        installMenu()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.refresh() }
        }
        model.refresh()
        if CommandLine.arguments.contains("--preview-window") { showPreviewWindow() }
        else if CommandLine.arguments.contains("--show") { togglePopover() }
    }
    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        let available = button.window?.screen?.visibleFrame.height ?? 800
        model.panelHeight = max(320, min(640, available - 70))
        popover.contentSize = NSSize(width: 460, height: model.panelHeight)
        NSApplication.shared.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        model.setPopoverOpen(true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { togglePopover() }
        return true
    }
    func popoverDidClose(_ notification: Notification) { model.setPopoverOpen(false) }
    func applicationWillTerminate(_ notification: Notification) {
        model.stopMonitoring()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    private func installMenu() {
        let menu = NSMenu(), application = NSMenuItem(), appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Lookout", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        application.submenu = appMenu; menu.addItem(application)
        let editItem = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit; menu.addItem(editItem)
        NSApplication.shared.mainMenu = menu
    }
    #if DEBUG
    private func captureForDevelopment(to path: String) {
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
            if CommandLine.arguments.contains("--detail") { model.selected = model.relevantActivities.first { !$0.sockets.isEmpty } }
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
    private func showPreviewWindow() {
        // Development-only host for inspecting the same native content without the status item.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 640), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Lookout — Development Preview"
        window.contentView = NSHostingView(rootView: PopoverView(model: model))
        window.center(); window.makeKeyAndOrderFront(nil)
        previewWindow = window
        model.setPopoverOpen(true)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
