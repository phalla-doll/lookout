import Testing
@testable import Lookout

struct VisibilityTests {
    @Test func coveredMinimizedHiddenAndAbsentSurfacesUseBackgroundCadence() {
        let absent = InterfaceVisibility.Surface()
        let visible = InterfaceVisibility.Surface(isShown: true, isUnoccluded: true)
        let covered = InterfaceVisibility.Surface(isShown: true)
        let minimized = InterfaceVisibility.Surface(isShown: true, isMiniaturized: true, isUnoccluded: true)
        for window in [absent, covered, minimized] {
            #expect(!InterfaceVisibility.isVisible(applicationHidden: false, window: window, popover: absent))
            #expect(InterfaceVisibility.isVisible(applicationHidden: false, window: window, popover: visible))
        }
        #expect(InterfaceVisibility.isVisible(applicationHidden: false, window: visible, popover: covered))
        #expect(!InterfaceVisibility.isVisible(applicationHidden: true, window: visible, popover: visible))
        #expect(!InterfaceVisibility.isVisible(applicationHidden: false, window: absent, popover: covered))
    }
}
