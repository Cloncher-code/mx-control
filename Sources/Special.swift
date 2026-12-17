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
        let request: ButtonCapture.Request = { try link.request(index, $0, $1) }
        var owned = [ButtonCapture]()
        defer {
            link.onPacket = nil
            for capture in owned.reversed() { try? capture.release(request) }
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
                try? capture.release(request)
                if let title = Feedback.special[key]?.rawValue {
                    emit(revision) { $0.error?("\(title): \(error.localizedDescription)") }
                }
            }
        }
        guard !stop.isCancelled else { return }
        guard !active.isEmpty else { throw LinkError.unsupported }
        if active.count < wanted.actions.count {
            emit(revision) { $0.partialFailure = true }
        }
        if wanted.actions[SpecialPlan.gesture] == .overview {
            let state: GestureMode = active[SpecialPlan.gesture] == nil ? .unavailable : (raw ? .active : .clickOnly)
            emit(revision) { $0.mode?(state) }
        }
        var router = SpecialRouter(index: index, actions: active, usesXY: raw)
        link.onPacket = { [weak self] packet in
            guard let self, !Thread.current.isCancelled else { return }
            let dpi = self.calibration.withLock { self.dpi }
            let changes = router.receive(packet, now: ProcessInfo.processInfo.systemUptime, dpi: dpi)
            guard !changes.isEmpty else { return }
            self.emit(revision) { owner in
                for event in changes { owner.output?(event) }
            }
        }
        // Queue the stop into the loop rather than stopping before it starts.
        stop.waitOnCurrentRunLoop()
        if !stop.isCancelled { throw LinkError.absent }

    }
}
