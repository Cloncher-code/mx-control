import Foundation

// Only IDs explicitly supported by this device are selectable once its mask arrives.
struct WaveMenu {
    let primary: [UInt8]
    let other: [UInt8]

    init(supported: [UInt8]?) {
        let choices = Set(supported ?? Array(Feedback.waves.keys)).filter { $0 < 32 }
        let defaults: [[UInt8]] = [[0, 2], [1, 3]]
        let first = defaults.compactMap { pair in pair.first { choices.contains($0) } }
        primary = first
        other = choices.subtracting(first).sorted()
    }

    static func name(_ id: Int) -> String {
        if id == -1 { return "Выкл." }
        if let wave = UInt8(exactly: id), let name = Feedback.waves[wave] { return name }
        return "Сигнал \(id)"
    }

    func playable(_ id: Int) -> UInt8? {
        guard let value = UInt8(exactly: id), primary.contains(value) || other.contains(value) else { return nil }
        return value
    }
}

// Per-event presets select supported firmware waveforms, not the mouse-wide gain.
enum ClickLevel: Int, Codable, CaseIterable {
    case off, light, medium, firm, other
    var title: String {
        switch self {
        case .off: return "Выкл."
        case .light: return "Слабая"
        case .medium: return "Средняя"
        case .firm: return "Сильная"
        case .other: return "Другой"
        }
    }
    private var profiles: [UInt8] {
        switch self {
        case .off, .other: return []
        case .light: return [4, 27, 1]
        case .medium: return [3]
        case .firm: return [2, 0]
        }
    }
    var preferred: UInt8? { profiles.first }
    func wave(supported: [UInt8]?) -> UInt8? {
        profiles.first { supported?.contains($0) ?? true }
    }
    static func matching(_ wave: Int) -> ClickLevel? {
        if wave == -1 { return .off }
        guard let id = UInt8(exactly: wave) else { return nil }
        return allCases.first { $0.profiles.contains(id) }
    }
}

enum Part: String, CaseIterable {
    case main = "Основное колесо", thumb = "Боковое колесо", forward = "Вперёд", back = "Назад"
    case gesture = "Кнопка жестов", panel = "Панель большого пальца", mode = "Режим колеса"
    case left = "Левая кнопка", right = "Правая кнопка"
    case pad = "Вибрация", sensor = "Курсор"

    var cid: Int? {
        switch self {
        case .gesture: return 0xc3
        case .mode: return 0xc4
        case .panel: return 0x1a0
        default: return nil
        }
    }

    func mapTitle(_ settings: Settings) -> String {
        let key: Int?
        switch self {
        case .left: return "Левый клик"
        case .right: return "Правый клик"
        case .main: key = 2
        case .back: key = 3
        case .forward: key = 4
        case .thumb: return "Боковая прокрутка"
        default: key = cid
        }
        if let key, let action = settings.buttons[key], action != .original {
            if let shortcut = settings.customShortcut(for: key) { return shortcut.caption }
            return action == .off ? "Отключено" : action.rawValue
        }
        switch self {
        case .main: return "Средний клик"
        case .mode: return "Смена режима"
        default: return rawValue
        }
    }
}

enum MouseInput {
    static func matches(_ sender: UInt64?, device: Set<UInt64>) -> Bool {
        guard let sender, sender != 0 else { return false }
        return device.contains(sender)
    }

    static func axis(page: UInt32, usage: UInt32, delta: Int) -> Feedback? {
        guard delta != 0 else { return nil }
        switch (page, usage) {
        case (0x01, 0x38): return .vertical
        case (0x0c, 0x238): return .horizontal
        default: return nil
        }
    }

    static func scroll(vertical: Bool, horizontal: Bool, momentum: Bool, settings: Settings) -> Feedback? {
        guard !momentum, settings.feedbackEnabled != false else { return nil }
        if vertical && settings.waveFor(.vertical) != nil { return .vertical }
        if horizontal && settings.waveFor(.horizontal) != nil { return .horizontal }
        return nil
    }
}

// Main-thread gate for automatic haptics. No timer, pending queue, or "last event"
// timestamp: a rejected sample MUST NOT postpone the next pulse. Explicit user
// commands share the serial transport, but never contend for this slot.
struct PulseGate {
    private(set) var inFlight = false
    private var nextPulse: TimeInterval = 0
    private var retryAt: TimeInterval = 0
    private var failures = 0
    static let interval: TimeInterval = 0.16

    mutating func begin(at now: TimeInterval, event: Feedback, blocked: Bool) -> Bool {
        guard !blocked, !inFlight, now >= retryAt else { return false }
        let tactile = event == .left || event == .right || event == .hold || event == .missionSwipe
        guard tactile || now >= nextPulse else { return false }
        inFlight = true
        nextPulse = now + Self.interval
        return true
    }

    mutating func finish(at now: TimeInterval, succeeded: Bool) {
        inFlight = false
        failures = succeeded ? 0 : min(4, failures + 1)
        retryAt = succeeded ? 0 : now + Double(1 << (failures - 1)) * 0.25
    }
}

// The event tap filters origin before calling this. The same reducer is
// exercised with a fake dispatcher on Linux; unused buttons pass through.
struct HoldMotion {
    var x: Double
    var y: Double
    func isDrag(x nextX: Double, y nextY: Double) -> Bool {
        let dx = x - nextX, dy = y - nextY
        return dx * dx + dy * dy >= 36
    }
}

struct ClickCapture {
    enum Phase { case down, up, drag }
    private var suppressed = Set<Int>()
    var hasSuppression: Bool { !suppressed.isEmpty }

    mutating func handle(_ button: Int, phase: Phase, passive: Bool, action: Action,
                         perform: (Action) -> Bool) -> Bool {
        guard !passive else { return false }
        switch phase {
        case .up: return suppressed.remove(button) != nil
        case .drag: return suppressed.contains(button)
        case .down:
            suppressed.remove(button) // repair a previous untagged release
            guard (2...6).contains(button), action != .original, perform(action) else { return false }
            suppressed.insert(button)
            return true
        }
    }
}
