import Foundation

enum HardwareSessionTests {
    static func run() {
        for initial in [false, true] {
            for mask in 0..<256 {
                var policy = HardwareSession(foreground: initial)
                var awake = true
                var foreground = initial
                for shift in stride(from: 0, to: 8, by: 2) {
                    let before = awake && foreground
                    let event = (mask >> shift) & 3
                    let action: HardwareSession.Transition?
                    switch event {
                    case 0: foreground = false; action = policy.setForeground(false)
                    case 1: foreground = true; action = policy.setForeground(true)
                    case 2: awake = false; action = policy.setAwake(false)
                    default: awake = true; action = policy.setAwake(true)
                    }
                    let after = awake && foreground
                    precondition(policy.running == after)
                    precondition(action == (before == after ? nil : (after ? .start : .stop)))
                }
            }
        }
        let epoch = HardwareEpoch()
        precondition(epoch.matches(0))
        for revision in 1...100 {
            epoch.set(revision)
            precondition(!epoch.matches(revision - 1) && epoch.matches(revision))
        }
        print("PASS session handoff: 512 sleep/switch traces, duplicate notifications, old HID requests rejected")

        let controls = [2, 3, 4] + Part.allCases.compactMap { $0.cid }
        var profile = Settings()
        for control in controls {
            for action in [Action.copy, .appWindows, .overview, .off] {
                profile.assign(action, to: control)
                precondition(profile.assignedAction(control) == action)
                profile.assign(.original, to: control)
                precondition(profile.assignedAction(control) == .original)
                precondition(profile.buttons[control] == nil)
            }
        }
        precondition(profile == Settings())
        print("PASS native action in one picker replaces every former per-button reset")
    }
}
