import Foundation

// A plan change invalidates both held gestures and already-dispatched callbacks,
// even if the same set of CIDs will still be diverted.
struct SpecialPlan: Equatable {
    static let gesture = 0xc3
    // Route assigned side buttons by their model-specific HID++ controls
    // when the firmware confirms temporary diversion. The CG path remains
    // available on devices or host setups that cannot claim these CIDs.
    static let standardCIDs = [3: 0x0053, 4: 0x0056]
    static let standardButtons = Dictionary(uniqueKeysWithValues: standardCIDs.map { ($0.value, $0.key) })

    var actions = [Int: Action]()
    var wantsXY = false

    init() {}
    init(_ settings: Settings, posting: Bool, desktops: Bool) {
        for key in settings.specialKeys {
            if let action = settings.buttons[key], posting || !action.needsKeyboard,
               action != .customShortcut || settings.customShortcut(for: key) != nil {
                actions[key] = action
            }
        }
        for (button, cid) in Self.standardCIDs {
            let action = settings.action(button)
            if action != .original, posting || !action.needsKeyboard,
               action != .customShortcut || settings.customShortcut(for: button) != nil {
                actions[cid] = action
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
    private var runX = 0, runY = 0
    private var reversalX = 0, reversalY = 0
    private var microX = 0, microY = 0
    private var displacementX = 0, displacementY = 0
    private var first = true
    private var moved = false
    private var lastMotion: TimeInterval?
    private var firedAt: TimeInterval?
    static let settling: TimeInterval = 0.105
    // Give macOS time for a Spaces transition, without queuing a swipe
    // that may no longer correspond to what the user is doing.
    private static let cooldown: TimeInterval = 0.34

    init(start: TimeInterval, dpi: Int) {
        self.start = start
        threshold = min(800, max(20, dpi / 10))
    }

    var deadline: TimeInterval? { lastMotion.map { $0 + Self.settling } }

    private mutating func clearStroke() {
        runX = 0; runY = 0
        reversalX = 0; reversalY = 0
        microX = 0; microY = 0
        lastMotion = nil
    }

    mutating func move(_ dx: Int, _ dy: Int, now: TimeInterval) {
        let magnitude = max(abs(dx), abs(dy))
        guard magnitude != 0 else { return }
        if first {
            first = false
            // Some firmware flushes old motion alongside button-down.
            if now - start < 0.012, magnitude >= threshold { return }
        }
        let bound = 4 * threshold
        func clamp(_ value: Int) -> Int { min(bound, max(-bound, value)) }
        if magnitude > bound {
            clearStroke()
            moved = true
            return
        }
        displacementX = clamp(displacementX + dx)
        displacementY = clamp(displacementY + dy)
        if max(abs(displacementX), abs(displacementY)) >= max(7, threshold / 3) { moved = true }

        // A single tiny sample is usually noise; aligned small samples can
        // still describe deliberate slow movement.
        if magnitude < 3 {
            microX += dx; microY += dy
            guard max(abs(microX), abs(microY)) >= 5 else { return }
        } else {
            microX += dx; microY += dy
        }
        let dx = microX, dy = microY
        microX = 0; microY = 0
        lastMotion = now
        if dx == 0 {
            if reversalX == 0 { runY = clamp(runY + dy) }
            else { reversalY = clamp(reversalY + dy) }
            return
        }
        if (runX > 0 && dx < 0) || (runX < 0 && dx > 0) {
            reversalX = clamp(reversalX + dx)
            reversalY = clamp(reversalY + dy)
            // Backlash and jitter do not switch direction. A deliberate
            // reversal starts a fresh segment at the turning point.
            if abs(reversalX) >= max(7, threshold / 5) {
                runX = reversalX; runY = reversalY
                reversalX = 0; reversalY = 0
            }
        } else {
            runX = clamp(runX + reversalX + dx)
            runY = clamp(runY + reversalY + dy)
            reversalX = 0; reversalY = 0
        }
    }

    mutating func settle(now: TimeInterval, released: Bool = false) -> Action? {
        guard let deadline, released || now >= deadline else { return nil }
        defer { clearStroke() }
        let x = runX + reversalX, y = runY + reversalY
        guard abs(x) >= threshold, abs(x) * 5 >= abs(y) * 4,
              firedAt.map({ now - $0 >= Self.cooldown }) ?? true else { return nil }
        moved = true
        firedAt = now
        return x < 0 ? .left : .right
    }
    var tap: Action? { moved ? nil : .overview }
}

enum SpecialOutput: Equatable {
    case pressed(Int)
    case perform(Action)
    case swipe(Action)
    case custom(Int)
}

// Consumes packets synchronously on the one device's HID thread. Raw deltas
// are never dispatched to the main queue. A held button can emit multiple distinct strokes.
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

    var deadline: TimeInterval? { gesture?.deadline }

    mutating func flush(now: TimeInterval) -> [SpecialOutput] {
        guard let direction = gesture?.settle(now: now) else { return [] }
        return [.swipe(direction)]
    }

    mutating func receive(_ packet: [UInt8], now: TimeInterval, dpi: Int) -> [SpecialOutput] {
        guard HIDRequest.isNotification(packet), packet[2] == index else { return [] }
        if let begin = gesture?.start, now < begin { gesture = nil }
        if packet[3] == 0x10 {
            guard gesture != nil, previous.contains(SpecialPlan.gesture) else { return [] }
            func signed(_ i: Int) -> Int {
                Int(Int16(bitPattern: UInt16(packet[i]) << 8 | UInt16(packet[i+1])))
            }
            let completed = flush(now: now)
            gesture?.move(signed(4), signed(6), now: now)
            return completed
        }
        guard packet[3] == 0 else { return [] }
        var current = Set<Int>()
        for i in stride(from: 4, to: 12, by: 2) {
            let key = Int(packet[i]) << 8 | Int(packet[i+1])
            if actions[key] != nil { current.insert(key) }
        }
        var result = [SpecialOutput]()
        if previous.contains(SpecialPlan.gesture), !current.contains(SpecialPlan.gesture) {
            if let direction = gesture?.settle(now: now, released: true) {
                result.append(.swipe(direction))
            } else if let tap = gesture?.tap {
                result.append(.perform(tap))
            }
            gesture = nil
        }
        for key in current.subtracting(previous).sorted() {
            result.append(.pressed(key))
            if key == SpecialPlan.gesture && usesXY {
                gesture = Gesture(start: now, dpi: dpi)
            } else if actions[key] == .customShortcut {
                result.append(.custom(key))
            } else if let action = actions[key], action != .off {
                result.append(.perform(action))
            }
        }
        previous = current
        return result
    }
}
