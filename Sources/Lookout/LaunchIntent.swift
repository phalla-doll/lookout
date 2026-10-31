import AppKit

enum LaunchIntent {
    enum Presentation { case background, window, popover }

    static func isBackgroundLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        guard event?.eventClass == AEEventClass(kCoreEventClass),
              event?.eventID == AEEventID(kAEOpenApplication),
              let source = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue else { return false }
        return source == keyAELaunchedAsLogInItem || source == keyAELaunchedAsServiceItem
    }

    static func presentation(arguments: [String], firstLaunch: Bool, event: NSAppleEventDescriptor?) -> Presentation {
        // Explicit requests still work if an open event carries background metadata.
        if arguments.contains("--window") || arguments.contains("--preview-window") { return .window }
        if firstLaunch && !isBackgroundLaunch(event) { return .window }
        if arguments.contains("--show") { return .popover }
        return .background
    }
}
