import Foundation

enum OfflinePreferencesTests {
    static func run() throws {
        let suiteA = "test.offline." + UUID().uuidString
        let suiteB = "test.offline." + UUID().uuidString
        let a = UserDefaults(suiteName: suiteA)!
        let b = UserDefaults(suiteName: suiteB)!
        defer {
            a.removePersistentDomain(forName: suiteA)
            b.removePersistentDomain(forName: suiteB)
        }

        var edits = Settings()
        edits.restoreDPI = false
        edits.saveVibration(40, for: "old")
        edits.queueDPI(1250)
        edits.queueStrength(0)
        edits.queueDPI(8123)
        edits.queueStrength(101)
        a.set(try JSONEncoder().encode(edits), forKey: Settings.key)
        var restored = try JSONDecoder().decode(Settings.self, from: UserDefaults(suiteName: suiteA)!.data(forKey: Settings.key)!)
        precondition(restored == edits && b.data(forKey: Settings.key) == nil)
        restored.confirmDevice(dpi: 1000, strength: 60, device: "new")
        precondition(restored.pendingDPI == 1250 && restored.pendingStrength == 0)
        restored.confirmDevice(dpi: 1250, strength: nil, device: "new")
        precondition(restored.pendingDPI == nil && restored.pendingStrength == 0)
        precondition(restored.targetDPI == 1250 && restored.restorationDPI == nil)
        restored.confirmDevice(dpi: 1250, strength: 0, device: "new")
        precondition(restored.savedVibration(for: "new") == 0 && restored.pendingStrength == nil)
        precondition(restored.savedVibration(for: "old") == 40)
        AppPreferencesReset.apply(a)
        precondition(a.data(forKey: Settings.key) == nil)
        print("PASS offline DPI and strength: restart, partial verification, zero, opt-out, reset and account isolation")

        let plan = PendingMagSpeed(mode: .automatic, threshold: 26, force: 63)
        precondition(plan.valid)
        PendingMagSpeed.save(plan, a)
        PendingMagSpeed.save(.init(mode: .freeSpin), b)
        let reopened = UserDefaults(suiteName: suiteA)!
        precondition(PendingMagSpeed.load(reopened) == plan && PendingMagSpeed.load(b)?.mode == .freeSpin)
        for draft in [
            PendingMagSpeed(mode: .automatic, threshold: 0),
            PendingMagSpeed(mode: .automatic, threshold: 255),
            PendingMagSpeed(mode: .freeSpin, threshold: 12),
            PendingMagSpeed(mode: .freeSpin, force: 5),
            PendingMagSpeed(mode: .ratchet, force: 120)
        ] { precondition(!draft.valid) }

        let initial: [UInt8] = [1, 21, 44]
        let support: [UInt8] = [1, 16, 50, 90]
        var reads = 0
        do {
            _ = try MagSpeedWire.applyPending(plan) { fn, _ in
                if fn == 0 { return support }
                if fn == 2 { throw LinkError.timeout }
                return initial
            }
            preconditionFailure("accepted an unanswered write")
        } catch LinkError.timeout {}
        precondition(PendingMagSpeed.load(a) == plan)
        let applied = try MagSpeedWire.applyPending(plan) { fn, bytes in
            if fn == 0 { return support }
            if fn == 2 { precondition(bytes == [2, 26, 63]); return [] }
            reads += 1
            return reads == 1 ? initial : [2, 26, 63]
        }
        precondition(applied.mode == .automatic && applied.threshold == 26 && applied.force == 63)
        let noop = try MagSpeedWire.applyPending(plan) { fn, _ in
            precondition(fn != 2)
            return fn == 0 ? support : [2, 26, 63]
        }
        precondition(noop == applied)
        _ = try MagSpeedWire.applyPending(.init(mode: .ratchet)) { fn, bytes in
            if fn == 0 { return support }
            if fn == 2 { precondition(bytes == [2, 255, 0]); reads = 0; return [] }
            return reads == 0 ? [2, 255, 44] : initial
        }
        do {
            _ = try MagSpeedWire.applyPending(plan) { fn, _ in
                precondition(fn != 2)
                return fn == 0 ? [0, 16, 0, 0] : initial
            }
            preconditionFailure("accepted unsupported force")
        } catch MagSpeedError.invalid {}
        var schedule = WheelSyncSchedule()
        precondition(schedule.due == nil)
        schedule.trigger(at: 100)
        precondition(schedule.due == 100.6)
        schedule.started()
        schedule.failed(at: 101)
        precondition(schedule.due == 106)
        schedule.started()
        schedule.failed(at: 106)
        precondition(schedule.due == 121)
        schedule.started()
        schedule.failed(at: 121)
        precondition(schedule.due == nil)
        schedule.trigger(at: 200)
        schedule.stop()
        precondition(schedule.due == nil)
        print("PASS offline MagSpeed: separate accounts, persistence, fresh capabilities, readback, retries and cancellation")

        var changed = Settings()
        changed.speedY = 3.5
        changed.targetDPI = 1200
        a.set(try JSONEncoder().encode(changed), forKey: Settings.key)
        b.set(try JSONEncoder().encode(changed), forKey: Settings.key)
        Presentation.setMenuVisible(false, in: a)
        a.set(true, forKey: "migration.v5")
        a.set(true, forKey: "setup.finished.v2")
        a.set("salt", forKey: "finish.salt")
        let finishKey = "finish." + Data(repeating: 3, count: 32).base64EncodedString()
        Finish.graphite.remember(key: finishKey, variant: 2, defaults: a)
        a.set("keep", forKey: "unrelated")
        AppPreferencesReset.apply(a)
        precondition(a.object(forKey: Settings.key) == nil && Presentation.menuVisible(a))
        precondition(PendingMagSpeed.load(a) == nil && PendingMagSpeed.load(b)?.mode == .freeSpin)
        precondition(a.object(forKey: finishKey) == nil && a.object(forKey: "b042.variant.2") == nil)
        precondition(a.bool(forKey: "migration.v5") && a.bool(forKey: "setup.finished.v2"))
        precondition(a.string(forKey: "finish.salt") == "salt" && a.string(forKey: "unrelated") == "keep")
        precondition(b.object(forKey: Settings.key) != nil)
        print("PASS reset defaults: current account only, no queued write, no damage to onboarding or identity")
    }
}
