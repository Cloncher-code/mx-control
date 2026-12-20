import Foundation
@main struct Core {
    static func testHIDRouting() {
        var perChannel = [Set<UInt8>]()
        for channel in [HIDChannel.commands, HIDChannel.buttons, HIDChannel.battery] {
            var ids = Set<UInt8>()
            var previous: UInt8?
            for _ in 0..<32 {
                let header = channel.next(5, 3).header
                let id = header[3] & 0x0f
                precondition(header == [0x11, 0xff, 5, 0x30 | id] && id != 0 && id != previous)
                ids.insert(id)
                previous = id
            }
            perChannel.append(ids)
        }
        for i in perChannel.indices {
            for j in perChannel.indices where i < j { precondition(perChannel[i].isDisjoint(with: perChannel[j])) }
        }
        precondition(perChannel.reduce(into: Set<UInt8>()) { $0.formUnion($1) } == Set(UInt8(1)...15))

        // Simultaneous IRoot.getFeature lookups differ only by software ID.
        var dpi = HIDChannel.commands.next(0, 0)
        var buttons = HIDChannel.buttons.next(0, 0)
        var battery = HIDChannel.battery.next(0, 0)
        let batteryReply = battery.header + [14] + [UInt8](repeating: 0, count: 15)
        dpi.accept(batteryReply)
        buttons.accept(batteryReply)
        precondition(dpi.reply == nil && buttons.reply == nil)
        let dpiReply = dpi.header + [6] + [UInt8](repeating: 0, count: 15)
        let buttonReply = buttons.header + [9] + [UInt8](repeating: 0, count: 15)
        let rootError: [UInt8] = [0x11, 0xff, 0xff, 0, buttons.header[3], 7] + [UInt8](repeating: 0, count: 14)
        precondition(!HIDRequest.isNotification(rootError))
        dpi.accept(buttonReply)
        dpi.accept(rootError)
        buttons.accept(dpiReply)
        precondition(dpi.reply == nil && buttons.reply == nil)
        for offset in 0...3 {
            var foreign = dpiReply
            foreign[offset] ^= 0x10
            dpi.accept(foreign)
        }
        dpi.accept(Array(dpiReply.dropLast()))
        precondition(dpi.reply == nil)
        buttons.accept(rootError)
        buttons.accept(buttonReply)
        dpi.accept(dpiReply)
        precondition(buttons.reply == rootError && dpi.reply == dpiReply)
        battery.accept(dpiReply)
        battery.accept(rootError)
        precondition(battery.reply == nil)
        battery.accept(batteryReply)
        precondition(battery.reply == batteryReply)

        var read = HIDChannel.buttons.next(9, 2)
        let failure: [UInt8] = [0x11, 0xff, 0xff, 9, read.header[3], 7] + [UInt8](repeating: 0, count: 14)
        for offset in 3...4 {
            var unrelated = failure
            unrelated[offset] ^= 0x10
            read.accept(unrelated)
        }
        precondition(read.reply == nil && !HIDRequest.isNotification(failure))
        read.accept(failure)
        precondition(read.reply == failure)

        var next = HIDChannel.commands.next(0, 0)
        next.accept(dpiReply)
        var event: [UInt8] = [0x11, 0xff, 9, 0] + [UInt8](repeating: 0, count: 16)
        precondition(HIDRequest.isNotification(event))
        next.accept(event)
        event[3] = 0x10
        precondition(HIDRequest.isNotification(event))
        event[1] = 2
        precondition(!HIDRequest.isNotification(event))
        precondition(next.reply == nil)
        print("PASS HID++ isolated IDs, replies, IRoot errors, notifications")
    }

    static func main() throws {
        testHIDRouting()
        var remembered = Settings()
        remembered.rememberDPI(1450)
        precondition(remembered.restorationDPI == 1450)
        remembered.restoreDPI = false
        remembered.rememberDPI(1700)
        precondition(remembered.restorationDPI == nil)
        remembered.saveVibration(0, for: "mouse-a")
        remembered.saveVibration(68, for: "mouse-b")
        let reloaded = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(remembered))
        precondition(reloaded.savedVibration(for: "mouse-a") == 0)
        precondition(reloaded.savedVibration(for: "mouse-b") == 68)
        precondition(reloaded.savedVibration(for: "different") == nil)
        var gain: [UInt8] = [0x81, 35]
        var writes = 0
        let fake: HapticStrengthWire.Request = { function, bytes in
            if function == 2 { writes += 1; gain = bytes }
            return gain
        }
        let imported = try HapticStrengthWire.reconcile(nil, fake)
        precondition(imported == 35 && writes == 0)
        let restoredGain = try HapticStrengthWire.reconcile(68, fake)
        precondition(restoredGain == 68 && writes == 1 && gain == [0x81, 68])
        let unchanged = try HapticStrengthWire.reconcile(68, fake)
        precondition(unchanged == 68 && writes == 1)
        let silenced = try HapticStrengthWire.reconcile(0, fake)
        precondition(silenced == 0 && writes == 2 && gain == [0x80, 0])
        do {
            _ = try HapticStrengthWire.reconcile(68) { _,_ in [0x81, 40] }
            preconditionFailure("Accepted an unverified vibration change")
        } catch { }
        print("PASS background restore: cursor opt-out, per-device vibration, zero, round-trip, idempotency and readback")

        try MagSpeedTests.run()
        try OfflinePreferencesTests.run()
        HardwareSessionTests.run()
        try InteractionTests.run()
        try StateTests.run()
        RuntimeTests.run()
        for mask in 0...3 {
            let plan = SetupPlan(rawValue: mask)
            for control in [true, false] {
                for monitor in [true, false] {
                    let missing = plan.missing(control: control, monitor: monitor)
                    precondition(missing.contains(.control) == (mask >= 2 && !control))
                    precondition(missing.contains(.monitor) == (mask % 2 == 1 && !monitor))
                    if missing.count == 2 { precondition(missing == [.control, .monitor]) }
                }
            }
        }
        print("PASS 16 permission combinations")
        let domain = "test." + UUID().uuidString
        let suite = UserDefaults(suiteName:domain)!
        defer { suite.removePersistentDomain(forName:domain) }
        func digestFixture(_ data: Data) -> Data {
            let input = String(decoding: data, as: UTF8.self)
            precondition(input == "mx-test-salt:TESTA" || input == "mx-test-salt:TESTB")
            return Data(repeating: input.utf8.last!, count: 32)
        }
        suite.set("mx-test-salt", forKey: "finish.salt")
        let first = Finish.profileKey("TestA",defaults:suite,digest:digestFixture)!
        let second = Finish.profileKey("TestB",defaults:suite,digest:digestFixture)!
        precondition(first != second && first == Finish.profileKey(" testa \n",defaults:suite,digest:digestFixture))
        precondition(first == "finish." + Data(repeating: 65, count: 32).base64EncodedString())
        #if canImport(CryptoKit)
        precondition(Finish.profileKey("TestA", defaults: suite) == "finish.0CBbXBqpZ/mcVqi6dVz5V5wZOfTw2h0iN/lHW2A5izQ=")
        #endif
        Finish.white.remember(key:first,variant:1,defaults:suite)
        Finish.graphite.remember(key:second,variant:2,defaults:suite)
        precondition(Finish.resolve(key:first,variant:2,defaults:suite) == .white)
        precondition(Finish.resolve(key:second,variant:nil,defaults:suite) == .graphite)
        precondition(Finish.resolve(key:nil,variant:2,defaults:suite) == .graphite)
        precondition(Finish.profileKey("00000000",defaults:suite,digest:digestFixture) == nil)
        precondition(Finish.profileKey("  ",defaults:suite,digest:digestFixture) == nil)
        precondition(Finish.profileKey(nil,defaults:suite,digest:digestFixture) == nil)
        precondition(suite.persistentDomain(forName: domain)?.keys.allSatisfy {
            !$0.contains("TESTA") && !$0.contains("TESTB")
        } == true)
        print("PASS serial profile, variant lookup, independent white and graphite")
        var settings = Settings()
        settings.buttons = [0:.off,1:.off,3:.copy,4:.paste]
        precondition(settings.modifiesInput)
        precondition(!Settings().modifiesInput)
        precondition(DPI.nearest(1217) == 1200 && DPI.nearest(1225) == 1250 && !DPI.valid(1001))
        precondition(DPI.nearest(Int.max) == 8000 && DPI.nearest(-1) == 200)
        precondition(Feedback.supported([0,0,0,0,8,0,0,12]) == [2,3,27])
        settings.setWave(12, for: .back)
        precondition(settings.waveFor(.back) == 12 && settings.waveFor(.forward) == nil)
        settings.setWave(-1, for: .back)
        precondition(settings.waveFor(.back) == nil)
        precondition(settings.action(0) == .original && settings.action(1) == .original)
        precondition(settings.action(3) == .copy && settings.action(4) == .paste)
        settings.reverseX = true
        settings.speedX = 0.3
        settings.speedY = 2.5
        var x = Steps(), y = Steps()
        var a: Int64 = 0, b: Int64 = 0
        for _ in 1...100 {
            a += x.convert(1, factor: settings.factor(horizontal: true))
            b += y.convert(1, factor: settings.factor(horizontal: false))
        }
        precondition(a == -30 && b == 250)
        var flip = Steps()
        precondition(flip.convert(1, factor: 0.7) == 0)
        precondition(flip.convert(-1, factor: 0.7) == 0)
        precondition(flip.convert(-1, factor: 0.7) == -1)
        settings.setWave(12, for: .hold)
        precondition(settings.needsFeedback)
        settings.feedbackEnabled = false
        precondition(!settings.needsFeedback && settings.waveFor(.hold) == 12)
        settings.buttons[0xc3] = .copy
        settings.buttons[0x1a0] = .paste
        settings.buttons[0xc4] = .original
        precondition(settings.specialKeys == [0xc3,0x1a0])
        settings.holdMilliseconds = 250
        settings.restoreDPI = false
        settings.buzzX = true
        settings.targetDPI = 1200
        let restored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        precondition(restored == settings)
        print("PASS buttons, axes, fractional speed, reverse, settings")
    }
}
