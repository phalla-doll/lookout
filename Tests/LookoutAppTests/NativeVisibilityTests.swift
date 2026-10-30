import AppKit
import Testing
@testable import Lookout

/// Brief compositor check; opt in so the regular suite never creates on-screen windows.
@MainActor struct NativeVisibilityTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LOOKOUT_NATIVE_VISIBILITY"] == "1"))
    func compositorReportsCoveredRevealedAndClosedWindows() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let screen = try #require(NSScreen.main)
        let frame = NSRect(x: screen.visibleFrame.maxX - 150, y: screen.visibleFrame.minY + 30, width: 120, height: 100)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        let cover = NSWindow(contentRect: frame.insetBy(dx: -5, dy: -5), styleMask: [.borderless], backing: .buffered, defer: false)
        for surface in [window, cover] {
            surface.isReleasedWhenClosed = false
            surface.level = .floating
            surface.isOpaque = true
            surface.hasShadow = false
            surface.backgroundColor = .windowBackgroundColor
        }
        defer { cover.orderOut(nil); window.orderOut(nil); cover.close(); window.close() }
        func visible() -> Bool {
            InterfaceVisibility.isVisible(applicationHidden: false,
                window: .init(window: window, isShown: window.isVisible), popover: .init())
        }
        func awaitVisibility(_ expected: Bool) async throws {
            for _ in 0..<60 {
                // XCTest has no NSApplication.run(); deliver WindowServer events explicitly.
                while let event = app.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
                    app.sendEvent(event)
                }
                app.updateWindows()
                if visible() == expected { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(visible() == expected)
        }
        window.orderFrontRegardless()
        try await awaitVisibility(true)
        cover.orderFrontRegardless()
        try await awaitVisibility(false)
        cover.orderOut(nil)
        try await awaitVisibility(true)
        window.orderOut(nil)
        try await awaitVisibility(false)
    }
}
