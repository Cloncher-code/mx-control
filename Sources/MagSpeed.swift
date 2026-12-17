import Foundation

enum MagSpeedMode: String, Codable, CaseIterable, Identifiable {
    case automatic = "Авто (SmartShift)"
    case ratchet = "По щелчкам"
    case freeSpin = "Свободное вращение"
    var id: Self { self }
    // Keep the original raw values for offline plans saved by prior builds.
    var title: String {
        switch self {
        case .automatic: return "SmartShift"
        case .ratchet: return "Построчная"
        case .freeSpin: return "Свободная"
        }
    }

}

enum MagSpeedError: LocalizedError {
    case unreadable, invalid, changed, unconfirmed
    var errorDescription: String? {
        switch self {
        case .unreadable: return "Мышь вернула неизвестное состояние MagSpeed."
        case .invalid: return "Эта настройка MagSpeed недоступна."
        case .changed: return "Режим колеса уже изменился. Обновите показания и повторите."
        case .unconfirmed: return "Мышь не подтвердила настройку MagSpeed. Обновите показания."
        }
    }
}

struct MagSpeedState: Equatable {
    let mode: MagSpeedMode
    let threshold: UInt8
    let defaultThreshold: UInt8?
    let supportsForce: Bool
    let force: UInt8?
    let defaultForce: UInt8?

    var autoThreshold: UInt8? {
        (1...254).contains(threshold) ? threshold : defaultThreshold
    }
    var thresholdEditable: Bool { autoThreshold != nil }
    var initialForce: UInt8? { force ?? defaultForce }

    init(capabilities c: [UInt8], status s: [UInt8]) throws {
        guard c.count >= 4, s.count >= 3 else { throw MagSpeedError.unreadable }
        switch s[0] {
        case 1: mode = .freeSpin
        case 2 where s[1] == 255: mode = .ratchet
        case 2 where s[1] != 0: mode = .automatic
        default: throw MagSpeedError.unreadable
        }
        threshold = s[1]
        defaultThreshold = (1...254).contains(c[1]) ? c[1] : nil
        supportsForce = c[0] & 1 != 0
        force = supportsForce && (1...100).contains(s[2]) ? s[2] : nil
        defaultForce = supportsForce && (1...100).contains(c[2]) ? c[2] : nil
    }
}

struct MagSpeedDraft: Equatable {
    var mode: MagSpeedMode
    var threshold: UInt8
    var force: UInt8?

    init(_ state: MagSpeedState) {
        mode = state.mode
        threshold = state.autoThreshold ?? 1
        force = state.force
    }

    func payload(from state: MagSpeedState) throws -> [UInt8] {
        let baseline = Self(state)
        let wireMode: UInt8 = mode == state.mode ? 0 : (mode == .freeSpin ? 1 : 2)
        var wireThreshold: UInt8 = 0
        switch mode {
        case .automatic:
            if wireMode != 0 || threshold != baseline.threshold {
                guard state.thresholdEditable, (1...254).contains(threshold) else { throw MagSpeedError.invalid }
                wireThreshold = threshold
            }
        case .ratchet:
            if wireMode != 0 { wireThreshold = 255 }
        case .freeSpin: break
        }
        var wireForce: UInt8 = 0
        if mode != .freeSpin, let force, force != state.force {
            guard state.supportsForce, (1...100).contains(force) else { throw MagSpeedError.invalid }
            wireForce = force
        }
        return [wireMode, wireThreshold, wireForce]
    }
}

enum MagSpeedWire {
    static let feature: UInt16 = 0x2111
    typealias Command = (UInt8, [UInt8]) throws -> [UInt8]

    static func read(_ command: Command) throws -> MagSpeedState {
        try MagSpeedState(capabilities: command(0, []), status: command(1, []))
    }

    static func apply(_ draft: MagSpeedDraft, expected: MagSpeedState, _ command: Command) throws -> MagSpeedState {
        let caps = try command(0, [])
        let current = try MagSpeedState(capabilities: caps, status: command(1, []))
        guard current == expected else { throw MagSpeedError.changed }
        return try write(draft, current: current, caps: caps, command)
    }

    static func applyPending(_ plan: PendingMagSpeed, _ command: Command) throws -> MagSpeedState {
        let caps = try command(0, [])
        let current = try MagSpeedState(capabilities: caps, status: command(1, []))
        return try write(plan.draft(for: current), current: current, caps: caps, command)
    }

    private static func write(_ draft: MagSpeedDraft, current: MagSpeedState, caps: [UInt8],
                              _ command: Command) throws -> MagSpeedState {
        let payload = try draft.payload(from: current)
        if payload == [0, 0, 0] { return current }
        _ = try command(2, payload)
        let status = try command(1, [])
        let actual = try MagSpeedState(capabilities: caps, status: status)
        // Verify exactly the fields requested. A zero in the command leaves
        // a field alone. Never infer success from the set command's echo.
        guard zip(payload, status).allSatisfy({ $0.0 == 0 || $0.0 == $0.1 }) else {
            throw MagSpeedError.unconfirmed
        }
        return actual
    }
}

enum ScrollSpeed {
    static let standard = 0.0...150.0
    static let extended = 150.0...500.0
    static func normalized(_ factor: Double) -> Double {
        factor.isFinite ? min(5, max(0, factor)) : 1
    }
    static func percentage(_ factor: Double) -> Double { normalized(factor) * 100 }
    static func bounded(_ value: Double, in range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(range.upperBound, max(range.lowerBound, value))
    }
    static func factor(_ percent: Double, in range: ClosedRange<Double>) -> Double {
        bounded((percent / 5).rounded() * 5, in: range) / 100
    }
    static func allowsScaling(factor: Double, continuous: Bool, momentum: Bool) -> Bool {
        !momentum && (!continuous || factor == 0)
    }
}
