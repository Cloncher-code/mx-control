import Foundation

enum MagSpeedTests {
    private static let caps: [UInt8] = [1, 16, 50, 90]
    private static let auto: [UInt8] = [2, 20, 45]
    private static let ratchet: [UInt8] = [2, 255, 45]
    private static let spin: [UInt8] = [1, 20, 45]

    static func run() throws {
        for (old, title, mode) in [
            ("Авто (SmartShift)", "SmartShift", MagSpeedMode.automatic),
            ("По щелчкам", "Построчная", .ratchet),
            ("Свободное вращение", "Свободная", .freeSpin)
        ] {
            let previous = try JSONSerialization.data(withJSONObject: ["mode": old])
            let restored = try JSONDecoder().decode(PendingMagSpeed.self, from: previous)
            precondition(restored.mode == mode && restored.mode.title == title)
            let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as? [String: String]
            precondition(saved?["mode"] == old)
        }
        print("PASS new mode titles preserve the saved modes of prior versions")

        for (status, mode) in [(auto, MagSpeedMode.automatic), (ratchet, .ratchet), (spin, .freeSpin)] {
            let state = try MagSpeedState(capabilities: caps, status: status)
            precondition(state.mode == mode && state.force == 45 && state.supportsForce)
            let draft = MagSpeedDraft(state)
            let unchanged = try draft.payload(from: state)
            precondition(unchanged == [0, 0, 0])
            for newMode in MagSpeedMode.allCases where newMode != mode {
                var changed = draft
                changed.mode = newMode
                let payload = try changed.payload(from: state)
                precondition(payload[0] == (newMode == .freeSpin ? 1 : 2) && payload[2] == 0)
                if newMode == .ratchet { precondition(payload[1] == 255) }
                if newMode == .freeSpin { precondition(payload[1] == 0) }
                if newMode == .automatic { precondition(payload[1] == (mode == .ratchet ? 16 : 20)) }
            }
        }
        let current = try MagSpeedState(capabilities: caps, status: auto)
        for threshold in UInt8(1)...254 {
            var draft = MagSpeedDraft(current)
            draft.threshold = threshold
            let change = try draft.payload(from: current)
            precondition(change == [0, threshold == 20 ? 0 : threshold, 0])
        }
        for force in UInt8(1)...100 {
            var draft = MagSpeedDraft(current)
            draft.force = force
            let change = try draft.payload(from: current)
            precondition(change == [0, 0, force == 45 ? 0 : force])
        }
        for value in [UInt8(0), 255] {
            var invalid = MagSpeedDraft(current); invalid.threshold = value
            do { _ = try invalid.payload(from: current); preconditionFailure("accepted invalid threshold") }
            catch MagSpeedError.invalid {}
        }
        let noTorque = try MagSpeedState(capabilities: [0, 16, 50, 0], status: auto)
        precondition(noTorque.force == nil && noTorque.initialForce == nil)
        for raw in [[UInt8(2)], [UInt8(5), 10, 10], [UInt8(2), 0, 10]] {
            do { _ = try MagSpeedState(capabilities: caps, status: raw); preconditionFailure("accepted malformed mode") }
            catch MagSpeedError.unreadable {}
        }
        var invalidForce = MagSpeedDraft(noTorque); invalidForce.force = 44
        do { _ = try invalidForce.payload(from: noTorque); preconditionFailure("wrote unsupported torque") }
        catch MagSpeedError.invalid {}
        var tune = MagSpeedDraft(current); tune.force = 70
        var calls: [UInt8] = []
        let actual = try MagSpeedWire.apply(tune, expected: current) { function, bytes in
            calls.append(function)
            if function == 0 { return caps }
            if function == 2 { precondition(bytes == [0, 0, 70]); return auto } // ignore echo
            return calls.count == 2 ? auto : [2, 20, 70]
        }
        precondition(calls == [0, 1, 2, 1] && actual.force == 70)
        calls = []
        do {
            _ = try MagSpeedWire.apply(tune, expected: current) { function, _ in
                calls.append(function)
                return function == 0 ? caps : auto
            }
            preconditionFailure("trusted an unconfirmed write")
        } catch MagSpeedError.unconfirmed {}
        precondition(calls == [0, 1, 2, 1])
        calls = []
        do {
            _ = try MagSpeedWire.apply(tune, expected: current) { function, _ in
                calls.append(function)
                return function == 0 ? caps : ratchet
            }
            preconditionFailure("overwrote a physical switch after editing")
        } catch MagSpeedError.changed {}
        precondition(calls == [0, 1])
        calls = []
        _ = try MagSpeedWire.apply(MagSpeedDraft(current), expected: current) { function, _ in
            calls.append(function); return function == 0 ? caps : auto
        }
        precondition(calls == [0, 1])
        print("PASS MagSpeed: all three modes, 254 thresholds, 100 torque levels, capability, stale-state and read-back guards")

        var profile = Settings()
        profile.speedX = 0
        profile.reverseX = true
        profile.speedY = 4.95
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(profile))
        precondition(restored == profile)
        precondition(restored.factor(horizontal: false) == 4.95 && restored.factor(horizontal: true) == 0)
        precondition(ScrollSpeed.standard == 0...150 && ScrollSpeed.extended == 150...500)
        precondition(ScrollSpeed.bounded(ScrollSpeed.percentage(restored.speedY), in: ScrollSpeed.standard) == 150)
        precondition(ScrollSpeed.factor(0, in: ScrollSpeed.standard) == 0)
        precondition(ScrollSpeed.factor(150, in: ScrollSpeed.standard) == 1.5)
        precondition(ScrollSpeed.factor(500, in: ScrollSpeed.extended) == 5)
        precondition(ScrollSpeed.factor(487, in: ScrollSpeed.extended) == 4.85)
        precondition(ScrollSpeed.normalized(Double.nan) == 1 && ScrollSpeed.normalized(-1) == 0)
        precondition(ScrollSpeed.allowsScaling(factor: 0, continuous: true, momentum: false))
        precondition(!ScrollSpeed.allowsScaling(factor: 2, continuous: true, momentum: false))
        precondition(!ScrollSpeed.allowsScaling(factor: 0, continuous: false, momentum: true))
        var steps = Steps()
        _ = steps.convert(1, factor: 0.6)
        precondition(steps.convert(100, factor: 0) == 0 && steps.residue == 0)
        precondition(steps.convert(1, factor: 0.6) == 0)
        print("PASS wheel speed: 0–150% / 150–500%, legacy values, exact zero and unrelated/inertial event policy")
    }
}
