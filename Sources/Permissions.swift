import Foundation

enum Permission: Hashable, CaseIterable {
    case control, monitor
}

struct SetupPlan: OptionSet {
    let rawValue: Int
    static let hardware = SetupPlan(rawValue: 1)
    static let remap = SetupPlan(rawValue: 2)
    static let all: SetupPlan = [.hardware, .remap]

    func missing(control: Bool, monitor: Bool) -> [Permission] {
        var result: [Permission] = []
        // Changing the broad control access can also affect monitoring. Check
        // effective permissions again before sending the user to the next pane.
        if contains(.remap) && !control { result.append(.control) }
        if contains(.hardware) && !monitor { result.append(.monitor) }
        return result
    }
}

struct PermissionAccess: Equatable {
    let monitoring: Bool
    let modifying: Bool
    let posting: Bool
    static let none = PermissionAccess(monitoring: false, modifying: false, posting: false)
    var missing: [Permission] { SetupPlan.all.missing(control: modifying && posting, monitor: monitoring) }

    var hasAll: Bool { missing.isEmpty }
    var title: String { hasAll ? "Все разрешения есть" : "Не хватает разрешений" }
    var current: Permission? { missing.first }

    func summary(modern: Bool) -> String {
        if hasAll { return title }
        return "Не хватает: " + missing.map { $0.guide(modern: modern).title }.joined(separator: ", ")
    }
}

struct PermissionGuide {
    let title: String
    let feature: String
    let warning: String?
    // Anchor is a best-effort native Settings link. The manual path is always
    // displayed; no AX, AppleScript, UI scripting, or inspection of Settings.
    let anchor: String
    let route = "Системные настройки → Конфиденциальность и безопасность"
    var deepLink: URL? { URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + anchor) }
}

extension Permission {
    func guide(modern: Bool) -> PermissionGuide {
        switch self {
        case .control:
            return PermissionGuide(title: modern ? "Обход защиты системы и приложений" : "Универсальный доступ",
                                   feature: "Переназначение кнопок, настройка прокрутки и отправка сочетаний.",
                                   warning: modern ? "Это системное разрешение даёт более широкий доступ, чем нужен мыши. Вы можете не включать его и пользоваться зарядом, DPI и вибрацией." :
                                       "Это разрешение позволяет приложению управлять вводом в других приложениях.",
                                   anchor: "Accessibility")
        case .monitor:
            return PermissionGuide(title: "Мониторинг ввода",
                                   feature: "Чтение параметров мыши, DPI, вибрация и особые кнопки.",
                                   warning: nil, anchor: "ListenEvent")
        }
    }

    static var modernLabel: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    }
}
