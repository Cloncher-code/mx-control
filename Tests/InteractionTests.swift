import Foundation

// Offline fixtures only. No IOHIDDevice, CG event tap, keyboard posting,
// application launch, real preferences or mouse are required by these tests.
enum InteractionTests {
    static func run() throws {
        continuousScroll()
        try choicesAndLabels()
        try controlReporting()
        gestures()
        shortcuts()
    }

    private static func continuousScroll() {
        var settings = Settings()
        settings.setWave(4, for: .vertical)
        func scroll(_ y: Bool, _ x: Bool, _ momentum: Bool = false) -> Feedback? {
            MouseInput.scroll(vertical: y, horizontal: x, momentum: momentum, settings: settings)
        }
        precondition(MouseInput.matches(1, device: [1, 2]))
        for id: UInt64? in [0, 3, nil] { precondition(!MouseInput.matches(id, device: [0, 1, 2])) }
        precondition(MouseInput.axis(page: 1, usage: 0x38, delta: -7) == .vertical)
        precondition(MouseInput.axis(page: 12, usage: 0x238, delta: 9) == .horizontal)
        precondition(MouseInput.axis(page: 1, usage: 0x38, delta: 0) == nil)
        precondition(MouseInput.axis(page: 1, usage: 0x30, delta: 8) == nil)
        precondition(MouseInput.axis(page: 7, usage: 0x38, delta: -1) == nil)
        precondition(scroll(false, false) == nil && scroll(true, true) == .vertical)
        precondition(scroll(true, false, true) == nil && scroll(false, true) == nil)
        settings.setWave(2, for: .horizontal)
        precondition(scroll(false, true) == .horizontal)
        settings.feedbackEnabled = false
        precondition(scroll(true, true) == nil)
        settings.feedbackEnabled = true

        for id in 0...31 {
            let axis: Feedback = id.isMultiple(of: 2) ? .vertical : .horizontal
            settings.setWave(id, for: axis)
            for interval in [1, 8, 50, 180] {
                var gate = PulseGate()
                var starts = [Double]()
                var done: Double?
                for ms in stride(from: 0, to: 10_000, by: interval) {
                    let now = Double(ms) / 1000
                    if let end = done, now >= end { gate.finish(at: now, succeeded: true); done = nil }
                    guard let event = scroll(axis == .vertical, axis == .horizontal) else { preconditionFailure() }
                    precondition(settings.waveFor(event) == UInt8(id))
                    if gate.begin(at: now, event: event, blocked: false) {
                        precondition(done == nil)
                        if let prior = starts.last { precondition(now - prior >= PulseGate.interval - 1e-8) }
                        starts.append(now)
                        done = now + 0.045
                    }
                    // Duplicate source when both CoreGraphics and HID saw the same detent.
                    precondition(!gate.begin(at: now, event: event, blocked: false))
                }
                precondition(starts.first == 0 && starts.last! > 9.65 && (49...63).contains(starts.count))
                if done != nil { gate.finish(at: 10.1, succeeded: true) }
                precondition(!gate.inFlight)
                precondition(gate.begin(at: 12, event: axis, blocked: false))
            }
        }
        var gate = PulseGate()
        precondition(!gate.begin(at: 0, event: .vertical, blocked: true))
        precondition(gate.begin(at: 0, event: .horizontal, blocked: false))
        for ms in 1...900 {
            precondition(!gate.begin(at: Double(ms)/1000, event: .vertical, blocked: false))
        }
        gate.finish(at: 0.9, succeeded: false)
        precondition(!gate.begin(at: 1.14, event: .vertical, blocked: false))
        precondition(gate.begin(at: 1.16, event: .vertical, blocked: false))
        gate.finish(at: 1.2, succeeded: true)
        precondition(gate.begin(at: 1.23, event: .hold, blocked: false))
        gate.finish(at: 1.24, succeeded: true)
        precondition(gate.begin(at: 1.4, event: .vertical, blocked: false))
        print("PASS 128 sustained streams, 2 sources, 160 ms limit, no backlog, timeout recovery")
    }

    private static func choicesAndLabels() throws {
        let known = WaveMenu(supported: nil)
        precondition(known.primary == [0, 1] && known.other.contains(4) && known.other.contains(27))
        precondition(WaveMenu.name(-1) == "Выкл." && WaveMenu.name(4) == "Лёгкий")
        let reduced = WaveMenu(supported: [2,3,7,30,3,88])
        precondition(reduced.primary == [2,3] && reduced.other == [7,30])
        precondition(WaveMenu.name(30) == "Сигнал 30" && reduced.playable(30) == 30)
        precondition(reduced.playable(0) == nil && reduced.playable(4) == nil)
        let empty = WaveMenu(supported: [])
        precondition(empty.primary.isEmpty && empty.other.isEmpty)
        var settings = Settings()
        settings.buzzY = true
        settings.wave = 4
        precondition(settings.waveID(.vertical) == 4)
        for id in [-1, 0, 1, 4, 17, 27, 31, 255, 1000, -7] {
            settings.setWave(id, for: .vertical)
            settings.setWave(0, for: .horizontal)
            let saved = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
            precondition(saved == settings && saved.waveID(.vertical) == id)
            if !(0...31).contains(id) { precondition(saved.waveFor(.vertical) == nil) }
        }
        precondition(Part.forward.mapTitle(settings) == "Вперёд" && Part.back.mapTitle(settings) == "Назад")
        settings.buttons = [0xc3: .overview, 0x1a0: .copy, 2: .close, 4: .back, 3: .forward]
        precondition(Part.gesture.mapTitle(settings) == "Mission Control" && Part.gesture.rawValue == "Кнопка жестов")
        precondition(Part.panel.mapTitle(settings) == "Копировать" && Part.main.mapTitle(settings) == "Закрыть вкладку")
        precondition(Part.forward.mapTitle(settings) == "Назад" && Part.back.mapTitle(settings) == "Вперёд")
        settings.buttons[0xc3] = .off
        precondition(Part.gesture.mapTitle(settings) == "Отключено")
        print("PASS waveform menus, unknown and unavailable IDs, legacy settings and function captions")
    }

    private final class FakeReports {
        var state: UInt8 = 0
        var rawSupport = true
        var ignoreRaw = false
        var rejectRaw = false
        var writes = [UInt8]()
        func call(_ fn: UInt8, _ args: [UInt8]) throws -> [UInt8] {
            switch fn {
            case 0: return [2]
            case 1: return [0, args[0] == 1 ? 0xc3 : 0xc4, 0, 0, 0x20, 0, 0, 0, rawSupport ? 1 : 0]
            case 2: return args + [state, 0, 0, 0]
            case 3:
                precondition(args.count == 6 && args[3...].allSatisfy { $0 == 0 })
                writes.append(args[2])
                if args[2] == 0x33 && rejectRaw { throw LinkError.rejected(2) }
                if args[2] & 2 != 0 { state = (state & ~1) | (args[2] & 1) }
                if !ignoreRaw && args[2] & 0x20 != 0 { state = (state & ~0x10) | (args[2] & 0x10) }
                return args
            default: throw LinkError.unsupported
            }
        }
    }

    private static func controlReporting() throws {
        for mode in 0..<6 {
            let fake = FakeReports()
            fake.rawSupport = mode != 1
            fake.ignoreRaw = mode == 2
            fake.rejectRaw = mode == 3
            var capture = ButtonCapture(key: mode == 4 ? 0x1a0 : 0xc3)
            try capture.acquire(wantsXY: mode != 5, fake.call)
            precondition(capture.usesXY == (mode == 0))
            precondition(fake.state == (mode == 0 ? 0x11 : 1))
            try capture.release(fake.call)
            precondition(fake.state == 0)
            if mode == 0 { precondition(fake.writes == [0x33, 0x22]) }
            if [1,4,5].contains(mode) { precondition(fake.writes == [3, 2]) }
        }
        for state: UInt8 in [1,4,0x10,0x40,0x55] {
            let fake = FakeReports()
            fake.state = state
            var capture = ButtonCapture(key: 0xc3)
            do { try capture.acquire(wantsXY: true, fake.call); preconditionFailure() } catch {}
            try capture.release(fake.call)
            precondition(fake.writes.isEmpty && fake.state == state)
        }
        print("PASS HID++ temporary raw capture, readback, rollback, occupied and fallback controls")
    }

    private static func gestures() {
        var settings = Settings()
        settings.buttons = [0xc3: .overview, 0x1a0: .copy, 0xc4: .overview]
        let normal = SpecialPlan(settings, posting: true, desktops: true)
        let limited = SpecialPlan(settings, posting: false, desktops: true)
        precondition(normal.wantsXY && !limited.wantsXY && limited.actions == [0xc3: .overview, 0xc4: .overview])
        precondition(!SpecialPlan(settings, posting: true, desktops: false).wantsXY)
        settings.buttons[0xc3] = .copy
        let changed = SpecialPlan(settings, posting: true, desktops: true)
        precondition(normal != changed && normal.actions.keys == changed.actions.keys && !changed.wantsXY)

        func packet(_ type: UInt8, _ a: Int = 0, _ b: Int = 0) -> [UInt8] {
            func pair(_ n: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: n >> 8),UInt8(truncatingIfNeeded: n)] }
            let payload = pair(a) + pair(b)
            return [0x11, 0xff, 9, type] + payload + [UInt8](repeating: 0, count: 12)
        }
        let down = packet(0, 0xc3), up = packet(0)
        var router = SpecialRouter(index: 9, actions: normal.actions, usesXY: true)
        func feed(_ data: [UInt8], _ time: Double = 0, _ dpi: Int = 1000) -> [SpecialOutput] {
            router.receive(data, now: time, dpi: dpi)
        }
        precondition(feed(packet(0x10, -100, 0)).isEmpty)
        precondition(feed(down) == [.pressed(0xc3)] && feed(down).isEmpty)
        precondition(feed(packet(0x10, 4, -2)).isEmpty)
        precondition(feed(up, 0.2) == [.perform(.overview)] && feed(up, 0.3).isEmpty)
        for (dir, action) in [(-1, Action.left), (1, .right)] {
            precondition(feed(down) == [.pressed(0xc3)])
            precondition(feed(packet(0, 0x1a0, 0xc3)) == [.pressed(0x1a0), .perform(.copy)])
            precondition(feed(packet(0, 0xc3, 0x1a0)).isEmpty)
            precondition(feed(packet(0x10, dir * 55, 9)).isEmpty)
            precondition(feed(packet(0x10, dir * 45, -1)) == [.perform(action)])
            precondition(feed(packet(0x10, -dir * 200, 1)).isEmpty && feed(up).isEmpty)
        }
        for (x,y) in [(0,220),(105,119),(8000,0),(-90,0)] {
            _ = feed(down)
            precondition(feed(packet(0x10, x, y), 0.1).isEmpty && feed(up, 0.2).isEmpty)
        }
        _ = feed(down)
        precondition(feed(packet(0x10, -175, 0), 0.004).isEmpty && feed(up, 0.12) == [.perform(.overview)])
        _ = feed(down)
        precondition(feed(packet(0x10, -81, 592), 0.003).isEmpty)
        precondition(feed(packet(0x10, 110, 0), 0.1) == [.perform(.right)] && feed(up, 0.2).isEmpty)
        _ = feed(down)
        precondition(feed(packet(0x10, 201, 0), 6).isEmpty && feed(up, 7).isEmpty)
        _ = feed(down, 0, 8000)
        precondition(feed(packet(0x10, 500, 0)).isEmpty && feed(packet(0x10, 300, 0)) == [.perform(.right)])
        precondition(feed(up).isEmpty)
        var wrong = down
        wrong[2] = 8
        precondition(feed(wrong).isEmpty && feed(Array(down.dropLast())).isEmpty && feed(packet(1, 0xc3)).isEmpty)
        precondition(feed(packet(0, 0xc4)) == [.pressed(0xc4), .perform(.overview)] && feed(up).isEmpty)
        _ = feed(down)
        router = SpecialRouter(index: 9, actions: normal.actions, usesXY: false)
        precondition(feed(up).isEmpty && feed(down) == [.pressed(0xc3),.perform(.overview)])
        precondition(feed(packet(0x10, -100, 0)).isEmpty && feed(up).isEmpty)
        print("PASS tap vs swipe, direction lock, DPI, jitter, timeout, cancellation, mixed buttons, source isolation")
    }

    private static func shortcuts() {
        let defaults = DesktopShortcuts()
        for (action, code) in [(Action.left, 123), (.right, 124), (.overview, 126)] {
            let sequence = defaults.strokes(action, held: [])
            precondition(sequence.map { Int($0.code) } == [59, code, code, 59])
            precondition(sequence.map { $0.down } == [true, true, false, false])
            precondition(sequence[1].flags == [.control, .numericPad, .fn])
            precondition(sequence.last?.flags == [])
            precondition(defaults.strokes(action, held: .control).count == 2)
            precondition(defaults.strokes(action, held: .command).isEmpty)
        }
        let appWindows = defaults.strokes(.appWindows, held: [])
        precondition(appWindows.map { $0.code } == [59, 125, 125, 59])
        precondition(defaults.strokes(.showDesktop, held: []).map { $0.code } == [103, 103])
        precondition(defaults.strokes(.showDesktop, held: []).allSatisfy { $0.flags == .fn })
        let disabled = DesktopShortcuts(["79": ["enabled": false], "81": ["enabled": true, "value": ["type":"unknown"]]])
        precondition(!disabled.canSwitch && disabled.strokes(.left, held: []).isEmpty)
        let remap = DesktopShortcuts(["79": ["enabled": true, "value": [
            "type": "standard", "parameters": [65535, 38, 786432]
        ]]])
        precondition(remap.strokes(.left, held: []).map { $0.code } == [59, 58, 38, 38, 58, 59])
        precondition(Action.copy.needsKeyboard && !Action.overview.needsKeyboard && !Action.off.needsKeyboard)
        let wider = DesktopShortcuts(["33": ["enabled": false], "36": [
            "enabled": true, "value": ["type": "standard", "parameters": [65535, 38, 1048576]]]])
        precondition(wider.strokes(.appWindows, held: []).isEmpty)
        precondition(wider.strokes(.showDesktop, held: []).map { $0.code } == [55, 38, 38, 55])
        precondition(Action.appWindows.needsKeyboard && Action.showDesktop.usesDesktopShortcut)
        print("PASS desktop shortcuts: default, remapped and disabled, held modifiers, App Exposé / Show Desktop")
    }
}
