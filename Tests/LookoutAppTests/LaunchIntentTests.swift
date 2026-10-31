import AppKit
import Testing
@testable import Lookout

@MainActor struct LaunchIntentTests {
    private func event(id: AEEventID = AEEventID(kAEOpenApplication), source: AEKeyword? = nil,
                       eventClass: AEEventClass = AEEventClass(kCoreEventClass)) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: eventClass, eventID: id, targetDescriptor: nil,
                                          returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let source { event.setParam(NSAppleEventDescriptor(enumCode: source), forKeyword: AEKeyword(keyAEPropData)) }
        return event
    }

    @Test func onlyBackgroundOpenEventsSuppressFirstLaunchWindow() {
        for source in [AEKeyword(keyAELaunchedAsLogInItem), AEKeyword(keyAELaunchedAsServiceItem)] {
            let launch = event(source: source)
            #expect(LaunchIntent.isBackgroundLaunch(launch))
            #expect(LaunchIntent.presentation(arguments: [], firstLaunch: true, event: launch) == .background)
            #expect(LaunchIntent.presentation(arguments: [], firstLaunch: false, event: launch) == .background)
            #expect(LaunchIntent.presentation(arguments: ["--window"], firstLaunch: true, event: launch) == .window)
            #expect(LaunchIntent.presentation(arguments: ["--show"], firstLaunch: false, event: launch) == .popover)
        }
        for ordinary in [nil, event(), event(source: 0), event(id: AEEventID(kAEReopenApplication), source: AEKeyword(keyAELaunchedAsLogInItem)),
                         event(source: AEKeyword(keyAELaunchedAsLogInItem), eventClass: 0)] {
            #expect(!LaunchIntent.isBackgroundLaunch(ordinary))
            #expect(LaunchIntent.presentation(arguments: [], firstLaunch: true, event: ordinary) == .window)
        }
    }

    @Test func explicitRequestsAndFirstLaunchRetainExistingPresentation() {
        #expect(LaunchIntent.presentation(arguments: ["--show"], firstLaunch: true, event: nil) == .window)
        #expect(LaunchIntent.presentation(arguments: ["--show"], firstLaunch: false, event: nil) == .popover)
        #expect(LaunchIntent.presentation(arguments: ["--window", "--show"], firstLaunch: false, event: nil) == .window)
        #expect(LaunchIntent.presentation(arguments: ["--preview-window"], firstLaunch: false, event: nil) == .window)
        #expect(LaunchIntent.presentation(arguments: [], firstLaunch: false, event: nil) == .background)
    }
}
