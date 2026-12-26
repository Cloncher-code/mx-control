import AppKit
import Carbon
import Combine
import ServiceManagement

enum AppVersion {
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}

enum LaunchMode {
    static func opensSettings(eventID: AEEventID?, detail: OSType?, explicitBackground: Bool) -> Bool {
        !explicitBackground && !(eventID == kAEOpenApplication && detail == keyAELaunchedAsLogInItem)
    }

    static func opensSettings(for event: NSAppleEventDescriptor?, explicitBackground: Bool) -> Bool {
        opensSettings(eventID: event?.eventID,
                      detail: event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue,
                      explicitBackground: explicitBackground)
    }
}

@MainActor
final class LoginAtStartup: ObservableObject {
    @Published private(set) var status = SMAppService.mainApp.status
    @Published private(set) var failed = false

    var isEnabled: Bool { status == .enabled }
    var needsSystemSettings: Bool { status == .requiresApproval || failed }

    func refresh() {
        let current = SMAppService.mainApp.status
        if current != status {
            status = current
            failed = false
        }
    }

    func setEnabled(_ enabled: Bool) {
        failed = false
        let service = SMAppService.mainApp

        do {
            if enabled {
                if service.status != .enabled && service.status != .requiresApproval {
                    try service.register()
                }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            refresh()
            failed = true
            return
        }
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    static func statusLabel() -> String {
        switch SMAppService.mainApp.status {
        case .enabled: return "enabled"
        case .notRegistered: return "not-registered"
        case .requiresApproval: return "requires-approval"
        case .notFound: return "not-found"
        @unknown default: return "unknown"
        }
    }
}
