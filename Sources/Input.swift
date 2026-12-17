import AppKit

final class Input {
    private struct PendingHold {
        let origin: HoldMotion
        let task: DispatchWorkItem
    }
    private var holds = [CGMouseButton.RawValue: PendingHold]()
    private func cancelHolds() {
        holds.values.forEach { $0.task.cancel() }
        holds.removeAll()
    }
    var settings = Settings() {
        didSet { if settings != oldValue { steps = [:]; cancelHolds() } }
    }
    var senders = Set<UInt64>()
    var firmwareButtons = Set<Int>()
    var buzz: ((Feedback) -> Void)?
    private var steps = [UInt32: Steps]()
    var desktop = DesktopShortcuts()
    var problem: ((String) -> Void)?
    // Optional CoreGraphics bridge. Some macOS versions omit the HID payload.
    private typealias CopyEvent = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
    private typealias Sender = @convention(c) (CFTypeRef) -> UInt64
    private let copyEvent = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventCopyIOHIDEvent").map { unsafeBitCast($0, to: CopyEvent.self) }
    private let sender = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOHIDEventGetSenderID").map { unsafeBitCast($0, to: Sender.self) }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var clicks = ClickCapture()
    private var deferredDemand: InputDemand?
    private var drainDeadline: DispatchWorkItem?
    var onDemandReconciled: (() -> Void)?
    var running: Bool { tap.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        cancelHolds()
        clicks = ClickCapture()
        steps.removeAll(keepingCapacity: true)
        drainDeadline?.cancel()
        drainDeadline = nil
        deferredDemand = nil
    }

    private(set) var passive = false
    private var coverage: InputDemand.Kind = []
    static func canModify() -> Bool {
        for location in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] {
            guard let port = CGEvent.tapCreate(tap:location, place:.headInsertEventTap, options:.defaultTap,
            eventsOfInterest:1 << CGEventType.otherMouseDown.rawValue, callback:{ _,_,event,_ in Unmanaged.passUnretained(event) },userInfo:nil) else { continue }
            CFMachPortInvalidate(port)
            return true
        }
        return false
    }

    func update(_ demand: InputDemand) {
        let kinds = demand.kinds
        let passive = !demand.modifying
        if !running || passive != self.passive || coverage != kinds {
            if running && clicks.hasSuppression && demand.canModifySource {
                // Keep the tap until it can consume the release for an
                // already-swallowed button-down. Timeout a lost origin tag.
                deferredDemand = demand
                if drainDeadline == nil {
                    let task = DispatchWorkItem { [weak self] in self?.flushDemand() }
                    drainDeadline = task
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: task)
                }
                return
            }
            replaceTap(for: demand)
        } else {
            drainDeadline?.cancel()
            drainDeadline = nil
            deferredDemand = nil
        }
    }

    private func flushDemand() {
        guard let demand = deferredDemand else { return }
        replaceTap(for: demand)
        onDemandReconciled?()
    }

    private func replaceTap(for demand: InputDemand) {
        stop()
        let kinds = demand.kinds
        guard !kinds.isEmpty else { return }
        let passive = !demand.modifying
        self.passive = passive
        coverage = kinds
        let kindsAndTypes: [(InputDemand.Kind, CGEventType)] = [
            (.leftDown, .leftMouseDown), (.leftUp, .leftMouseUp), (.rightDown, .rightMouseDown),
            (.rightUp, .rightMouseUp), (.otherDown, .otherMouseDown), (.otherUp, .otherMouseUp),
            (.otherDrag, .otherMouseDragged), (.scroll, .scrollWheel),
            (.leftDrag, .leftMouseDragged), (.rightDrag, .rightMouseDragged)
        ]
        let mask = kindsAndTypes.reduce(CGEventMask(0)) { collected, pair in
            kinds.contains(pair.0) ? collected | (1 << pair.1.rawValue) : collected
        }
        let callback: CGEventTapCallBack = { _,type,event,context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let input = Unmanaged<Input>.fromOpaque(context).takeUnretainedValue()
            return input.consume(type,event) ? nil : Unmanaged.passUnretained(event)
        }
        for location in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] {
            guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap,
                options: passive ? .listenOnly : .defaultTap, eventsOfInterest: mask, callback: callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()) else { continue }
            tap = port
            source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return
        }
    }

    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelHolds()
            clicks = ClickCapture()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // Earlier in the pipeline the event is more likely to retain its HID
        // origin. Never modify, suppress or buzz for an unidentified device.
        guard !senders.isEmpty else { return false }
        let hid = copyEvent?(event)?.takeRetainedValue()
        let id = hid.flatMap { sender?($0) }
        guard MouseInput.matches(id, device: senders) else {
            // A release can lose its HID payload. Cancel a pending hold rather
            // than generating a phantom vibration; never consume this event.
            if (id == nil || id == 0) && (type == .leftMouseUp || type == .rightMouseUp) {
                holds.removeValue(forKey: type == .leftMouseUp ? 0 : 1)?.task.cancel()
            }
            return false
        }
        if type == .leftMouseUp || type == .rightMouseUp {
            holds.removeValue(forKey:type == .leftMouseUp ? 0 : 1)?.task.cancel()
            return false
        }
        if type == .leftMouseDragged || type == .rightMouseDragged {
            let key: UInt32 = type == .leftMouseDragged ? 0 : 1
            if let hold = holds[key], hold.origin.isDrag(x: Double(event.location.x), y: Double(event.location.y)) {
                holds.removeValue(forKey: key)?.task.cancel()
            }
            return false
        }
        if type == .leftMouseDown || type == .rightMouseDown {
            let eventType: Feedback = type == .leftMouseDown ? .left : .right
            if coverage.contains(type == .leftMouseDown ? .leftUp : .rightUp) {
                let key: UInt32 = type == .leftMouseDown ? 0 : 1
                holds[key]?.task.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.holds[key] = nil
                    self?.buzz?(.hold)
                }
                let origin = HoldMotion(x: Double(event.location.x), y: Double(event.location.y))
                holds[key] = PendingHold(origin: origin, task: work)
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(settings.holdDelay), execute: work)
            }
            if settings.waveFor(eventType) != nil { buzz?(eventType) }
            return false
        }
        if type == .scrollWheel {
            func moves(_ lines: CGEventField, _ points: CGEventField, _ fixed: CGEventField) -> Bool {
                event.getIntegerValueField(lines) != 0 || event.getIntegerValueField(points) != 0 ||
                    event.getDoubleValueField(fixed) != 0
            }
            let x = moves(.scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
            let y = moves(.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
            let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0
            if let feedback = MouseInput.scroll(vertical: y, horizontal: x, momentum: momentum, settings: settings) {
                buzz?(feedback)
            }
            // Only confirmed mouse events reach here. Keep normal scaling
            // discrete-only, but mute its physical wheel even in continuous mode.
            guard !passive else { return false }
            let continuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
            let vertical = settings.factor(horizontal: false)
            let horizontal = settings.factor(horizontal: true)
            if ScrollSpeed.allowsScaling(factor: vertical, continuous: continuous, momentum: momentum) {
                scale(event, vertical, [.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1], .scrollWheelEventFixedPtDeltaAxis1)
            }
            if ScrollSpeed.allowsScaling(factor: horizontal, continuous: continuous, momentum: momentum) {
                scale(event, horizontal, [.scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2], .scrollWheelEventFixedPtDeltaAxis2)
            }
            return false
        }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        let phase: ClickCapture.Phase
        switch type {
        case .otherMouseDown:
            if firmwareButtons.contains(button) { return false }
            phase = .down
            if let feedback = Feedback.clicks[button], settings.waveFor(feedback) != nil { buzz?(feedback) }
        case .otherMouseUp: phase = .up
        case .otherMouseDragged: phase = .drag
        default: return false
        }
        // Work on a value copy; no exclusive access to a stored property may
        // overlap a method which can touch the input adapter.
        var router = clicks
        let swallow = router.handle(button, phase: phase, passive: passive, action: settings.action(button), perform: { action in
            action == .customShortcut ? sendCustom(button) : send(action)
        })
        clicks = router
        if !router.hasSuppression && deferredDemand != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.clicks.hasSuppression else { return }
                self.flushDemand()
            }
        }
        return swallow
    }

    @discardableResult func send(_ action: Action) -> Bool {
        guard action != .original, action != .customShortcut else { return false }
        if action == .overview {
            // Launch Services work must not hold up the event tap. Failure is
            // the only case in which we should also try the configured hotkey.
            DispatchQueue.main.async { [weak self] in self?.openOverview() }
            return true
        }
        if action.usesDesktopShortcut { return sendDesktop(action) }
        if let key = action.keyboardKey {
            return postChord { DesktopShortcuts.strokes(key, held: $0) }
        }
        return action == .off
    }

    private func openOverview() {
        let url = URL(fileURLWithPath: "/System/Applications/Mission Control.app", isDirectory: true)
        let config = NSWorkspace.OpenConfiguration()
        config.promptsUserIfNeeded = false
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            guard error != nil && app == nil else { return }
            DispatchQueue.main.async { _ = self?.sendDesktop(.overview) }
        }
    }

    @discardableResult func sendCustom(_ control: Int) -> Bool {
        guard let shortcut = settings.customShortcut(for: control) else { return false }
        return postChord { shortcut.strokes(held: $0) }
    }

    private func sendDesktop(_ action: Action) -> Bool {
        guard desktop.key(action) != nil else {
            problem?("Проверьте сочетание «\(action.rawValue)» в настройках клавиатуры macOS, раздел Mission Control.")
            return false
        }
        return postChord { desktop.strokes(action, held: $0) }
    }

    private func postChord(_ build: (KeyFlags) -> [DesktopShortcuts.Stroke]) -> Bool {
        func fail(_ message: String) -> Bool {
            DispatchQueue.main.async { [weak self] in self?.problem?(message) }
            return false
        }
        guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .hidSystemState) else {
            return fail("Проверьте разрешение на отправку сочетаний клавиш.")
        }
        source.localEventsSuppressionInterval = 0
        let held = KeyFlags(rawValue: CGEventSource.flagsState(.combinedSessionState).rawValue)
        let plan = build(held)
        guard !plan.isEmpty else { return fail("Отпустите клавиши-модификаторы и повторите действие.") }
        // Prepare the full chord first: if allocating any event fails, no
        // modifier will have been pressed.
        var events = [CGEvent]()
        for step in plan {
            guard let key = CGEvent(keyboardEventSource: source, virtualKey: step.code, keyDown: step.down) else {
                return fail("Не удалось подготовить сочетание клавиш.")
            }
            key.flags = CGEventFlags(rawValue: step.flags.rawValue)
            events.append(key)
        }
        for event in events { event.post(tap: .cghidEventTap) }
        return true
    }

    private func scale(_ event: CGEvent, _ factor: Double, _ fields: [CGEventField], _ fixed: CGEventField) {
        guard factor != 1 else { return }
        let values = fields.map { event.getIntegerValueField($0) }
        let precise = event.getDoubleValueField(fixed)
        for (field, value) in zip(fields, values) { event.setIntegerValueField(field, value: steps[field.rawValue, default: Steps()].convert(value, factor: factor)) }
        event.setDoubleValueField(fixed, value: precise * Double(factor))
    }
}

extension DesktopShortcuts {
    static func current() -> Self {
        let raw = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString)
        return Self(raw as? [String: Any] ?? [:])
    }
}
