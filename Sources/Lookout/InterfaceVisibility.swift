import AppKit

enum InterfaceVisibility {
    struct Surface {
        var isShown = false
        var isMiniaturized = false
        var isUnoccluded = false

        var isVisible: Bool { isShown && !isMiniaturized && isUnoccluded }

        init(isShown: Bool = false, isMiniaturized: Bool = false, isUnoccluded: Bool = false) {
            self.isShown = isShown
            self.isMiniaturized = isMiniaturized
            self.isUnoccluded = isUnoccluded
        }

        @MainActor init(window: NSWindow?, isShown: Bool) {
            self.init(isShown: isShown, isMiniaturized: window?.isMiniaturized ?? false,
                      isUnoccluded: window?.occlusionState.contains(.visible) ?? false)
        }
    }

    static func isVisible(applicationHidden: Bool, window: Surface, popover: Surface) -> Bool {
        !applicationHidden && (window.isVisible || popover.isVisible)
    }
}
