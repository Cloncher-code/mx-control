import AppKit
import Carbon

@main enum LoginAtStartupTests {
    @MainActor static func main() {
        precondition(LaunchMode.opensSettings(for: nil, explicitBackground: false))
        precondition(!LaunchMode.opensSettings(for: nil, explicitBackground: true))
        let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                           targetDescriptor: nil, returnID: -1, transactionID: 0)
        precondition(LaunchMode.opensSettings(for: event, explicitBackground: false))
        event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
        precondition(!LaunchMode.opensSettings(for: event, explicitBackground: false))
        precondition(LaunchMode.opensSettings(eventID: kAEReopenApplication,
                                              detail: keyAELaunchedAsLogInItem, explicitBackground: false))
        let restore = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                             targetDescriptor: nil, returnID: -1, transactionID: 0)
        precondition(!LaunchMode.opensSettings(for: restore, explicitBackground: true))
        precondition(!LaunchMode.opensSettings(for: event, explicitBackground: true))
        print("Login launch policy: 7 checks passed")
    }
}
