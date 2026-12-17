import Foundation
import CoreFoundation

// Main-thread policy. Registry watching, permission heartbeats, and UI
// visibility are independent; a permission check never implies a full scan.
struct Maintenance {
    struct Work: OptionSet {
        let rawValue: UInt8
        static let scan = Work(rawValue: 1)
        static let health = Work(rawValue: 2)
    }
    private var fallback: TimeInterval?
    private var health: TimeInterval?
    private var arrival: TimeInterval?
    private var settle: TimeInterval?
    private var observed = false
    private(set) var hasSettings = false
    private(set) var hasMenu = false
    private(set) var sleeping = false
    var showsBattery: Bool { !sleeping && (hasSettings || hasMenu) }
    var nextCheck: TimeInterval? { [fallback, health, arrival, settle].compactMap { $0 }.min() }
    private var registryInterval: TimeInterval { observed ? 120 : 12 }
    private var healthInterval: TimeInterval { hasSettings ? 3 : 20 }

    mutating func begin(at now: TimeInterval, watching: Bool) {
        sleeping = false
        observed = watching
        fallback = now + registryInterval
        health = now + healthInterval
        arrival = nil
        settle = nil
    }

    mutating func suspend() {
        sleeping = true
        fallback = nil
        health = nil
        arrival = nil
        settle = nil
    }

    mutating func settings(_ visible: Bool, at now: TimeInterval) {
        guard visible != hasSettings else { return }
        hasSettings = visible
        if !sleeping { health = now + healthInterval }
    }

    mutating func menu(_ visible: Bool) { hasMenu = visible }

    mutating func topologyChanged(at now: TimeInterval) {
        guard !sleeping else { return }
        let next = now + 0.15
        // Cap burst latency at the first event; new messages don't keep
        // pushing the deadline ahead.
        arrival = min(arrival ?? next, next)
    }

    mutating func newDevice(at now: TimeInterval) {
        guard !sleeping else { return }
        settle = now + 1
    }

    mutating func check(at now: TimeInterval) -> Work {
        guard !sleeping else { return [] }
        var result: Work = []
        if (arrival ?? .infinity) <= now || (settle ?? .infinity) <= now || (fallback ?? .infinity) <= now {
            result.insert(.scan)
            if (arrival ?? .infinity) <= now { arrival = nil }
            if (settle ?? .infinity) <= now { settle = nil }
            fallback = now + registryInterval
        }
        if (health ?? .infinity) <= now || result.contains(.scan) {
            result.insert(.health)
            health = now + healthInterval
        }
        return result
    }
}

struct RetrySchedule {
    private(set) var due: TimeInterval?
    private var failures = 0

    mutating func failed(at now: TimeInterval, maxRetries: Int? = nil) {
        let intervals: [TimeInterval] = [5, 15, 45, 120]
        if let maxRetries, failures >= maxRetries { due = nil; return }
        due = now + intervals[min(failures, intervals.count - 1)]
        if failures < Int.max { failures += 1 }
    }
    mutating func started() { due = nil }
    mutating func reset() { self = RetrySchedule() }
}

struct Presentation {
    enum Request: Equatable { case create, focus }
    private(set) var settingsOpen = false
    mutating func openSettings() -> Request {
        if settingsOpen { return .focus }
        settingsOpen = true
        return .create
    }
    mutating func closedSettings() { settingsOpen = false }
    static let staysRunningWithoutWindows = true

    static let menuKey = "presentation.statusItemVisible"
    static func menuVisible(_ store: UserDefaults = .standard) -> Bool {
        guard let value = store.object(forKey: menuKey) as? Bool else { return true }
        return value
    }
    static func setMenuVisible(_ value: Bool, in store: UserDefaults = .standard) {
        store.set(value, forKey: menuKey)
    }
}

// One waiter, one signal. If cancellation beats waiter installation, the
// caller must not enter the wait. Once installed, the callback is extracted
// and fired exactly once; no user callback is ever invoked under the lock.
final class StopSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var waiting = false
    private var wakeup: (() -> Void)?

    var isCancelled: Bool { lock.withLock { cancelled } }
    var isWaiting: Bool { lock.withLock { waiting } }

    func arm(_ wakeup: @escaping () -> Void) -> Bool {
        lock.withLock {
            guard !cancelled else { return false }
            waiting = true
            self.wakeup = wakeup
            return true
        }
    }

    func clear() { lock.withLock { waiting = false; wakeup = nil } }

    // The test rendezvous leaves the stop queued exactly between entry's
    // last cancellation check and CFRunLoopRun, without depending on sleeps.
    func waitOnCurrentRunLoop(aboutToEnter: (() -> Void)? = nil) {
        let loop = CFRunLoopGetCurrent()
        #if canImport(Darwin)
        let defaultMode = CFRunLoopMode.defaultMode.rawValue as CFString
        #else
        let defaultMode = kCFRunLoopDefaultMode
        #endif
        guard arm({
            CFRunLoopPerformBlock(loop, defaultMode) { [self] in
                if isWaiting { CFRunLoopStop(CFRunLoopGetCurrent()) }
            }
            CFRunLoopWakeUp(loop)
        }) else { return }
        if !isCancelled {
            aboutToEnter?()
            CFRunLoopRun()
        }
        clear()
    }

    func cancel() {
        let callback: (() -> Void)? = lock.withLock {
            if cancelled { return nil }
            cancelled = true
            let current = wakeup
            wakeup = nil
            return current
        }
        callback?()
    }
}
