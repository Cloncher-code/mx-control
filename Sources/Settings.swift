import Foundation

enum Action: String, Codable, CaseIterable, Identifiable {
    case original = "Как в macOS"
    case back = "Назад"
    case forward = "Вперёд"
    case close = "Закрыть вкладку"
    case newTab = "Новая вкладка"
    case reopen = "Вернуть вкладку"
    case copy = "Копировать"
    case paste = "Вставить"
    case spotlight = "Spotlight"
    case overview = "Mission Control"
    case left = "Рабочий стол слева"
    case right = "Рабочий стол справа"
    case appWindows = "Окна приложения"
    case showDesktop = "Показать рабочий стол"
    case customShortcut = "Своё сочетание"
    case off = "Отключить"
    var id: String { rawValue }
    var usesDesktopShortcut: Bool {
        [.overview, .left, .right, .appWindows, .showDesktop].contains(self)
    }
    var needsKeyboard: Bool { self != .overview && (usesDesktopShortcut || shortcut != nil || self == .customShortcut) }
    var isNewDesktopAction: Bool { self == .appWindows || self == .showDesktop || self == .customShortcut }
    enum Modifier { case command, shiftCommand }

    var keyboardKey: DesktopShortcuts.Key? {
        guard let (code, modifier) = shortcut else { return nil }
        return DesktopShortcuts.Key(code: code, flags: modifier == .command ? .command : [.command, .shift])
    }
    var shortcut: (UInt16, Modifier)? {
        switch self {
        case .original, .off, .customShortcut, .overview, .left, .right, .appWindows, .showDesktop: return nil
        case .back: return (33, .command)
        case .forward: return (30, .command)
        case .close: return (13, .command)
        case .newTab: return (17, .command)
        case .reopen: return (17, .shiftCommand)
        case .copy: return (8, .command)
        case .paste: return (9, .command)
        case .spotlight: return (49, .command)
        }
    }
}

struct Settings: Codable, Equatable {
    var holdMilliseconds: Int?
    var feedbackEnabled: Bool?
    var restoreDPI: Bool?
    private var deviceVibration: [String: UInt8]?
    var patterns: [String: Int]?
    private var legacyButtons = [Int: Action]()
    private var extraButtons: [Int: Action]?
    private var customShortcuts: [Int: CustomShortcut]?
    private var clickLevels: [String: ClickLevel]?
    private var otherClickWaves: [String: Int]?
    private var otherClickSelected: Set<String>?
    var invertedGestures: Bool?
    var holdDelay: Int { min(1000, max(50, holdMilliseconds ?? 200)) }

    func swipeDestination(_ direction: Action) -> Action {
        guard invertedGestures == true else { return direction }
        switch direction {
        case .left: return .right
        case .right: return .left
        default: return direction
        }
    }
    // The old release can read the entire profile even after a new action is
    // assigned. It ignores the optional key and leaves those buttons native.
    var buttons: [Int: Action] {
        get { legacyButtons.merging(extraButtons ?? [:]) { _, new in new } }
        set {
            legacyButtons = newValue.filter { !$0.value.isNewDesktopAction }
            let extras = newValue.filter { $0.value.isNewDesktopAction }
            extraButtons = extras.isEmpty ? nil : extras
        }
    }
    func assignedAction(_ control: Int) -> Action { buttons[control] ?? .original }

    mutating func assign(_ action: Action, to control: Int) {
        // Selecting the native action is equivalent to having no override.
        buttons[control] = action == .original ? nil : action
    }

    func customShortcut(for control: Int) -> CustomShortcut? {
        guard assignedAction(control) == .customShortcut,
              let value = customShortcuts?[control], value.isValid else { return nil }
        return value
    }

    mutating func setCustomShortcut(_ shortcut: CustomShortcut, for control: Int) {
        guard shortcut.isValid, (2...6).contains(control) || Feedback.special[control] != nil else { return }
        if customShortcuts == nil { customShortcuts = [:] }
        customShortcuts?[control] = shortcut
        assign(.customShortcut, to: control)
    }

    func clickLevel(_ event: Feedback) -> ClickLevel {
        if otherClickSelected?.contains(event.rawValue) == true { return .other }
        return clickLevels?[event.rawValue] ?? ClickLevel.matching(waveID(event)) ?? .other
    }

    mutating func setClickLevel(_ level: ClickLevel, for event: Feedback) {
        guard event.hasButtonPresets else { return }
        let current = waveID(event)
        if clickLevels == nil { clickLevels = [:] }
        if level == .other {
            if otherClickSelected == nil { otherClickSelected = [] }
            otherClickSelected?.insert(event.rawValue)
            clickLevels?[event.rawValue] = nil
            setWave(otherClickWaves?[event.rawValue] ?? current, for: event)
        } else {
            otherClickSelected?.remove(event.rawValue)
            clickLevels?[event.rawValue] = level
            // Previous builds retain a sensible waveform if the user rolls back.
            setWave(level.preferred.map(Int.init) ?? -1, for: event)
        }
    }

    mutating func selectClickWave(_ id: Int, for event: Feedback) {
        guard event.hasButtonPresets, (0...31).contains(id) else { return }
        if otherClickWaves == nil { otherClickWaves = [:] }
        otherClickWaves?[event.rawValue] = id
        setClickLevel(.other, for: event)
    }

    func playableWave(_ event: Feedback, supported: [UInt8]?) -> UInt8? {
        // Explicit legacy waveform choices remain exact. The default may use
        // another wave within the same level if the preferred one is absent.
        if event.hasButtonPresets {
            if let level = clickLevels?[event.rawValue], level != .other {
                return level.wave(supported: supported)
            }
            if patterns?[event.rawValue] == nil, event.defaultButtonWave == 4 {
                return ClickLevel.light.wave(supported: supported)
            }
        }
        guard let id = waveFor(event), supported?.contains(id) ?? (Feedback.waves[id] != nil) else { return nil }
        return id
    }

    private enum CodingKeys: String, CodingKey {
        case holdMilliseconds, feedbackEnabled, restoreDPI, deviceVibration, patterns, customShortcuts, clickLevels, otherClickWaves, otherClickSelected, invertedGestures
        case legacyButtons = "buttons"
        case extraButtons = "desktopActionExtras"
        case reverseY, reverseX, buzzSide, buzzMiddle, buzzX, buzzY, buzzConnect
        case wave, targetDPI, speedY, speedX, queuedDPI, queuedStrength
    }
    var reverseY = false
    var reverseX = false
    var buzzSide = false
    var buzzMiddle = false
    var buzzX = false
    var buzzY = false
    var buzzConnect = false
    var wave: UInt8 = 3
    var targetDPI: Int?
    // One explicit offline change survives until verified, even when
    // automatic restoration on subsequent connections is disabled.
    private var queuedDPI: Int?
    private var queuedStrength: UInt8?
    var pendingDPI: Int? { queuedDPI.flatMap { DPI.valid($0) ? $0 : nil } }
    var pendingStrength: UInt8? { queuedStrength.flatMap { $0 <= 100 ? $0 : nil } }

    mutating func queueDPI(_ value: Int) {
        guard DPI.valid(value) else { return }
        queuedDPI = value
    }
    mutating func queueStrength(_ value: UInt8) {
        guard value <= 100 else { return }
        queuedStrength = value
    }
    mutating func confirmDevice(dpi: Int, strength: UInt8?, device: String) {
        if pendingDPI == dpi { rememberDPI(dpi) }
        guard let strength, strength <= 100 else { return }
        if let pendingStrength {
            guard pendingStrength == strength else { return }
        } else if savedVibration(for: device) != nil { return }
        saveVibration(strength, for: device)
    }
    var speedY = 1.0
    var speedX = 1.0
    func factor(horizontal: Bool) -> Double {
        let value = horizontal ? speedX : speedY
        return ScrollSpeed.normalized(value) * ((horizontal ? reverseX : reverseY) ? -1 : 1)
    }
    func action(_ button: Int) -> Action {
        guard (2...6).contains(button) else { return .original }
        return extraButtons?[button] ?? legacyButtons[button] ?? .original
    }
    func savedVibration(for device: String) -> UInt8? {
        guard let value = deviceVibration?[device], value <= 100 else { return nil }
        return value
    }

    mutating func saveVibration(_ value: UInt8, for device: String) {
        guard value <= 100 else { return }
        queuedStrength = nil
        var values = deviceVibration ?? [:]
        values[device] = value
        deviceVibration = values
    }

    mutating func rememberDPI(_ value: Int) {
        guard DPI.valid(value) else { return }
        queuedDPI = nil
        targetDPI = value
        // Explicit opt-out remains binding; a new saved DPI is restored by default.
    }

    static let key = "settings.v1"
    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

struct Steps {
    var residue = 0.0
    mutating func convert(_ value: Int64, factor: Double) -> Int64 {
        if factor == 0 { residue = 0; return 0 }
        let amount = Double(value) * factor
        guard amount.isFinite else { residue = 0; return value }
        if amount * residue < 0 { residue = 0 }
        let total = amount + residue
        let result = (total + (total < 0 ? -1 : 1) * 1e-9).rounded(.towardZero)
        guard let converted = Int64(exactly: result) else {
            residue = 0
            return result > 0 ? .max : .min
        }
        residue = total - result
        return converted
    }
}

enum Feedback: String, CaseIterable {
    case left = "Левый клик", right = "Правый клик", back = "Назад", forward = "Вперёд"
    case middle = "Нажатие колеса", vertical = "Вертикальная прокрутка", horizontal = "Боковая прокрутка"
    case app = "Смена приложения", space = "Смена рабочего стола", dpi = "Применение DPI", connected = "Подключение и пробуждение"
    case missionSwipe = "Жесты Mission Control"
    case hold = "Удержание", gesture = "Кнопка жестов", panel = "Панель большого пальца", mode = "Режим колеса"
    static let special: [Int:Feedback] = [0xc3:.gesture,0xc4:.mode,0x1a0:.panel]
    var hasButtonPresets: Bool {
        [.left, .right, .middle, .back, .forward, .gesture, .panel, .mode, .missionSwipe].contains(self)
    }
    var defaultButtonWave: Int {
        [.left, .right, .panel, .missionSwipe].contains(self) ? 4 : -1
    }
    static let clicks: [Int: Feedback] = [0:.left, 1:.right, 2:.middle, 3:.back, 4:.forward]
    static let waves: [UInt8: String] = [0:"Резкий переход",1:"Мягкий переход",2:"Чёткий",3:"Мягкий",4:"Лёгкий",5:"Двойной",6:"Тревога",7:"Готово",8:"Прямоугольник",9:"Волна",10:"Фейерверк",11:"Импульсы",12:"Стук",13:"Мелодия",14:"Звонок",27:"Шёпот"]
    static func supported(_ bytes: [UInt8]) -> [UInt8] {
        guard bytes.count >= 8 else { return [] }
        let mask = bytes[4...7].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return (UInt8(0)...31).filter { (mask & (1 << $0)) != 0 }
    }
}

extension Settings {
    // Keep the stored identity even if the device is absent or supplies a different mask.
    func waveID(_ event: Feedback) -> Int {
        if let n = patterns?[event.rawValue] { return n }
        let enabled: Bool
        switch event {
        case .back, .forward: enabled = buzzSide
        case .middle: enabled = buzzMiddle
        case .vertical: enabled = buzzY
        case .horizontal: enabled = buzzX
        case .connected: enabled = buzzConnect
        default: return event.defaultButtonWave
        }
        return enabled ? Int(wave) : -1
    }
    func waveFor(_ event: Feedback) -> UInt8? {
        let id = waveID(event)
        return (0...31).contains(id) ? UInt8(id) : nil
    }
    mutating func setWave(_ value: Int, for event: Feedback) {
        if patterns == nil { patterns = [:] }
        patterns?[event.rawValue] = value
    }
    var needsFeedback: Bool {
        feedbackEnabled != false && (Array(Feedback.clicks.values) + [.vertical,.horizontal,.hold]).contains { waveFor($0) != nil }
    }
    var specialKeys: Set<Int> {
        Set(Feedback.special.keys.filter { (buttons[$0] ?? .original) != .original })
    }
    var hasStandardRemaps: Bool { buttons.contains { (2...6).contains($0.key) && $0.value != .original } }
    var hasScrollAdjustments: Bool { reverseX || reverseY || speedX != 1 || speedY != 1 }
    var modifiesInput: Bool { hasStandardRemaps || hasScrollAdjustments }
    var restorationDPI: Int? {
        guard restoreDPI != false, let targetDPI, DPI.valid(targetDPI) else { return nil }
        return targetDPI
    }
}
