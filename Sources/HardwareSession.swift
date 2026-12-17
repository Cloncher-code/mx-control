import Foundation

struct HardwareSession {
    enum Transition: Equatable { case start, stop }
    private var foreground: Bool
    private var awake = true

    init(foreground: Bool) { self.foreground = foreground }
    var running: Bool { foreground && awake }

    mutating func setForeground(_ value: Bool) -> Transition? {
        let before = running
        foreground = value
        return transition(from: before)
    }

    mutating func setAwake(_ value: Bool) -> Transition? {
        let before = running
        awake = value
        return transition(from: before)
    }

    private func transition(from previous: Bool) -> Transition? {
        guard previous != running else { return nil }
        return running ? .start : .stop
    }
}

// Updated on the main thread; queried by serialized HID workers immediately
// before each request. Responses from an old device/session are also ignored.
final class HardwareEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var revision = 0

    func set(_ value: Int) { lock.withLock { revision = value } }
    func matches(_ value: Int) -> Bool { lock.withLock { revision == value } }
}
