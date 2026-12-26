import Foundation

// Firmware-only switches send HID++ notifications instead of CG mouse events.
// The Link and its run loop live on one thread for the entire diversion.
final class Special {
    private let queue = DispatchQueue(label: "local.mx.buttons", qos: .userInitiated)
    private var thread: Thread?
    private var signal: StopSignal?
    private var plan = SpecialPlan()
    private var registry: UInt64?
    private var session = 0
    private var retry = RetrySchedule()
    private var partialFailure = false
    var nextRetry: TimeInterval? { retry.due }
    var reschedule: (() -> Void)?
    private let calibration = NSLock()
    private var dpi = 1000
    var output: ((SpecialOutput) -> Void)?
    var standardCapture: ((Set<Int>) -> Void)?
    var mode: ((GestureMode) -> Void)?
    var error: ((String) -> Void)?

    func calibrate(_ value: Int?) {
        calibration.withLock { dpi = value ?? 1000 }
    }

    // Main-thread state only. Don't deliver a stale button release or error
    // after a disconnect, sleep, permission change, rebind or shutdown.
    private func emit(_ revision: Int, _ body: @escaping (Special) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.session == revision else { return }
            body(self)
        }
    }

    func retryFailedControls(on mouse: Mouse?) {
        guard let mouse, registry == mouse.registryID, !plan.actions.isEmpty,
              partialFailure || retry.due != nil else { return }
        update(mouse, plan, force: true)
    }

    func update(_ mouse: Mouse?, _ wanted: SpecialPlan, force: Bool = false) {
        let changed = force || registry != mouse?.registryID || wanted != plan
        let due = retry.due.map { ProcessInfo.processInfo.systemUptime >= $0 } ?? false
        guard changed || (thread == nil && due) else { return }
        if changed { retry.reset() } else { retry.started() }
        partialFailure = false
        registry = mouse?.registryID
        plan = wanted
        session += 1
        let revision = session
        thread?.cancel()
        signal?.cancel()
        thread = nil
        signal = nil
        standardCapture?([])
        let overview = wanted.actions[SpecialPlan.gesture] == .overview
        mode?(mouse != nil && overview ? .connecting : .inactive)
        guard let mouse, !wanted.actions.isEmpty else { return }
        let complete = DispatchSemaphore(value: 0)
        let cancelled = StopSignal()
        signal = cancelled
        let job = Thread { [weak self] in
            defer { complete.signal() }
            guard let self else { return }
            guard !cancelled.isCancelled else { return }
            do { try self.listen(mouse, wanted, revision: revision, stop: cancelled) }
            catch {
                if !Thread.current.isCancelled {
                    self.emit(revision) { owner in
                        owner.thread = nil
                        owner.signal = nil
                        owner.retry.failed(at: ProcessInfo.processInfo.systemUptime)
                        owner.standardCapture?([])
                        if overview { owner.mode?(.unavailable) }
                        owner.error?(error.localizedDescription)
                        owner.reschedule?()
                    }
                }
            }
        }
        thread = job
        queue.async {
            guard !job.isCancelled else { return }
            job.start()
            complete.wait()
        }
    }

    func shutdown() {
        session += 1
        thread?.cancel()
        signal?.cancel()
        queue.sync {}
    }

    private func listen(_ mouse: Mouse, _ wanted: SpecialPlan, revision: Int, stop: StopSignal) throws {
        let link = try Link(mouse, channel: .buttons)
        let index = try link.feature(0x1b04)
        let release: ButtonCapture.Request = { try link.request(index, $0, $1) }
        // Stop acquiring controls as soon as this session goes inactive.
        // Owned diversions still need to be released during cancellation.
        let request: ButtonCapture.Request = { fn, bytes in
            guard !stop.isCancelled else { throw LinkError.absent }
            return try release(fn, bytes)
        }
        var owned = [ButtonCapture]()
        defer {
            link.onPacket = nil
            for capture in owned.reversed() { try? capture.release(release) }
        }
        var active = [Int: Action]()
        var raw = false
        for key in wanted.actions.keys.sorted() {
            if stop.isCancelled { return }
            var capture = ButtonCapture(key: key)
            do {
                try capture.acquire(wantsXY: wanted.wantsXY, request)
                owned.append(capture)
                active[key] = wanted.actions[key]
                if capture.usesXY { raw = true }
            } catch {
                // A failed control must not take working buttons down with it.
                try? capture.release(release)
                if let title = Feedback.special[key]?.rawValue {
                    emit(revision) { $0.error?("\(title): \(error.localizedDescription)") }
                }
            }
        }
        guard !stop.isCancelled else { return }
        // An unsupported standard CID is not itself a device failure.
        // Leave those buttons in CoreGraphics rather than retrying forever.
        let fallbackOnly = wanted.actions.keys.allSatisfy { SpecialPlan.standardButtons[$0] != nil }
        if active.isEmpty && fallbackOnly {
            emit(revision) {
                $0.thread = nil
                $0.signal = nil
                $0.partialFailure = true
            }
            return
        }
        guard !active.isEmpty else { throw LinkError.unsupported }
        let standard = Set(active.keys.compactMap { SpecialPlan.standardButtons[$0] })
        emit(revision) { $0.standardCapture?(standard) }
        if active.count < wanted.actions.count {
            emit(revision) { $0.partialFailure = true }
        }
        if wanted.actions[SpecialPlan.gesture] == .overview {
            let state: GestureMode = active[SpecialPlan.gesture] == nil ? .unavailable : (raw ? .active : .clickOnly)
            emit(revision) { $0.mode?(state) }
        }
        var router = SpecialRouter(index: index, actions: active, usesXY: raw)
        let loop = CFRunLoopGetCurrent()
        var settlingTimer: CFRunLoopTimer?
        defer {
            if let settlingTimer { CFRunLoopTimerInvalidate(settlingTimer) }
            settlingTimer = nil
        }

        func emitChanges(_ changes: [SpecialOutput]) {
            guard !changes.isEmpty, !stop.isCancelled else { return }
            emit(revision) { owner in
                for event in changes { owner.output?(event) }
            }
        }

        func armSettlingTimer() {
            if router.deadline == nil {
                if let settlingTimer { CFRunLoopTimerInvalidate(settlingTimer) }
                settlingTimer = nil
                return
            }
            guard settlingTimer == nil, !stop.isCancelled, let deadline = router.deadline else { return }
            // One nonrepeating timer on the HID thread. New packets update
            // the reducer's deadline, not the timer, until it next fires.
            let delay = max(0.001, deadline - ProcessInfo.processInfo.systemUptime)
            settlingTimer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay,
                                                            0, 0, 0) { _ in
                settlingTimer = nil
                guard !stop.isCancelled else { return }
                emitChanges(router.flush(now: ProcessInfo.processInfo.systemUptime))
                armSettlingTimer()
            }
            if let settlingTimer { CFRunLoopAddTimer(loop, settlingTimer, .commonModes) }
        }

        link.onPacket = { [weak self] packet in
            guard let self, !Thread.current.isCancelled, !stop.isCancelled else { return }
            let dpi = self.calibration.withLock { self.dpi }
            emitChanges(router.receive(packet, now: ProcessInfo.processInfo.systemUptime, dpi: dpi))
            armSettlingTimer()
        }
        // Queue the stop into the loop rather than stopping before it starts.
        stop.waitOnCurrentRunLoop()
        if !stop.isCancelled { throw LinkError.absent }

    }
}
