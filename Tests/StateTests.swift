import Foundation

enum StateTests {
    static func run() throws {
        batteryPayloads()
        batteryRefresh()
        permissions()
        try dpi()
        clicks()
        try backwardSettings()
    }

    private static func batteryPayloads() {
        for raw in UInt8.min...UInt8.max {
            let percent = raw <= 100 ? Int(raw) : nil
            let gauge = BatteryReader.unified([15, 3], [raw, 1, 0, 0])
            precondition(gauge?.percent == percent && gauge?.source == .unified)
            let noGauge = BatteryReader.unified([15, 1], [raw, 2, 0, 0])
            precondition(noGauge?.percent == nil && noGauge?.level == .low)
            precondition(BatteryReader.percent(Double(raw)) == percent)
        }
        let levels: [UInt8: BatteryReading.Level] = [1:.critical, 2:.low, 4:.good, 8:.full]
        for caps in UInt8(0)...15 {
            for status in UInt8(0)...15 {
                precondition(BatteryReader.unified([caps, 1], [0, status, 0, 0])?.level == levels[caps & status])
            }
        }
        for state in UInt8.min...UInt8.max {
            let a = BatteryReader.unified([15, 3], [22, 2, state, 0])!
            let b = BatteryReader.legacy([25, 6], [22, 10, state])
            switch state {
            case 0: precondition(a.charge == .discharging && a.percent == 22 && b?.percent == 22)
            case 1, 2: precondition(a.charge == .charging && b?.charge == .charging && b?.percent == nil)
            case 3: precondition(a.charge == .full && a.percent == nil && b?.title == "Заряжено")
            case 4: precondition(a.charge == .unknown && b?.charge == .charging)
            default: precondition(a.charge == .unknown && b == nil)
            }
        }
        precondition(BatteryReader.unified([15, 3], [0, 8, 0, 0])?.percent == nil)
        precondition(BatteryReader.unified([15, 3], [0, 1, 0, 0])?.percent == 0)
        precondition(BatteryReader.unified([15, 3], [99, 2, 0]) == nil)
        precondition(BatteryReader.unified([15], [12, 1, 0, 0]) == nil)
        for (raw, bucket) in [(1, BatteryReading.Level.critical), (10,.critical), (11,.low), (30,.low),
                              (31,.good), (80,.good), (81,.full), (100,.full)] {
            let coarse = BatteryReader.legacy([4, 6], [UInt8(raw), 0, 0])
            precondition(coarse?.level == bucket && coarse?.percent == nil)
        }
        precondition(BatteryReader.legacy([100, 4], [59, 0, 0])?.level == .good)
        precondition(BatteryReader.legacy([100, 6], [0, 0, 0]) == nil)
        precondition(BatteryReader.legacy([100, 6], [51, 52, 0]) == nil)
        precondition(BatteryReader.legacy([1, 6], [90, 50, 0]) == nil)
        precondition(BatteryReader.legacy([100, 6], [90, 50]) == nil)
        for raw in [-20.0, 74.4, 110.0, .nan, .infinity] { precondition(BatteryReader.percent(raw) == nil) }

        struct Call: Equatable { let feature: UInt16; let fn: UInt8 }
        var trace = [Call]()
        var systemReads = 0
        func system(_ number: Double) -> Double { systemReads += 1; return number }
        for scenario in 0..<7 {
            trace.removeAll()
            systemReads = 0
            let result = BatteryReader.read({ feature, fn in
                trace.append(Call(feature: feature, fn: fn))
                switch (scenario, feature, fn) {
                case (0, 0x1004, 0): return [15, 3]
                case (0, 0x1004, 1): return [63, 4, 1, 0]
                case (1, 0x1004, 0), (2, 0x1004, 0): return [15, 1]
                case (1, 0x1004, 1), (2, 0x1004, 1): return [0, 2, 0, 0]
                case (2, 0x1000, 1), (3, 0x1000, 1): return [100, 6]
                case (2, 0x1000, 0), (3, 0x1000, 0): return [21, 20, 0]
                case (4, 0x1004, 0): return [15, 3]
                case (4, 0x1004, 1): throw LinkError.timeout
                case (5, 0x1004, 0): return [15]
                default: throw LinkError.unsupported
                }
            }, systemPercent: { system(scenario == 6 ? 123 : 86) })
            switch scenario {
            case 0:
                precondition(result?.percent == 63 && result?.source == .unified && result?.detail.contains("Заряжается") == true)
                precondition(trace == [Call(feature: 0x1004, fn: 0), Call(feature: 0x1004, fn: 1)] && systemReads == 0)
            case 1:
                precondition(result?.level == .low && result?.source == .unified && trace.count == 3 && systemReads == 0)
            case 2, 3: precondition(result?.percent == 21 && result?.source == .legacy && systemReads == 0)
            case 4, 5: precondition(result?.percent == 86 && result?.source == .system && systemReads == 1)
            default: precondition(result == nil && systemReads == 1)
            }
        }
        let systemOnly = BatteryReader.read(nil, systemPercent: { 0 })
        precondition(systemOnly?.title == "0 %" && systemOnly?.detail.contains("macOS") == true)
        precondition(BatteryReader.read(nil, systemPercent: { nil }) == nil)
        print("PASS battery byte sweeps, valid 0–100%, 256 capability/level pairs, fallbacks and missing data")
    }

    private static func batteryRefresh() {
        var poll = BatteryPoll()
        precondition(poll.request(at: 0) == nil && poll.state == .disconnected)
        poll.update(registry: 17, canReadHID: true)
        precondition(poll.state == .checking)
        let first = poll.request(at: 0)!
        precondition(first.registry == 17 && first.canReadHID && poll.request(at: 1, force: true) == nil)
        let value = BatteryReading(percent: 33, level: nil, charge: .charging, source: .unified)
        precondition(poll.complete(first, value: value, now: 1) && poll.state == .ready(value))
        precondition(poll.request(at: 60) == nil)
        let refresh = poll.request(at: 61)!
        precondition(!poll.complete(first, value: nil, now: 62) && poll.state == .ready(value))
        precondition(poll.complete(refresh, value: nil, now: 62) && poll.state == .unavailable)
        precondition(poll.state.title == "Заряд недоступен" && poll.state.symbol == "questionmark.circle")
        precondition(poll.request(at: 76) == nil)
        let retry = poll.request(at: 77)!
        poll.update(registry: nil, canReadHID: true)
        precondition(poll.state == .disconnected && !poll.complete(retry, value: value, now: 78))
        poll.update(registry: 18, canReadHID: true)
        let other = poll.request(at: 80)!
        poll.update(registry: 18, canReadHID: false)
        precondition(poll.state == .checking && poll.request(at: 81) == nil)
        precondition(!poll.complete(other, value: value, now: 81))
        let fallback = poll.request(at: 81)!
        precondition(!fallback.canReadHID)
        precondition(poll.complete(fallback, value: value, now: 81))
        poll.update(registry: 18, canReadHID: false, reset: true)
        precondition(poll.state == .checking && poll.request(at: 82) != nil)
        print("PASS battery lifecycle: disconnect, wake, permission changes, single in flight, retry and stale readings")
    }

    private static func permissions() {
        for modern in [false, true] {
            for mask in 0..<8 {
                let access = PermissionAccess(monitoring: mask & 1 != 0, modifying: mask & 2 != 0, posting: mask & 4 != 0)
                let expected = (mask & 6 == 6 ? [] : [Permission.control]) + (mask & 1 == 1 ? [] : [.monitor])
                precondition(access.missing == expected && access.current == expected.first)
                precondition(access.hasAll == (mask == 7))
                let display = access.summary(modern: modern)
                precondition(display.contains(Permission.control.guide(modern: modern).title) == (mask & 6 != 6))
                precondition(display.contains("Мониторинг ввода") == (mask & 1 == 0))
                precondition((display == "Все разрешения есть") == (mask == 7))
                for permission in expected {
                    let guide = permission.guide(modern: modern)
                    precondition(guide.route.contains("Конфиденциальность и безопасность"))
                    precondition(guide.deepLink?.scheme == "x-apple.systempreferences")
                    precondition(guide.deepLink?.absoluteString.hasSuffix("Privacy_" + guide.anchor) == true)
                }
            }
        }
        precondition(Permission.control.guide(modern: true).title == "Обход защиты системы и приложений")
        precondition(Permission.control.guide(modern: false).title == "Универсальный доступ")
        print("PASS actual missing permission combinations, next step, modern/legacy guidance")
    }

    private static func dpi() throws {
        precondition(DPI.parse(" 1450\n") == 1450 && DPI.parse("1.45") == nil && DPI.parse("") == nil)
        precondition(DPI.position(Int.min) == 0 && DPI.position(Int.max) == 1)
        precondition(DPI.target(fraction: .nan, width: 420) == nil && DPI.target(fraction: 0.3, width: 0) == nil)
        for value in stride(from: 200, through: 8000, by: 50) {
            var device: [UInt8] = [0, 0x03, 0xe8]
            var order = [UInt8]()
            func send(_ fn: UInt8, _ payload: [UInt8]) throws -> [UInt8] {
                order.append(fn)
                switch fn {
                case 3: device = payload; return []
                case 2: return device
                default: throw LinkError.unsupported
                }
            }
            precondition(DPI.target(fraction: DPI.position(value), width: 1_000_000) == value)
            try DPIWire.apply(value, send)
            precondition(order == [3, 2] && device[0] == 0)
            precondition(Int(device[1]) << 8 | Int(device[2]) == value)
        }
        for mark in DPI.marks { precondition(DPI.target(fraction: DPI.position(mark) + 0.002, width: 380) == mark) }
        for invalid in [0, 201, 1111, 8050, Int.max] {
            do {
                try DPIWire.apply(invalid) { _,_ in preconditionFailure("Invalid DPI sent to device") }
                preconditionFailure("Invalid DPI accepted")
            } catch LinkError.unsupported {}
        }
        let readExternal = try DPIWire.read { _,_ in [0, 0x04, 0xd2] }
        precondition(readExternal == 1234) // Other software may use a different step.
        for data: [UInt8] in [[], [0, 0x04], [1, 0x04, 0xd2], [0, 0xfe, 0xff]] {
            do {
                _ = try DPIWire.read { _,_ in data }
                preconditionFailure("Invalid DPI response")
            } catch LinkError.mismatch {}
        }
        do {
            try DPIWire.apply(1450) { _,_ in [0, 0x03, 0xe8] }
            preconditionFailure("DPI write without a correct readback")
        } catch LinkError.mismatch {}
        print("PASS 157 DPI values, nonlinear cursor scale, invalid data and write/readback")
    }

    private static func clicks() {
        for action in Action.allCases {
            for button in 0...10 {
                for passive in [false, true] {
                    for succeeds in [false, true] {
                        var capture = ClickCapture()
                        var calls = 0
                        let attempts = !passive && (2...6).contains(button) && action != .original
                        func perform(_ sent: Action) -> Bool {
                            precondition(sent == action)
                            calls += 1
                            return succeeds
                        }
                        let swallowed = attempts && succeeds
                        precondition(!capture.handle(button, phase: .up, passive: passive, action: action, perform: perform))
                        precondition(capture.handle(button, phase: .down, passive: passive, action: action, perform: perform) == swallowed)
                        precondition(capture.handle(button, phase: .drag, passive: passive, action: action, perform: perform) == swallowed)
                        precondition(capture.handle(button, phase: .up, passive: passive, action: action, perform: perform) == swallowed)
                        precondition(!capture.handle(button, phase: .up, passive: passive, action: action, perform: perform))
                        precondition(calls == (attempts ? 1 : 0))
                    }
                }
            }
        }
        var capture = ClickCapture()
        precondition(capture.handle(3, phase: .down, passive: false, action: .copy) { _ in true })
        precondition(!capture.handle(3, phase: .down, passive: false, action: .original) { _ in preconditionFailure() })
        precondition(!capture.handle(3, phase: .up, passive: false, action: .original) { _ in preconditionFailure() })
        var settings = Settings()
        settings.buttons = [0xc3: .appWindows, 0x1a0: .showDesktop, 0xc4: .off]
        precondition(SpecialPlan(settings, posting: false, desktops: true).actions == [0xc4: .off])
        precondition(!SpecialPlan(settings, posting: true, desktops: true).wantsXY)
        print("PASS \(Action.allCases.count * 44) click/remap sequences, passive/failed input, release and new actions")
    }

    private static func backwardSettings() throws {
        enum OldAction: String, Codable { case overview = "Mission Control", copy = "Копировать", off = "Отключить" }
        struct OldKeys: Codable {
            let buttons: [Int: OldAction]
            let targetDPI: Int?
            let patterns: [String: Int]?
        }
        var legacy = Settings()
        legacy.buttons = [0xc3: .overview, 0x1a0: .copy, 4: .off]
        legacy.targetDPI = 2400
        legacy.setWave(4, for: .vertical)
        legacy.setWave(23, for: .horizontal)
        let oldBytes = try JSONEncoder().encode(legacy)
        let current = try JSONDecoder().decode(Settings.self, from: oldBytes)
        precondition(current == legacy && current.buttons[0xc3] == .overview)
        var updated = current
        updated.buttons[2] = .appWindows
        updated.buttons[3] = .showDesktop
        let saved = try JSONEncoder().encode(updated)
        let old = try JSONDecoder().decode(OldKeys.self, from: saved)
        precondition(old.buttons == [0xc3: .overview, 0x1a0: .copy, 4: .off])
        precondition(old.targetDPI == 2400 && old.patterns?[Feedback.vertical.rawValue] == 4)
        let modern = try JSONDecoder().decode(Settings.self, from: saved)
        precondition(modern == updated && modern.action(2) == .appWindows && modern.action(3) == .showDesktop)
        updated.buttons[2] = .copy
        updated.buttons[3] = nil
        let reset = try JSONDecoder().decode(OldKeys.self, from: JSONEncoder().encode(updated))
        precondition(reset.buttons[2] == .copy && reset.buttons[3] == nil)
        print("PASS older settings decode after saving new actions; haptic IDs, DPI and existing mappings retained")
    }
}
