import Foundation

struct BatteryReading: Equatable {
    enum Level: String { case critical = "Критический", low = "Низкий", good = "Хороший", full = "Высокий" }
    enum Charge: Equatable { case discharging, charging, full, unknown }
    enum Source: Equatable { case unified, legacy, system }
    let percent: Int?
    let level: Level?
    let charge: Charge
    let source: Source

    var title: String {
        if let percent { return "\(percent) %" }
        if charge == .full { return "Заряжено" }
        if charge == .charging { return "Заряжается" }
        return level?.rawValue ?? "Нет данных"
    }
    var detail: String {
        var items = ["Заряд мыши: \(title)"]
        if percent != nil, charge == .charging { items.append("Заряжается") }
        if source == .system { items.append("Показание macOS") }
        return items.joined(separator: " · ")
    }
    var icon: String {
        if charge == .charging { return "battery.100percent.bolt" }
        if let percent {
            switch percent {
            case 81...100: return "battery.100percent"
            case 56...80: return "battery.75percent"
            case 31...55: return "battery.50percent"
            case 1...30: return "battery.25percent"
            default: return "battery.0percent"
            }
        }
        if charge == .full || level == .full { return "battery.100percent" }
        switch level {
        case .good: return "battery.50percent"
        case .low: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

enum BatteryReader {
    typealias Read = (UInt16, UInt8) throws -> [UInt8]

    /// Candidate from a standard system battery percentage; reject sentinels,
    /// fractions, negative values and invalid floating-point numbers.
    static func percent(_ value: Double) -> Int? {
        guard (0...100).contains(value) else { return nil }
        return Int(exactly: value)
    }

    private static func charge(_ byte: UInt8, legacy: Bool) -> BatteryReading.Charge {
        switch byte {
        case 0: return .discharging
        case 1, 2: return .charging
        case 3: return .full
        case 4 where legacy: return .charging
        // The Unified Battery references disagree on code 4. Don't claim a
        // charge/error state for it (or for unknown/vendor-specific codes).
        default: return .unknown
        }
    }

    static func unified(_ caps: [UInt8], _ status: [UInt8]) -> BatteryReading? {
        guard caps.count >= 2, status.count >= 4 else { return nil }
        let chargeState = charge(status[2], legacy: false)
        let validPercent = caps[1] & 2 != 0 && status[0] <= 100
        let mask = caps[0] & status[1] & 0x0f
        let conflictingZero = status[0] == 0 && (mask & 0x0e != 0 || chargeState == .full)
        let capacity = validPercent && !conflictingZero ? Int(status[0]) : nil
        let level: BatteryReading.Level?
        switch mask {
        case 1: level = .critical
        case 2: level = .low
        case 4: level = .good
        case 8: level = .full
        default: level = nil
        }
        return reading(capacity, level, chargeState, source: .unified)
    }

    static func legacy(_ caps: [UInt8], _ status: [UInt8]) -> BatteryReading? {
        guard caps.count >= 2, (2...100).contains(caps[0]), status.count >= 3 else { return nil }
        let chargeState = charge(status[2], legacy: true)
        // Logitech 0x1000: zero is unknown, the reported level is only useful
        // while discharging, and coarse levels can be encoded like percentages.
        let canUseLevel = chargeState == .discharging && (1...100).contains(status[0]) && status[1] <= status[0]
        if !canUseLevel { return reading(nil, nil, chargeState, source: .legacy) }
        let raw = Int(status[0])
        if caps[0] >= 10 && caps[1] & 2 != 0 { return reading(raw, nil, chargeState, source: .legacy) }
        let level: BatteryReading.Level
        switch raw {
        case ...10: level = .critical
        case ...30: level = .low
        case ...80: level = .good
        default: level = .full
        }
        return reading(nil, level, chargeState, source: .legacy)
    }

    private static func reading(_ capacity: Int?, _ level: BatteryReading.Level?, _ state: BatteryReading.Charge,
                                source: BatteryReading.Source) -> BatteryReading? {
        guard capacity != nil || level != nil || state == .full || state == .charging else { return nil }
        return BatteryReading(percent: state == .full && capacity != 100 ? nil : capacity,
                              level: level, charge: state, source: source)
    }

    static func read(_ hid: Read?, systemPercent: () -> Double?) -> BatteryReading? {
        var primary: BatteryReading?
        if let hid, let caps = try? hid(0x1004, 0), caps.count >= 2,
           let status = try? hid(0x1004, 1) {
            primary = unified(caps, status)
            if let primary, primary.percent != nil || primary.charge == .full { return primary }
        }
        var older: BatteryReading?
        if let hid, let caps = try? hid(0x1000, 1), caps.count >= 2,
           let status = try? hid(0x1000, 0) {
            older = legacy(caps, status)
            if let older, older.percent != nil || (primary == nil && older.charge == .full) {
                return BatteryReading(percent: older.percent, level: older.level,
                                      charge: primary?.charge ?? older.charge, source: .legacy)
            }
        }
        if let summary = primary ?? older { return summary }
        if let value = systemPercent(), let valid = percent(value) {
            return BatteryReading(percent: valid, level: nil, charge: .unknown, source: .system)
        }
        return nil
    }
}

enum BatteryState: Equatable {
    case disconnected, checking, unavailable
    case ready(BatteryReading)

    var title: String {
        switch self {
        case .disconnected: return "Мышь не подключена"
        case .checking: return "Читаем заряд…"
        case .unavailable: return "Заряд недоступен"
        case .ready(let value): return value.title
        }
    }
    var detail: String {
        switch self {
        case .ready(let value): return value.detail
        case .checking: return "Читаем заряд мыши"
        default: return title
        }
    }
    var symbol: String {
        switch self {
        case .ready(let value): return value.icon
        case .checking: return "ellipsis.circle"
        default: return "questionmark.circle"
        }
    }
}

struct BatteryPoll {
    struct Request: Equatable {
        let version: UInt64
        let sequence: UInt64
        let registry: UInt64
        let canReadHID: Bool
    }

    private var registry: UInt64?
    private var canReadHID = false
    private var version: UInt64 = 0
    private var sequence: UInt64 = 0
    private var pending: Request?
    private var due: TimeInterval = 0
    private(set) var state: BatteryState = .disconnected
    var nextRead: TimeInterval? { registry != nil && pending == nil ? due : nil }
    var isReadingCurrent: Bool { pending?.version == version }

    mutating func update(registry: UInt64?, canReadHID: Bool, reset: Bool = false) {
        guard reset || registry != self.registry || canReadHID != self.canReadHID else { return }
        self.registry = registry
        self.canReadHID = canReadHID
        version &+= 1
        due = 0
        state = registry == nil ? .disconnected : .checking
        // An I/O already running is allowed to drain. Its result has an old
        // version, and cannot restore a previous device's percentage.
    }

    mutating func request(at now: TimeInterval, force: Bool = false) -> Request? {
        guard let registry, pending == nil, force || now >= due else { return nil }
        sequence &+= 1
        let request = Request(version: version, sequence: sequence, registry: registry, canReadHID: canReadHID)
        pending = request
        return request
    }

    @discardableResult
    mutating func complete(_ request: Request, value: BatteryReading?, now: TimeInterval) -> Bool {
        guard pending == request else { return false }
        pending = nil
        guard request.version == version else { return false }
        due = now + (value == nil ? 15 : 60)
        state = value.map(BatteryState.ready) ?? .unavailable
        return true
    }
}
