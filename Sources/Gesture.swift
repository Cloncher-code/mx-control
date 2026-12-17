import Foundation

// A plan change invalidates both held gestures and already-dispatched callbacks,
// even if the same set of CIDs will still be diverted.
struct SpecialPlan: Equatable {
    static let gesture = 0xc3
    var actions = [Int: Action]()
    var wantsXY = false

    init() {}
    init(_ settings: Settings, posting: Bool, desktops: Bool) {
        for key in settings.specialKeys {
            if let action = settings.buttons[key], posting || !action.needsKeyboard {
                actions[key] = action
            }
        }
        wantsXY = actions[Self.gesture] == .overview && posting && desktops
    }
}

enum GestureMode {
    case inactive, connecting, clickOnly, active, unavailable
}

// HID++ 1B04. Never take over an already-diverted control, change its remap,
// request persistent/forced raw reporting or touch global pointer settings.
struct ButtonCapture {
    typealias Request = (UInt8, [UInt8]) throws -> [UInt8]
    let key: Int
    private(set) var claimed = false
    private(set) var requestedXY = false
    private(set) var usesXY = false

    private var cid: [UInt8] { [UInt8(key >> 8), UInt8(truncatingIfNeeded: key)] }

    static func canReportXY(_ request: Request) -> Bool {
        guard let count = try? request(0, []).first, count <= 64 else { return false }
        for item in 0..<count {
            guard !Thread.current.isCancelled,
                  let info = try? request(1, [item]), info.count >= 9 else { return false }
            if Int(info[0]) << 8 | Int(info[1]) == SpecialPlan.gesture {
                return info[4] & 0x20 != 0 && info[8] & 1 != 0
            }
        }
        return false
    }

    private func flags(_ request: Request) throws -> UInt8 {
        let response = try request(2, cid)
        guard response.count >= 3, response.starts(with: cid) else { throw LinkError.unsupported }
        return response[2] & 0x55
    }

    private func set(_ bits: UInt8, _ request: Request) throws {
        _ = try request(3, cid + [bits, 0, 0, 0])
    }

    mutating func acquire(wantsXY: Bool, _ request: Request) throws {
        let rawAllowed = key == SpecialPlan.gesture && wantsXY && Self.canReportXY(request)
        // Check ownership after any enumeration and immediately before writing.
        guard !Thread.current.isCancelled, try flags(request) == 0 else { throw LinkError.unsupported }
        // Record ownership before writing: an acknowledgement can time out
        // after the device has applied the command.
        claimed = true
        if rawAllowed {
            requestedXY = true
            // Valid + value for temporary diversion and raw XY while held.
            if (try? set(0x33, request)) != nil, (try? flags(request)) == 0x11 {
                usesXY = true
                return
            }
            // Some firmware accepts the button but rejects/ignores raw XY.
            // If it did set raw XY, explicitly release that flag before fallback.
            let state = try flags(request)
            guard state & 0x44 == 0 else { throw LinkError.unsupported }
            if state == 1 { requestedXY = false; return }
            if state & 0x10 != 0 {
                try set(0x23, request)
                guard try flags(request) == 1 else { throw LinkError.unsupported }
                requestedXY = false
                return
            }
            requestedXY = false
        }
        try set(0x03, request)
        guard try flags(request) == 1 else { throw LinkError.unsupported }
    }

    func release(_ request: Request) throws {
        if claimed { try set(requestedXY ? 0x22 : 0x02, request) }
    }
}

private struct Gesture {
    let start: TimeInterval
    let threshold: Int
    private var x = 0, y = 0
    private var sampleCount = 0
    private var moved = false

    init(start: TimeInterval, dpi: Int) {
        self.start = start
        // Approximately 2.5 mm of travel; an independent smaller click deadzone.
        threshold = min(800, max(20, dpi / 10))
    }

    mutating func move(_ dx: Int, _ dy: Int, now: TimeInterval) -> Action? {
        guard dx != 0 || dy != 0 else { return nil }
        sampleCount += 1
        // Some firmware flushes old motion in the first report alongside
        // button-down. That contact packet must neither fire a shortcut nor
        // cancel a stationary tap. A later outlier is not a tap.
        let magnitude = max(abs(dx), abs(dy))
        if sampleCount == 1, now - start < 0.012, magnitude >= threshold { return nil }
        if sampleCount == 1, magnitude > threshold * 4 {
            moved = true // don't misinterpret a rejected swipe as a click
            return nil
        }
        x += dx
        y += dy
        if max(abs(x), abs(y)) >= max(7, threshold / 3) { moved = true }
        guard abs(x) >= threshold, abs(x) * 3 >= abs(y) * 4 else { return nil }
        return x < 0 ? .left : .right
    }
    var tap: Action? { moved ? nil : .overview }
}

enum SpecialOutput: Equatable {
    case pressed(Int)
    case perform(Action)
}

// Consumes packets synchronously on the one device's HID thread. Raw deltas
// are never dispatched to the main queue. A stroke can emit at most one action.
struct SpecialRouter {
    let index: UInt8
    let actions: [Int: Action]
    let usesXY: Bool
    private var previous = Set<Int>()
    private var gesture: Gesture?

    init(index: UInt8, actions: [Int: Action], usesXY: Bool) {
        self.index = index
        self.actions = actions
        self.usesXY = usesXY && actions[SpecialPlan.gesture] == .overview
    }

    mutating func receive(_ packet: [UInt8], now: TimeInterval, dpi: Int) -> [SpecialOutput] {
        guard HIDRequest.isNotification(packet), packet[2] == index else { return [] }
        if let begin = gesture?.start, now < begin || now - begin > 5 { gesture = nil }
        if packet[3] == 0x10 {
            guard gesture != nil, previous.contains(SpecialPlan.gesture) else { return [] }
            func signed(_ i: Int) -> Int {
                Int(Int16(bitPattern: UInt16(packet[i]) << 8 | UInt16(packet[i+1])))
            }
            if let direction = gesture?.move(signed(4), signed(6), now: now) {
                gesture = nil // lock direction until release, even at the edge of Spaces
                return [.perform(direction)]
            }
            return []
        }
        guard packet[3] == 0 else { return [] }
        var current = Set<Int>()
        for i in stride(from: 4, to: 12, by: 2) {
            let key = Int(packet[i]) << 8 | Int(packet[i+1])
            if actions[key] != nil { current.insert(key) }
        }
        var result = [SpecialOutput]()
        if previous.contains(SpecialPlan.gesture), !current.contains(SpecialPlan.gesture) {
            if let tap = gesture?.tap { result.append(.perform(tap)) }
            gesture = nil
        }
        for key in current.subtracting(previous).sorted() {
            result.append(.pressed(key))
            if key == SpecialPlan.gesture && usesXY {
                gesture = Gesture(start: now, dpi: dpi)
            } else if let action = actions[key], action != .off {
                result.append(.perform(action))
            }
        }
        previous = current
        return result
    }
}
