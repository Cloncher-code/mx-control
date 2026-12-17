import Foundation

enum RuntimeTests {
    static func run() {
        idleSchedule()
        batteryVisibility()
        inputCoverage()
        retriesAndRestoration()
        presentation()
        waitCancellation()
    }

    private static func idleSchedule() {
        func count(seconds: TimeInterval, watched: Bool, open: Bool) -> (scans: Int, health: Int) {
            var service = Maintenance()
            service.begin(at: 0, watching: watched)
            service.settings(open, at: 0)
            var scans = 1, health = 1 // controller's initial refresh
            while let next = service.nextCheck, next <= seconds {
                let work = service.check(at: next)
                if work.contains(.scan) { scans += 1 }
                if work.contains(.health) { health += 1 }
                precondition(service.nextCheck! > next)
            }
            return (scans, health)
        }
        let watched = count(seconds: 600, watched: true, open: false)
        let unsupported = count(seconds: 600, watched: false, open: false)
        let open = count(seconds: 600, watched: true, open: true)
        precondition(watched.scans == 6 && watched.health == 31)
        precondition(unsupported.scans == 51 && unsupported.health == 51)
        precondition(open.scans == 6 && open.health == 201)
        let baseline = Array(stride(from: 0, through: 600, by: 3)).count
        precondition(baseline == 201)
        print("PASS 10 min idle plan: scans \(baseline) baseline vs \(watched.scans) watched / \(unsupported.scans) fallback; \(watched.health) watched health checks incl. startup (not CPU/RAM)")

        var service = Maintenance()
        service.begin(at: 1000, watching: true)
        for milliseconds in 0..<150 { service.topologyChanged(at: 1000 + Double(milliseconds)/1000) }
        precondition(service.nextCheck == 1000.15)
        precondition(service.check(at: 1000.14).isEmpty)
        precondition(service.check(at: 1000.15) == [.scan,.health])
        service.newDevice(at: 1000.15)
        precondition(service.check(at: 1001.15) == [.scan,.health])
        precondition(!service.check(at: 1002).contains(.scan))
        service.suspend()
        service.topologyChanged(at: 1002)
        precondition(service.nextCheck == nil && service.check(at: 2000).isEmpty)
        service.begin(at: 2000, watching: false)
        precondition(service.nextCheck == 2012)
        service.settings(true, at: 2001)
        precondition(service.nextCheck == 2004 && service.check(at: 2004) == .health)
        print("PASS IOKit hint plan: 150 signals coalesced, one settle pass, sleep/wake and permission heartbeat")
    }

    private static func batteryVisibility() {
        var life = Maintenance()
        life.begin(at: 0, watching: true)
        var poll = BatteryPoll()
        poll.update(registry: 17, canReadHID: true)
        var reads = 0
        let reading = BatteryReading(percent: 88, level: nil, charge: .charging, source: .unified)
        func tick(_ now: Double, force: Bool = false) {
            guard force || life.showsBattery, let token = poll.request(at: now, force: force) else { return }
            precondition(poll.isReadingCurrent)
            reads += 1
            _ = poll.complete(token, value: reading, now: now)
        }
        life.settings(true, at: 0)
        tick(0)
        for time in 1...60 { tick(Double(time)) }
        precondition(reads == 2 && poll.state == .ready(reading) && !poll.isReadingCurrent)
        life.settings(false, at: 61)
        for time in 62...600 { tick(Double(time)) }
        precondition(reads == 2 && poll.state == .ready(reading))
        life.menu(true)
        tick(601)
        precondition(reads == 3 && poll.state == .ready(reading))
        life.menu(false)
        tick(800)
        precondition(reads == 3)
        tick(800, force: true)
        precondition(reads == 4)
        poll.update(registry: nil, canReadHID: true)
        precondition(poll.state == .disconnected && poll.nextRead == nil)
        life.menu(true)
        tick(802)
        precondition(reads == 4)
        life.suspend()
        precondition(!life.showsBattery)
        print("PASS battery: zero periodic reads with both surfaces closed, immediate menu refresh, manual refresh and no old charge after disconnect")
    }

    private static func inputCoverage() {
        let grants = PermissionAccess(monitoring: true, modifying: true, posting: true)
        var settings = Settings()
        func demand(_ available: [UInt8]? = nil, access: PermissionAccess = grants, attached: Bool = true) -> InputDemand {
            InputDemand(settings: settings, access: access, connected: attached, supports: available)
        }
        precondition(demand().kinds == [.leftDown, .rightDown] && demand().wheels.isEmpty && !demand().appFeedback && !demand().spaceFeedback)
        settings.setClickLevel(.off, for: .left)
        settings.setClickLevel(.off, for: .right)
        precondition(demand().kinds.isEmpty)
        settings.setClickLevel(.firm, for: .left)
        precondition(demand().kinds == .leftDown && !demand().modifying)
        settings.setWave(3, for: .hold)
        precondition(demand([2]).kinds == .leftDown && demand([]).kinds.isEmpty)
        precondition(demand([2,3]).kinds == [.leftDown, .leftUp, .leftDrag, .rightDown, .rightUp, .rightDrag])
        settings.setWave(4, for: .vertical)
        settings.setWave(30, for: .horizontal)
        precondition(demand().wheels == [.vertical])
        precondition(demand([4,30]).wheels == [.vertical, .horizontal] && demand([30]).kinds == .scroll)
        settings.setWave(27, for: .app)
        settings.setWave(2, for: .space)
        precondition(demand().appFeedback && demand().spaceFeedback)
        settings.feedbackEnabled = false
        precondition(demand().kinds.isEmpty && demand().wheels.isEmpty && !demand().appFeedback && !demand().spaceFeedback)
        precondition(settings.waveID(.horizontal) == 30 && settings.waveID(.vertical) == 4)
        settings.buttons[4] = .forward
        precondition(demand().kinds == [.otherDown, .otherUp, .otherDrag] && demand().modifying)
        settings.reverseY = true
        precondition(demand().kinds == [.otherDown, .otherUp, .otherDrag, .scroll])
        precondition(demand(access: .none).kinds.isEmpty && demand(attached: false).kinds.isEmpty)
        let monitorOnly = PermissionAccess(monitoring: true, modifying: false, posting: false)
        settings.feedbackEnabled = true
        precondition(demand([30], access: monitorOnly).kinds == .scroll && !demand([30], access: monitorOnly).modifying)
        print("PASS unused taps/subscriptions absent; both axes, hold releases, capability changes, remap permissions")
    }

    private static func retriesAndRestoration() {
        var retry = RetrySchedule()
        for (i, delay) in [5,15,45,120,120].enumerated() {
            retry.failed(at: 200 * Double(i))
            precondition(retry.due == 200 * Double(i) + Double(delay))
            retry.started()
            precondition(retry.due == nil)
        }
        retry.reset()
        for i in 0...3 {
            retry.failed(at: 100 * Double(i), maxRetries: 3)
            precondition((retry.due == nil) == (i == 3))
            retry.started()
        }
        var settings = Settings()
        precondition(settings.restorationDPI == nil)
        settings.targetDPI = 3250
        precondition(settings.restorationDPI == 3250)
        settings.restoreDPI = false
        precondition(settings.restorationDPI == nil && settings.targetDPI == 3250)
        settings.restoreDPI = true
        precondition(settings.restorationDPI == 3250)
        settings.targetDPI = 3275
        precondition(settings.restorationDPI == nil)
        print("PASS retry deadlines and bounded read-only recovery, DPI restore opt-out and invalid saved values")
    }

    private static func presentation() {
        let domain = "test." + UUID().uuidString
        let store = UserDefaults(suiteName: domain)!
        defer { store.removePersistentDomain(forName: domain) }
        precondition(Presentation.menuVisible(store) && Presentation.staysRunningWithoutWindows)
        var shell = Presentation()
        precondition(shell.openSettings() == .create)
        precondition(shell.openSettings() == .focus)
        shell.closedSettings()
        Presentation.setMenuVisible(false, in: store)
        precondition(!Presentation.menuVisible(UserDefaults(suiteName: domain)!))
        precondition(shell.openSettings() == .create && shell.openSettings() == .focus) // reopen with no status item
        shell.closedSettings()
        precondition(Presentation.staysRunningWithoutWindows && !shell.settingsOpen)
        Presentation.setMenuVisible(true, in: store)
        precondition(Presentation.menuVisible(store) && shell.openSettings() == .create)
        print("PASS opt-in icon preference survives reload, close never means quit, reopen creates/focuses one Settings window (policy)")
    }

    private static func waitCancellation() {
        let early = StopSignal()
        early.cancel()
        precondition(!early.arm { preconditionFailure("cancelled waiter installed") })
        for interleave in 0..<100 {
            let signal = StopSignal()
            let staged = DispatchSemaphore(value: 0)
            let enter = DispatchSemaphore(value: 0)
            let finished = DispatchSemaphore(value: 0)
            let job = Thread {
                let keepAlive = Timer(timeInterval: 3600, repeats: false) { _ in }
                RunLoop.current.add(keepAlive, forMode: .default)
                // Interleave after the last isCancelled check on even
                // iterations; on odd iterations also let the loop start.
                signal.waitOnCurrentRunLoop {
                    staged.signal()
                    if interleave.isMultiple(of: 2) { enter.wait() }
                }
                keepAlive.invalidate()
                finished.signal()
            }
            job.start()
            precondition(staged.wait(timeout: .now() + 2) == .success)
            signal.cancel()
            signal.cancel()
            enter.signal()
            precondition(finished.wait(timeout: .now() + 2) == .success && !signal.isWaiting)
        }
        print("PASS real CFRunLoop: 100 asynchronous cancels, including stop queued before run (no periodic wake loop)")
    }
}
