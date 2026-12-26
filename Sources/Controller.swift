import AppKit
import CoreGraphics
import IOKit.hid
import OSLog
import SwiftUI

final class Controller: ObservableObject {
    @Published var mouse: Mouse?
    @Published private(set) var finish: Finish = .white
    private var variant: UInt8?
    func chooseFinish(_ value: Finish) {
        finish = value
        value.remember(key:mouse?.profile,variant:variant)
    }
    @Published var settings = Settings.load() {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            if settings.restorationDPI != oldValue.restorationDPI { recovery.reset() }
            synchronize(checkHotkeys: settings.buttons != oldValue.buttons)
            armTimer()
        }
    }
    @Published private(set) var showsMenuIcon = Presentation.menuVisible()
    var menuPreferenceChanged: (() -> Void)?
    var batteryChanged: (() -> Void)?

    func showMenuIcon(_ visible: Bool) {
        guard visible != showsMenuIcon else { return }
        Presentation.setMenuVisible(visible)
        showsMenuIcon = visible
        menuPreferenceChanged?()
    }
    @Published private(set) var access = PermissionAccess.none
    var monitoring: Bool { access.monitoring }
    var posting: Bool { access.posting }
    var trusted: Bool { access.modifying }
    @Published private(set) var battery = BatteryState.disconnected
    private var batteryPoll = BatteryPoll()
    private let batteryWorker = DispatchQueue(label: "local.mx.battery", qos: .utility)
    private let special = Special()
    private var lastControl: Bool?
    private var lastMonitor: Bool?
    private var lastPosting: Bool?
    @Published var active = false
    @Published var waves: [UInt8]?
    @Published var strength: UInt8?
    @Published private(set) var magSpeed: MagSpeedState?
    @Published private(set) var magSpeedError: String?
    private var magSpeedVisible = false
    private var magSpeedReadPending = false

    @Published private(set) var pendingMagSpeed = PendingMagSpeed.load()
    @Published private(set) var magSpeedSyncError: String?
    @Published private(set) var settingsResetRevision = 0
    private var wheelSync = WheelSyncSchedule()

    func savePendingMagSpeed(_ plan: PendingMagSpeed) {
        guard !busy, plan.valid else { return }
        PendingMagSpeed.save(plan)
        pendingMagSpeed = plan
        magSpeedSyncError = nil
        queueWheelSync()
    }

    func clearPendingMagSpeed() {
        guard !busy else { return }
        PendingMagSpeed.save(nil)
        pendingMagSpeed = nil
        magSpeedSyncError = nil
        wheelSync.stop()
        armTimer()
        refreshMagSpeed()
    }

    func resetAppSettings() {
        guard !busy else { return }
        AppPreferencesReset.apply()
        pendingMagSpeed = nil
        magSpeedSyncError = nil
        magSpeedReadPending = false
        wheelSync.stop()
        recovery.reset()
        settings = Settings()
        finish = .white
        if !showsMenuIcon {
            showsMenuIcon = true
            menuPreferenceChanged?()
        }
        settingsResetRevision &+= 1
        status = "Стандартные настройки MX Control восстановлены."
        armTimer()
    }

    private static func onConsole() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (session?["kCGSSessionOnConsoleKey"] as? Bool) == true
    }

    private func queueWheelSync() {
        if pendingMagSpeed != nil, mouse != nil, monitoring, !stopping, !maintenance.sleeping, Self.onConsole() {
            wheelSync.trigger(at: now)
        } else {
            wheelSync.stop()
        }
        armTimer()
    }

    func retryPendingMagSpeed() { queueWheelSync() }

    @objc private func wheelSessionActive() {
        applyHardwareTransition(hardwareSession.setForeground(Self.onConsole()))
    }

    @objc private func wheelSessionInactive() {
        applyHardwareTransition(hardwareSession.setForeground(false))
    }

    private func applyHardwareTransition(_ action: HardwareSession.Transition?) {
        guard !stopping else { return }
        switch action {
        case .start:
            watcherReady = watcher.start()
            maintenance.begin(at: now, watching: watcherReady)
            refresh(scan: true, force: true)
        case .stop: pauseHardware()
        case nil: break
        }
    }

    private func runQueuedWheelWork() {
        guard !busy, let due = wheelSync.due, due <= now else { return }
        guard !stopping, !maintenance.sleeping, monitoring, mouse != nil, Self.onConsole(),
              let plan = pendingMagSpeed else { wheelSync.stop(); return }
        wheelSync.started()
        magSpeedSyncError = nil
        execute({ link -> Result<MagSpeedState, Error> in
            Result {
                let index = try link.feature(MagSpeedWire.feature)
                return try MagSpeedWire.applyPending(plan) { function, bytes in
                    // Fast user switching must not let an inactive session
                    // apply a queued write to the other user's active mouse.
                    if function == 2, !Self.onConsole() { throw MagSpeedError.changed }
                    return try link.request(index, function, bytes)
                }
            }
        }) { result in
            guard self.pendingMagSpeed == plan else { return }
            switch result {
            case .success(let current):
                self.wheelSync.stop()
                PendingMagSpeed.save(nil)
                self.magSpeed = current
                self.pendingMagSpeed = nil
                self.status = "Сохранённые настройки MagSpeed применены."
            case .failure(let error):
                self.magSpeed = nil
                self.magSpeedSyncError = error.localizedDescription
                switch error {
                case LinkError.timeout, LinkError.absent:
                    self.wheelSync.failed(at: self.now)
                default:
                    self.wheelSync.stop()
                }
            }
        } failure: {
            self.magSpeedSyncError = self.status
            self.status = ""
            self.wheelSync.failed(at: self.now)
        }
    }

    func showMagSpeed(_ visible: Bool) {
        magSpeedVisible = visible
        if visible { refreshMagSpeed() }
        else { magSpeedReadPending = false }
    }

    func refreshMagSpeed() {
        guard magSpeedVisible, mouse != nil, monitoring, !stopping, !maintenance.sleeping else { return }
        guard !busy else { magSpeedReadPending = true; return }
        magSpeedReadPending = false
        magSpeedError = nil
        execute({ link in
            let index = try link.feature(MagSpeedWire.feature)
            return try MagSpeedWire.read { try link.request(index, $0, $1) }
        }) { current in
            self.magSpeed = current
        } failure: {
            self.magSpeed = nil
            self.magSpeedError = self.status
            self.status = ""
        }
    }

    func applyMagSpeed(_ draft: MagSpeedDraft, expected: MagSpeedState) {
        guard magSpeedVisible, monitoring, !busy, magSpeed == expected else { return }
        magSpeedError = nil
        execute({ link in
            let index = try link.feature(MagSpeedWire.feature)
            return try MagSpeedWire.apply(draft, expected: expected) { try link.request(index, $0, $1) }
        }) { current in
            self.magSpeed = current
            self.status = "Настройки MagSpeed подтверждены мышью."
        } failure: {
            self.magSpeed = nil
            self.magSpeedError = self.status
            self.status = ""
        }
    }
    @Published var dpi: Int? { didSet { special.calibrate(dpi) } }
    @Published private(set) var gestureMode: GestureMode = .inactive
    @Published private(set) var desktop = DesktopShortcuts()
    @Published var status = ""
    @Published var busy = false
    private let input = Input()
    private let readinessLog = Logger(subsystem: "app.mxcontrol", category: "hardware-readiness")
    private let buttonLog = Logger(subsystem: "app.mxcontrol.personal", category: "ButtonRouting")
    private let worker = DispatchQueue(label: "local.mx.hardware", qos: .userInitiated)
    private var timer: Timer?
    private var timerDeadline: TimeInterval?
    private var maintenance = Maintenance()
    private let watcher = MouseWatcher()
    private var watcherReady = false
    private var watchingApp = false
    private var watchingSpace = false
    private var stopping = false
    private var pulses = PulseGate()
    private let wheel = WheelMonitor()
    private var automaticError: String?
    private var recovery = RetrySchedule()
    private var hardwareSession = HardwareSession(foreground: Controller.onConsole())
    private let hardwareEpoch = HardwareEpoch()
    private var generation = 0 { didSet { hardwareEpoch.set(generation) } }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey:"migration.v5") {
            if let old = defaults.persistentDomain(forName:"local.cloncher.MXControl") {
                if defaults.data(forKey:Settings.key) == nil, let data = old[Settings.key] as? Data,
                   let saved = try? JSONDecoder().decode(Settings.self,from:data) {
                    settings = saved
                    saved.save()
                }
                if let done = old["setup.finished.v2"] as? Bool { defaults.set(done,forKey:"setup.finished.v2") }
            }
            defaults.set(true,forKey:"migration.v5")
        }
        special.output = { [weak self] output in
            guard let self else { return }
            switch output {
            case .pressed(let key):
                let event = Feedback.special[key] ?? SpecialPlan.standardButtons[key].flatMap { Feedback.clicks[$0] }
                if let event { self.signal(event) }
            case .perform(let action):
                self.input.send(action)
            case .custom(let key):
                self.input.sendCustom(SpecialPlan.standardButtons[key] ?? key)
            case .swipe(let action):
                if self.input.send(self.settings.swipeDestination(action)),
                   self.settings.feedbackEnabled != false,
                   self.settings.playableWave(.missionSwipe, supported: self.waves) != nil {
                    self.lastGesturePulse = self.now
                    self.signal(.missionSwipe)
                }
            }
        }
        special.mode = { [weak self] mode in self?.gestureMode = mode }
        special.standardCapture = { [weak self] controls in
            guard let self, !self.stopping, self.input.firmwareButtons != controls else { return }
            self.input.firmwareButtons = controls
            // Local system diagnostics only: never record button presses,
            // shortcut contents, active applications, or clipboard data.
            self.buttonLog.notice("Firmware side-button routes: \(controls.count, privacy: .public)")
            self.updateInputDemand(self.maintenance.sleeping ? nil : self.mouse)
        }
        special.error = { [weak self] error in self?.status = error }
        special.reschedule = { [weak self] in self?.armTimer() }
        // Both event sources run on the main run loop. Gate synchronously
        // before any async hop, so rapid scroll cannot build a queue of work.
        input.buzz = { [weak self] event in self?.signal(event) }
        wheel.buzz = { [weak self] event in self?.signal(event) }
        input.problem = { [weak self] problem in self?.status = problem }
        input.onDemandReconciled = { [weak self] in
            guard let self else { return }
            self.updateEditingStatus()
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(wheelSessionActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(wheelSessionInactive), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        watcher.change = { [weak self] in
            guard let self, !self.stopping else { return }
            self.maintenance.topologyChanged(at: self.now)
            self.armTimer()
        }
        if hardwareSession.running {
            watcherReady = watcher.start()
            maintenance.begin(at: now, watching: watcherReady)
            refresh(scan: true, recheck: true)
        } else {
            maintenance.suspend()
        }
        if CommandLine.arguments.contains("--pair-white"), mouse?.profile != nil { chooseFinish(.white) }
    }

    func quit() {
        guard !stopping else { return }
        stopping = true
        generation += 1
        timer?.invalidate()
        watcher.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        input.stop()
        wheel.stop()
        special.shutdown()
    }

    @objc private func appChanged() { signal(.app) }
    private var lastGesturePulse: TimeInterval?
    @objc private func spaceChanged() {
        if let lastGesturePulse, now - lastGesturePulse < 0.65 { return }
        signal(.space)
    }

    func settingsWindow(_ visible: Bool) {
        maintenance.settings(visible, at: now)
        if visible { refresh(recheck: true, allowRetry: false) }
        else { armTimer() }
    }

    func menuTracking(_ visible: Bool) {
        maintenance.menu(visible)
        if visible { readBattery() }
        armTimer()
    }

    private func armTimer() {
        let batteryDeadline = maintenance.showsBattery ? batteryPoll.nextRead : nil
        let recoveryDeadline = !busy ? recovery.due : nil
        let wheelDeadline = !busy ? wheelSync.due : nil
        let next = stopping || maintenance.sleeping ? nil :
            [maintenance.nextCheck, batteryDeadline, recoveryDeadline, wheelDeadline, special.nextRetry].compactMap { $0 }.min()
        if next == timerDeadline { return }
        timer?.invalidate()
        timer = nil
        timerDeadline = next
        guard let next else { return }
        let delay = max(0.005, next - now)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.runScheduledWork() }
        timer.tolerance = min(2, delay * 0.12)
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func runScheduledWork() {
        timer = nil
        timerDeadline = nil
        guard !stopping, !maintenance.sleeping else { return }
        let due = maintenance.check(at: now)
        if due.contains(.health) {
            // Recover a failed notification registration on watchdog scans,
            // not with a separate retry timer.
            if due.contains(.scan), !watcherReady, watcher.start() {
                watcherReady = true
                maintenance.begin(at: now, watching: true)
            }
            refresh(scan: due.contains(.scan))
        } else {
            if let deadline = special.nextRetry, deadline <= now { synchronize() }
            retryDeviceSync()
            if maintenance.showsBattery { readBattery() }
        }
        runQueuedWheelWork()
        armTimer()
    }

    func signal(_ event: Feedback) {
        guard !stopping, !maintenance.sleeping, settings.feedbackEnabled != false, let mouse, monitoring,
              let wave = settings.playableWave(event, supported: waves),
              pulses.begin(at: ProcessInfo.processInfo.systemUptime, event: event, blocked: busy)
        else { return }
        let revision = generation
        let epoch = hardwareEpoch
        worker.async {
            // A fresh Link is scoped to this worker and its run loop. A failed
            // report therefore cannot strand the next pulse on a stale handle.
            let result = Result { try Link(mouse, allowsRequest: { epoch.matches(revision) }).play(wave) }
            DispatchQueue.main.async {
                guard revision == self.generation else { return }
                let now = ProcessInfo.processInfo.systemUptime
                switch result {
                case .success:
                    self.pulses.finish(at: now, succeeded: true)
                    if self.automaticError == self.status { self.status = "" }
                    self.automaticError = nil
                case .failure(let error):
                    self.pulses.finish(at: now, succeeded: false)
                    if self.status.isEmpty || self.status == self.automaticError {
                        let message = "Вибрация: " + error.localizedDescription
                        self.automaticError = message
                        if self.status != message { self.status = message }
                    }
                }
            }
        }
    }

    func checkNow() {
        refresh(scan: true, recheck: true, updateBattery: true)
        if hardwareSession.running, monitoring { special.retryFailedControls(on: mouse) }
    }

    // No prompts or scan. Newly granted monitoring resumes device sync.
    func checkPermissions() { refresh(recheck: true, allowRetry: false) }

    @objc private func sleep() {
        applyHardwareTransition(hardwareSession.setAwake(false))
    }

    private func pauseHardware() {
        maintenance.suspend()
        maintenance.menu(false)
        generation += 1
        busy = false
        magSpeed = nil
        magSpeedError = nil
        magSpeedReadPending = false
        wheelSync.stop()
        pulses = PulseGate()
        watcher.stop()
        watcherReady = false
        batteryPoll.update(registry: nil, canReadHID: false)
        publishBattery()
        synchronize()
        armTimer()
    }

    @objc private func wake() {
        applyHardwareTransition(hardwareSession.setForeground(Self.onConsole()))
        applyHardwareTransition(hardwareSession.setAwake(true))
    }

    private func refresh(scan: Bool = false, force: Bool = false, recheck: Bool = false,
                         updateBattery: Bool = false, allowRetry: Bool = true) {
        guard !stopping, !maintenance.sleeping else { return }
        let found: Mouse?
        if scan {
            let mice = Mouse.connected()
            // Keep the selected device if a second supported mouse appears.
            found = mice.first { $0.registryID == mouse?.registryID } ?? mice.min { $0.registryID < $1.registryID }
        } else { found = mouse }
        // With no mouse and no settings window, the registry watcher is
        // sufficient. Always preflight on arrival and explicit checks.
        let changedDevice = found?.registryID != mouse?.registryID
        if found == nil && !changedDevice && !maintenance.hasSettings && !force && !recheck {
            armTimer()
            return
        }
        let newAccess = probePermissions(force: force || recheck || changedDevice)
        let changed = changedDevice || force || monitoring != newAccess.monitoring
        if access != newAccess { access = newAccess }
        if mouse != found { mouse = found }
        batteryPoll.update(registry: found?.registryID, canReadHID: newAccess.monitoring, reset: force)
        publishBattery()
        if changed {
            variant = nil
            if let found { finish = Finish.resolve(key: found.profile, variant: nil) }
            generation += 1
            busy = false
            lastGesturePulse = nil
            pulses = PulseGate()
            automaticError = nil
            special.update(nil, SpecialPlan())
            wheel.stop()
            waves = nil
            strength = nil
            magSpeed = nil
            magSpeedError = nil
            magSpeedReadPending = false
            dpi = nil
            status = ""
            recovery.reset()
            input.stop()
            if (changedDevice || force) && found != nil { maintenance.newDevice(at: now) }
        }
        synchronize(checkHotkeys: true)
        if changed, found != nil, newAccess.monitoring { readDevice() }
        else if updateBattery, found != nil, newAccess.monitoring, dpi == nil, !busy {
            recovery.reset()
            readDevice(notify: false)
        } else if allowRetry { retryDeviceSync() }
        if changed || updateBattery {
            queueWheelSync()
            if pendingMagSpeed == nil { refreshMagSpeed() }
        }
        if updateBattery || maintenance.showsBattery { readBattery(force: updateBattery) }
        armTimer()
    }

    private func retryDeviceSync() {
        guard let deadline = recovery.due, deadline <= now, !busy else { return }
        guard monitoring, mouse != nil else { recovery.reset(); return }
        recovery.started()
        readDevice(notify: false)
    }

    private func probePermissions(force: Bool) -> PermissionAccess {
        let post = CGPreflightPostEventAccess()
        let ax = AXIsProcessTrusted()
        let listen = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        let shouldCheck = force || ax != lastControl || listen != lastMonitor || post != lastPosting || ((ax || post) && !trusted)
        lastControl = ax
        lastMonitor = listen
        lastPosting = post
        let modifies = shouldCheck ? (ax || post) && Input.canModify() : trusted
        return PermissionAccess(monitoring: listen, modifying: modifies, posting: post)
    }

    private func publishBattery() {
        let newValue = batteryPoll.state
        presentBattery(batteryPoll.isReadingCurrent ? .checking : newValue)
    }

    private func presentBattery(_ value: BatteryState) {
        guard battery != value else { return }
        battery = value
        batteryChanged?()
    }

    private func readBattery(force: Bool = false) {
        guard !stopping, !maintenance.sleeping, let mouse,
              let request = batteryPoll.request(at: now, force: force) else { return }
        presentBattery(.checking)
        let revision = generation
        let epoch = hardwareEpoch
        batteryWorker.async {
            let link = request.canReadHID ? try? Link(mouse, channel: .battery, allowsRequest: { epoch.matches(revision) }) : nil
            let read = link.map { link -> BatteryReader.Read in { feature, function in try link.battery(feature, function) } }
            let value = BatteryReader.read(read, systemPercent: mouse.systemBatteryPercent)
            DispatchQueue.main.async {
                guard !self.stopping else { return }
                if self.batteryPoll.complete(request, value: value, now: self.now) { self.publishBattery() }
                self.armTimer()
            }
        }
    }

    private func synchronize(checkHotkeys: Bool = false) {
        guard !stopping else { return }
        let selected = maintenance.sleeping ? nil : mouse
        input.settings = settings
        input.senders = selected?.senders ?? []
        let usesDesktop = settings.buttons.values.contains { $0.usesDesktopShortcut }
        if checkHotkeys && selected != nil && usesDesktop && posting {
            let shortcuts = DesktopShortcuts.current()
            if desktop != shortcuts { desktop = shortcuts }
            input.desktop = shortcuts
        }
        let plan = monitoring ? SpecialPlan(settings, posting: posting, desktops: desktop.canSwitch) : SpecialPlan()
        special.update(selected, plan)
        updateInputDemand(selected)
    }

    private func updateInputDemand(_ selected: Mouse?) {
        let demand = InputDemand(settings: settings, access: access, connected: selected != nil,
                                 supports: waves, firmwareButtons: input.firmwareButtons)
        wheel.update(selected, axes: demand.wheels)
        input.update(demand)
        updateEditingStatus()
        updateFeedbackObservers(app: demand.appFeedback, space: demand.spaceFeedback)
    }

    private func updateEditingStatus() {
        let editing = input.running && !input.passive
        if active != editing { active = editing }
    }

    private func updateFeedbackObservers(app: Bool, space: Bool) {
        let center = NSWorkspace.shared.notificationCenter
        if app != watchingApp {
            watchingApp = app
            let name = NSWorkspace.didActivateApplicationNotification
            if app { center.addObserver(self, selector: #selector(appChanged), name: name, object: nil) }
            else { center.removeObserver(self, name: name, object: nil) }
        }
        if space != watchingSpace {
            watchingSpace = space
            let name = NSWorkspace.activeSpaceDidChangeNotification
            if space { center.addObserver(self, selector: #selector(spaceChanged), name: name, object: nil) }
            else { center.removeObserver(self, name: name, object: nil) }
        }
    }

    private func vibrationKey(for mouse: Mouse) -> String {
        mouse.profile ?? "product.\(mouse.productID)"
    }

    private func readDevice(notify: Bool = true) {
        guard let mouse else { return }
        let device = vibrationKey(for: mouse)
        let target = settings.pendingDPI ?? settings.restorationDPI
        let targetIntensity = settings.pendingStrength ?? settings.savedVibration(for: device)
        execute({ link -> (Int, [UInt8]?, UInt8?, UInt8?, Bool) in
            let current = try link.dpi()
            if let target, current != target { try link.apply(target) }
            var supported: [UInt8]?
            var intensity: UInt8?
            if let index = try? link.feature(0x19b0) {
                if let caps = try? link.request(index, 0), caps.count >= 8 { supported = Feedback.supported(caps) }
                intensity = try? HapticStrengthWire.reconcile(targetIntensity) { try link.request(index, $0, $1) }
            }
            let info = try? link.request(link.feature(0x0003),0)
            let variant = info.flatMap { $0.count > 13 ? $0[13] : nil }
            let verified = targetIntensity == nil || intensity == targetIntensity
            return (target ?? current, supported, intensity, variant, verified)
        }) { value in
            self.dpi = value.0
            self.waves = value.1
            self.strength = value.2
            // Import the existing physical value on first connection. Never
            // overwrite a saved preference when a write/readback failed.
            var confirmed = self.settings
            confirmed.confirmDevice(dpi: value.0, strength: value.2, device: device)
            if confirmed != self.settings { self.settings = confirmed }
            else { self.synchronize() }
            if value.4 { self.recovery.reset() }
            else {
                self.recovery.failed(at: self.now, maxRetries: 3)
                self.status = "Мышь не подтвердила силу вибрации."
            }
            self.variant = value.3
            if let key = self.mouse?.profile, UserDefaults.standard.string(forKey:key) != nil {
                self.finish.remember(key:key,variant:self.variant)
            } else { self.finish = Finish.resolve(key:self.mouse?.profile,variant:self.variant) }
            self.readinessLog.notice("Mouse HID ready: cursor read, vibration read \(value.2 != nil, privacy: .public), saved strength verified \(value.4, privacy: .public), input control \(self.trusted, privacy: .public), input monitoring \(self.monitoring, privacy: .public), shortcut posting \(self.posting, privacy: .public)")
            if notify { self.signal(.connected) }
        } failure: {
            // Early registry arrival can precede the device answering HID++.
            self.recovery.failed(at: self.now, maxRetries: target != nil ? nil : 3)
        }
    }

    func changeDPI(_ value: Int) {
        guard !busy, DPI.valid(value) else { return }
        guard mouse != nil else {
            settings.queueDPI(value)
            status = "Сохранено до подключения"
            return
        }
        guard monitoring else { return }
        recovery.reset()
        execute({ try $0.apply(value) }) { _ in
            self.dpi = value
            self.settings.rememberDPI(value)
            self.signal(.dpi)
            self.status = "Применено"
        }
    }

    func intensity(_ value: UInt8) {
        guard !busy, value <= 100 else { return }
        guard let mouse else {
            settings.queueStrength(value)
            status = "Сохранено до подключения"
            return
        }
        guard monitoring else { return }
        let device = vibrationKey(for: mouse)
        execute({ link in
            let index = try link.feature(0x19b0)
            return try HapticStrengthWire.reconcile(value) { try link.request(index, $0, $1) }
        }) { amount in
            self.strength = amount
            self.settings.saveVibration(amount, for: device)
            self.status = "Применено"
        }
    }

    private func execute<T>(_ operation: @escaping (Link) throws -> T, success: @escaping (T) -> Void, failure: @escaping () -> Void = {}) {
        guard !stopping, !maintenance.sleeping, let mouse, !busy else { return }
        busy = true
        let revision = generation
        let epoch = hardwareEpoch
        worker.async {
            let result = Result { try operation(Link(mouse, allowsRequest: { epoch.matches(revision) })) }
            DispatchQueue.main.async {
                guard revision == self.generation else { return }
                self.busy = false
                switch result {
                case .success(let value): self.status = ""; success(value)
                case .failure(let error): self.status = error.localizedDescription; failure()
                }
                self.runQueuedWheelWork()
                if self.magSpeedReadPending { self.refreshMagSpeed() }
                self.armTimer()
            }
        }
    }
}
