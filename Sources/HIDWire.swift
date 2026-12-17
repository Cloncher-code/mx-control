import Foundation

enum LinkError: LocalizedError {
    case absent, access(Int32), timeout, rejected(UInt8), unsupported, mismatch
    var errorDescription: String? {
        switch self {
        case .absent: return "Проверьте Bluetooth и подключение мыши."
        case .access(let code): return String(format: "Нет доступа к HID (0x%08X). Проверьте мониторинг ввода.", code)
        case .timeout: return "Нет ответа. Подвигайте мышью и повторите."
        case .rejected(let code): return "Мышь отклонила команду (код \(code))."
        case .unsupported: return "Мышь не поддерживает эту команду."
        case .mismatch: return "Мышь не подтвердила настройку DPI."
        }
    }
}

// The command, battery, and button queues can all issue IRoot
// lookups at once. Keep their nonzero software IDs disjoint across Link lifetimes.
final class HIDChannel {
    static let commands = HIDChannel(8...12)
    static let battery = HIDChannel(13...15)
    static let buttons = HIDChannel(1...7)
    private let ids: ClosedRange<UInt8>
    private var nextID: UInt8
    private let lock = NSLock()

    private init(_ ids: ClosedRange<UInt8>) {
        self.ids = ids
        nextID = ids.lowerBound
    }

    func next(_ index: UInt8, _ function: UInt8) -> HIDRequest {
        lock.lock()
        defer { lock.unlock() }
        let id = nextID
        nextID = id == ids.upperBound ? ids.lowerBound : id + 1
        return HIDRequest(header: [0x11, 0xff, index, function << 4 | id])
    }
}

struct HIDRequest {
    let header: [UInt8]
    private(set) var reply: [UInt8]?

    static func isNotification(_ packet: [UInt8]) -> Bool {
        // Error frames store the failed feature in byte 3, including IRoot (0).
        packet.count == 20 && packet[0] == 0x11 && packet[1] == 0xff &&
            packet[2] != 0xff && packet[3] & 0x0f == 0
    }

    mutating func accept(_ packet: [UInt8]) {
        guard reply == nil, packet.count == 20 else { return }
        if packet.starts(with: header) || packet.starts(with: [0x11, 0xff, 0xff] + header.dropFirst(2)) {
            reply = packet
        }
    }
}
