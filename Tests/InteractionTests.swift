import Foundation

// Offline fixtures only. No IOHIDDevice, CG event tap, keyboard posting,
// application launch, real preferences or mouse are required by these tests.
enum InteractionTests {
    static func run() throws {
        continuousScroll()
        try choicesAndLabels()
        try levelsAndCustomShortcuts()
        try controlReporting()
        gestures()
        shortcuts()
        sideButtons()
        shortcutRecording()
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

    private static func levelsAndCustomShortcuts() throws {
        var settings = Settings()
        for event in [Feedback.left, .right, .panel, .missionSwipe] {
            precondition(settings.clickLevel(event) == .light && settings.playableWave(event, supported: [4]) == 4)
        }
        for event in [Feedback.middle, .vertical, .horizontal, .mode, .hold] {
            precondition(settings.waveID(event) == -1)
        }
        precondition(!HoldMotion(x: 0, y: 0).isDrag(x: 3, y: 4))
        precondition(HoldMotion(x: 100, y: 100).isDrag(x: 100, y: 106))
        precondition(settings.holdDelay == 200)
        settings.holdMilliseconds = 99_999
        precondition(settings.holdDelay == 1000)
        settings.holdMilliseconds = -100
        precondition(settings.holdDelay == 50)
        precondition(settings.swipeDestination(.left) == .left && settings.swipeDestination(.right) == .right)
        settings.invertedGestures = true
        precondition(settings.swipeDestination(.left) == .right && settings.swipeDestination(.right) == .left)
        precondition(settings.swipeDestination(.overview) == .overview)
        settings.selectClickWave(17, for: .panel)
        precondition(settings.clickLevel(.panel) == .other && settings.playableWave(.panel, supported: [17]) == 17)
        settings.setClickLevel(.firm, for: .panel)
        precondition(settings.playableWave(.panel, supported: [0]) == 0)
        settings.setClickLevel(.other, for: .panel)
        precondition(settings.waveID(.panel) == 17 && settings.playableWave(.panel, supported: [4]) == nil)
        settings.setClickLevel(.other, for: .middle)
        precondition(settings.waveID(.middle) == -1)
        settings.setClickLevel(.light, for: .left)
        settings.setClickLevel(.firm, for: .right)
        precondition(settings.playableWave(.left, supported: [27, 0]) == 27)
        precondition(settings.playableWave(.right, supported: [27, 0]) == 0)
        precondition(settings.playableWave(.left, supported: [2]) == nil)
        precondition(settings.playableWave(.missionSwipe, supported: [4]) == 4)
        settings.setWave(-1, for: .missionSwipe)
        precondition(settings.playableWave(.missionSwipe, supported: nil) == nil)
        settings.setClickLevel(.off, for: .left)
        precondition(settings.waveFor(.left) == nil && settings.playableWave(.left, supported: [4]) == nil)
        let chord = CustomShortcut(code: 8, modifiers: KeyFlags([.command, .shift]).rawValue, label: "C")
        precondition(chord.isValid && chord.caption == "⇧⌘C")
        precondition(chord.strokes(held: []).map { $0.code } == [56, 55, 8, 8, 55, 56])
        precondition(chord.strokes(held: .option).isEmpty)
        precondition(!CustomShortcut(code: 55, modifiers: KeyFlags.command.rawValue, label: "⌘").isValid)
        precondition(CustomShortcut(code: 8, modifiers: 0, label: "C").isValid)
        precondition(CustomShortcut(code: 122, modifiers: 0, label: "F1").isValid)
        settings.setCustomShortcut(chord, for: 0xc3)
        settings.setCustomShortcut(chord, for: 3)
        precondition(settings.action(3) == .customShortcut && Part.back.mapTitle(settings) == "⇧⌘C")
        precondition(SpecialPlan(settings, posting: false, desktops: true).actions.isEmpty)
        let plan = SpecialPlan(settings, posting: true, desktops: true)
        var router = SpecialRouter(index: 9, actions: plan.actions, usesXY: false)
        let packet: [UInt8] = [0x11, 0xff, 9, 0, 0, 0xc3] + Array(repeating: 0, count: 14)
        precondition(router.receive(packet, now: 1, dpi: 1000) == [.pressed(0xc3), .custom(0xc3)])
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(Settings.self, from: data)
        precondition(decoded == settings && decoded.customShortcut(for: 3) == chord)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition((json["buttons"] as? [String: String])?["3"] == nil)
        precondition((json["clickLevels"] as? [String: Int])?["Панель большого пальца"] == nil)
        precondition((json["patterns"] as? [String: Int])?["Панель большого пальца"] == 17)
        settings.assign(.original, to: 3)
        precondition(settings.customShortcut(for: 3) == nil)
        print("PASS independent click levels, waveform fallback, gesture pulse, custom wave memory, hold motion, swipe reversal, shortcut dispatch and persistence")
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
        func xy(_ x: Int, _ y: Int, _ time: Double) -> [SpecialOutput] {
            feed(packet(0x10, x, y), time)
        }
        func fresh() {
            router = SpecialRouter(index: 9, actions: normal.actions, usesXY: true)
            precondition(feed(down) == [.pressed(0xc3)] && feed(down).isEmpty)
        }

        precondition(xy(-100, 0, 0).isEmpty && router.deadline == nil)
        fresh()
        precondition(xy(4, -2, 0.02).isEmpty)
        precondition(feed(up, 0.2) == [.perform(.overview)] && feed(up, 0.3).isEmpty && router.deadline == nil)

        for (dir, action) in [(-1, Action.left), (1, .right)] {
            fresh()
            precondition(feed(packet(0, 0x1a0, 0xc3)) == [.pressed(0x1a0), .perform(.copy)])
            precondition(feed(packet(0, 0xc3, 0x1a0)).isEmpty)
            precondition(xy(dir * 55, 9, 0.02).isEmpty)
            precondition(xy(dir * 55, -1, 0.04).isEmpty)
            precondition(router.flush(now: 0.13).isEmpty && router.deadline != nil)
            precondition(router.flush(now: 0.15) == [.swipe(action)])
            precondition(router.flush(now: 0.16).isEmpty && feed(up, 0.17).isEmpty && router.deadline == nil)
        }

        // Reproduces the user's counter-movement, even if it crossed the
        // old trigger threshold and even if net displacement points right.
        for preparation in [20, 98, 130] {
            fresh()
            precondition(xy(preparation, 3, 0.02).isEmpty)
            precondition(xy(-42, 5, 0.05).isEmpty && xy(-75, -9, 0.08).isEmpty)
            precondition(router.flush(now: 0.18).isEmpty)
            precondition(router.flush(now: 0.19) == [.swipe(.left)])
            precondition(feed(up, 0.2).isEmpty)
        }
        // Ignore small recoil, but do not switch when a large reversal
        // stops short of being a deliberate stroke in the other direction.
        fresh()
        precondition(xy(125, 0, 0.025).isEmpty && xy(-10, 2, 0.045).isEmpty)
        precondition(feed(up, 0.05) == [.swipe(.right)])
        fresh()
        precondition(xy(125, 0, 0.025).isEmpty && xy(-40, 0, 0.045).isEmpty)
        precondition(feed(up, 0.05).isEmpty)

        for (x,y) in [(0,220),(120,130),(-105,105),(105,160),(8000,0),(-90,0)] {
            fresh()
            precondition(xy(x, y, 0.1).isEmpty && feed(up, 0.2).isEmpty && router.deadline == nil)
        }
        fresh()
        precondition(xy(-175, 0, 0.004).isEmpty && feed(up, 0.12) == [.perform(.overview)])
        fresh()
        precondition(xy(-81, 592, 0.003).isEmpty && xy(110, 0, 0.10).isEmpty)
        precondition(feed(up, 0.12) == [.swipe(.right)])

        fresh()
        for i in 0..<4 {
            let at = 0.04 + Double(i) * 0.47
            let dir = i == 2 ? -1 : 1
            precondition(xy(dir * 60, 36, at).isEmpty)
            precondition(xy(dir * 46, 49, at + 0.02).isEmpty)
            precondition(xy(1, 1, at + 0.09).isEmpty)
            precondition(router.flush(now: at + 0.12).isEmpty)
            precondition(router.flush(now: at + 0.13) == [.swipe(dir < 0 ? .left : .right)])
            precondition(router.flush(now: at + 0.14).isEmpty)
        }
        precondition(feed(up, 2).isEmpty)
        fresh()
        for i in 0..<57 { precondition(xy(-2, 0, 0.02 + Double(i) * 0.004).isEmpty) }
        precondition(router.flush(now: 0.36) == [.swipe(.left)] && feed(up, 0.38).isEmpty)
        fresh()
        precondition(xy(120, 0, 6).isEmpty && router.flush(now: 6.11) == [.swipe(.right)])
        precondition(xy(-150, 0, 6.15).isEmpty && feed(up, 6.2).isEmpty)

        _ = feed(down, 7, 8000)
        precondition(xy(500, 0, 7.03).isEmpty && xy(300, 0, 7.07).isEmpty)
        precondition(feed(up, 7.08) == [.swipe(.right)])
        var wrong = down
        wrong[2] = 8
        precondition(feed(wrong).isEmpty && feed(Array(down.dropLast())).isEmpty && feed(packet(1, 0xc3)).isEmpty)
        precondition(feed(packet(0, 0xc4)) == [.pressed(0xc4), .perform(.overview)] && feed(up).isEmpty)
        fresh()
        _ = xy(210, 0, 0.02)
        router = SpecialRouter(index: 9, actions: normal.actions, usesXY: false)
        precondition(router.flush(now: 1).isEmpty)
        precondition(feed(up).isEmpty && feed(down) == [.pressed(0xc3), .perform(.overview)])
        precondition(xy(-100, 0, 0.02).isEmpty && feed(up, 0.2).isEmpty)
        print("PASS settled swipes: opposite wind-up, release, quiet timer, repeat, cooldown, jitter and cancellation")
    }

    private static func sideButtons() {
        var settings = Settings()
        settings.assign(.copy, to: 3)
        settings.assign(.paste, to: 4)
        let plan = SpecialPlan(settings, posting: true, desktops: false)
        precondition(plan.actions == [0x0053: .copy, 0x0056: .paste])
        precondition(SpecialPlan(settings, posting: false, desktops: false).actions.isEmpty)
        var route = SpecialRouter(index: 9, actions: plan.actions, usesXY: false)
        func packet(_ cid: UInt8) -> [UInt8] { [0x11, 0xff, 9, 0, 0, cid] + Array(repeating: 0, count: 14) }
        precondition(route.receive(packet(0x53), now: 1, dpi: 1000) == [.pressed(0x53), .perform(.copy)])
        precondition(route.receive(packet(0x53), now: 1.1, dpi: 1000).isEmpty)
        _ = route.receive(packet(0), now: 1.2, dpi: 1000)
        precondition(route.receive(packet(0x56), now: 1.3, dpi: 1000) == [.pressed(0x56), .perform(.paste)])
        let access = PermissionAccess(monitoring: true, modifying: true, posting: true)
        precondition(InputDemand(settings: settings, access: access, connected: true, supports: nil).modifying)
        precondition(!InputDemand(settings: settings, access: access, connected: true, supports: nil,
                                  firmwareButtons: [3, 4]).modifying)
        let copy = Action.copy.keyboardKey!
        let strokes = DesktopShortcuts.strokes(copy, held: [])
        precondition(strokes.map(\.code) == [55, 8, 8, 55])
        precondition(strokes.map(\.down) == [true, true, false, false])
        precondition(strokes[1].flags == .command && strokes.last?.flags == [])
        precondition(DesktopShortcuts.strokes(copy, held: .command).map(\.code) == [8, 8])
        precondition(DesktopShortcuts.strokes(copy, held: .shift).isEmpty)
        precondition(Action.paste.keyboardKey?.code == 9)
        settings.setCustomShortcut(.init(code: 8, modifiers: KeyFlags.command.rawValue, label: "C"), for: 3)
        precondition(SpecialPlan(settings, posting: true, desktops: false).actions[0x53] == .customShortcut)
        settings.assign(.original, to: 3)
        precondition(SpecialPlan(settings, posting: true, desktops: false).actions[0x53] == nil)
        print("PASS back/forward firmware controls, CoreGraphics fallback, complete copy/paste chord and no repeat")
    }

    private static func shortcutRecording() {
        let saved = CustomShortcut(code: 8, modifiers: KeyFlags.command.rawValue, label: "C")
        var draft = ShortcutDraft(existing: saved)
        precondition(draft.candidate == saved && draft.savable == nil)
        precondition(draft.receive(code: 48, modifiers: 0, label: "Tab") == .passThrough)
        precondition(draft.receive(code: 53, modifiers: 0, label: "Esc") == .passThrough)
        precondition(draft.receive(code: 55, modifiers: KeyFlags.command.rawValue, label: "⌘") == .consumed)
        precondition(draft.invalid && draft.candidate == saved)
        precondition(draft.receive(code: 6, modifiers: 0, label: "Z", repeated: true) == .consumed)
        precondition(draft.listening && draft.savable == nil)
        precondition(draft.receive(code: 6, modifiers: KeyFlags.shift.rawValue, label: "Z") == .consumed)
        precondition(draft.savable?.caption == "⇧Z" && !draft.listening)
        precondition(draft.receive(code: 0, modifiers: 0, label: "A") == .passThrough)
        precondition(draft.savable?.caption == "⇧Z")
        draft.recordAgain()
        draft.choose(.tab)
        precondition(draft.savable?.code == 48 && draft.savable?.strokes(held: []).map(\.code) == [48, 48])
        draft.recordAgain()
        draft.choose(.escape)
        precondition(draft.savable?.caption == "Esc")
        draft.recordAgain()
        let complex = KeyFlags([.command, .control, .option, .shift])
        precondition(draft.receive(code: 8, modifiers: complex.rawValue, label: "С") == .consumed)
        precondition(draft.savable?.caption == "⌃⌥⇧⌘С")
        precondition(draft.savable?.strokes(held: []).map(\.down) == [true,true,true,true,true,false,false,false,false,false])
        var plain = ShortcutDraft(existing: nil)
        precondition(plain.receive(code: 36, modifiers: 0, label: "↩") == .consumed)
        precondition(plain.savable?.caption == "↩")
        precondition(!CustomShortcut(code: 127, modifiers: 0, label: "Power").isValid)
        precondition(!CustomShortcut(code: 8, modifiers: 0, label: "\u{F700}").isValid)
        print("PASS shortcut recorder: edit preserves current, single and multi-key, reserved navigation, repeats and explicit save")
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
