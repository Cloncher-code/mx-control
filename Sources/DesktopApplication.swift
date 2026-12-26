import AppKit
import SwiftUI
import OSLog

@main enum MXApp {
    @MainActor static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments == ["--login-item-status"] {
            print(LoginAtStartup.statusLabel())
            return
        }
        let app = NSApplication.shared
        let delegate = DesktopApplication(enableLoginItem: arguments == ["--enable-login-item"])
        app.delegate = delegate
        // Launch as a background accessory. A deliberate open raises the
        // regular UI and makes the app visible in Dock while editing.
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class DesktopApplication: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private lazy var model = Controller()
    private var presentation = Presentation()
    private let permissionAssistant = PermissionAssistant()
    private let loginItem = LoginAtStartup()
    private let enableLoginItem: Bool
    private var loginEventSeen = false
    private let background = CommandLine.arguments.dropFirst() == ["--background"]
    private let launchLog = Logger(subsystem: "app.mxcontrol", category: "launch")

    init(enableLoginItem: Bool = false) {
        self.enableLoginItem = enableLoginItem
        super.init()
    }
    private var settingsWindow: NSWindow?
    private var item: NSStatusItem?
    private var batteryLine: NSMenuItem?

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        loginEventSeen = !LaunchMode.opensSettings(for: event, explicitBackground: false)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let startedInBackground = !LaunchMode.opensSettings(for: event, explicitBackground: background || enableLoginItem || loginEventSeen)
        installMainMenu()
        // Accessing the controller starts the normal hardware and input paths,
        // even when Dashboard and its window are never allocated.
        model.menuPreferenceChanged = { [weak self] in self?.updateStatusItem() }
        model.batteryChanged = { [weak self] in self?.updateBatteryLine() }
        updateStatusItem()
        if enableLoginItem { loginItem.setEnabled(true) }
        if startedInBackground {
            launchLog.notice("Background start: accessory \(NSApp.activationPolicy() == .accessory, privacy: .public), no settings window \(self.settingsWindow == nil, privacy: .public), monitoring \(self.model.monitoring, privacy: .public), modifying \(self.model.trusted, privacy: .public), posting \(self.model.posting, privacy: .public)")
        } else {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Launch Services sends reopen even if the process is already
        // running; NSWindow reveals the one existing window if minimized.
        showSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !Presentation.staysRunningWithoutWindows
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        loginItem.refresh()
        if settingsWindow?.isVisible == true, settingsWindow?.isMiniaturized == false { model.checkPermissions() }
    }
    func applicationDidHide(_ notification: Notification) {
        permissionAssistant.dismiss()
        model.settingsWindow(false)
    }
    func applicationDidUnhide(_ notification: Notification) {
        if settingsWindow?.isVisible == true, settingsWindow?.isMiniaturized == false { model.settingsWindow(true) }
    }
    func applicationWillTerminate(_ notification: Notification) { model.quit() }

    @objc private func showSettings() {
        NSApp.setActivationPolicy(.regular)
        loginItem.refresh()
        let request = presentation.openSettings()
        if request == .create || settingsWindow == nil {
            let dashboard = Dashboard(m: model, loginItem: loginItem, permissionAssistant: permissionAssistant)
                .frame(width: 1000, height: 620)
            let window = NSWindow(contentViewController: NSHostingController(rootView: dashboard))
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.title = "MX Control"
            window.isRestorable = false
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(NSSize(width: 1000, height: 620))
            window.center()
            settingsWindow = window
        }
        guard let window = settingsWindow else { return }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.settingsWindow(true)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === settingsWindow else { return }
        permissionAssistant.dismiss()
        presentation.closedSettings()
        settingsWindow = nil
        model.settingsWindow(false)
        // Release the SwiftUI hierarchy (including the preview) on close. It
        // is not needed to keep the separate controller running.
        closing.contentViewController = nil
        NSApp.setActivationPolicy(.accessory)
    }
    func windowDidMiniaturize(_ notification: Notification) {
        permissionAssistant.dismiss()
        model.settingsWindow(false)
    }
    func windowDidDeminiaturize(_ notification: Notification) { model.settingsWindow(true) }

    private func updateStatusItem() {
        if !model.showsMenuIcon {
            guard let item else { return }
            model.menuTracking(false)
            item.menu?.delegate = nil
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
            batteryLine = nil
            return
        }
        guard item == nil else { return }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/MenuTemplate.png")
        let icon = NSImage(contentsOf: url) ?? NSImage(systemSymbolName: "computermouse", accessibilityDescription: "MX Control")
        icon?.size = NSSize(width: 18, height: 18)
        icon?.isTemplate = true
        statusItem.button?.image = icon
        if icon == nil { statusItem.button?.title = "MX" }
        statusItem.button?.setAccessibilityLabel("MX Control")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        item = statusItem
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === item?.menu else { return }
        menu.removeAllItems()
        menu.addItem(line(model.mouse?.name ?? "MX Control"))
        let battery = line(model.battery.detail)
        batteryLine = battery
        menu.addItem(battery)
        menu.addItem(.separator())
        menu.addItem(command("Настройки…", #selector(showSettings)))
        let color = line("Цвет мыши")
        let choices = NSMenu(title: "Цвет мыши")
        for (index, finish) in Finish.allCases.enumerated() {
            let choice = command(finish.rawValue, #selector(chooseColor(_:)))
            choice.tag = index
            choice.state = finish == model.finish ? .on : .off
            choices.addItem(choice)
        }
        color.submenu = choices
        color.isEnabled = model.mouse != nil
        menu.addItem(color)
        menu.addItem(command("Обновить подключение", #selector(checkNow)))
        menu.addItem(.separator())
        menu.addItem(command("Завершить MX Control", #selector(quit)))
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === item?.menu { model.menuTracking(true); updateBatteryLine() }
    }
    func menuDidClose(_ menu: NSMenu) {
        if menu === item?.menu { model.menuTracking(false); batteryLine = nil }
    }

    private func updateBatteryLine() { batteryLine?.title = model.battery.detail }

    private func installMainMenu() {
        let main = NSMenu()
        let root = NSMenuItem()
        main.addItem(root)
        let app = NSMenu(title: "MX Control")
        root.submenu = app
        app.addItem(command("Настройки…", #selector(showSettings), key: ","))
        app.addItem(.separator())
        app.addItem(withTitle: "Скрыть MX Control", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(command("Завершить MX Control", #selector(quit), key: "q"))

        // Restore the standard responder-chain commands for the editable DPI
        // field, and keep Settings reachable from the main app menu.
        let editRoot = NSMenuItem()
        let edit = NSMenu(title: "Правка")
        editRoot.submenu = edit
        for (title, selector, key) in [
            ("Вырезать", "cut:", "x"), ("Копировать", "copy:", "c"),
            ("Вставить", "paste:", "v"), ("Выбрать всё", "selectAll:", "a")
        ] { edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key) }
        main.addItem(editRoot)

        let windowRoot = NSMenuItem()
        let windows = NSMenu(title: "Окно")
        windowRoot.submenu = windows
        windows.addItem(withTitle: "Закрыть окно", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windows.addItem(withTitle: "Свернуть окно", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        main.addItem(windowRoot)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
    }

    private func line(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
    private func command(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }
    @objc private func chooseColor(_ item: NSMenuItem) {
        guard model.mouse != nil, Finish.allCases.indices.contains(item.tag) else { return }
        model.chooseFinish(Finish.allCases[item.tag])
    }
    @objc private func checkNow() { model.checkNow() }
    @objc private func quit() { NSApp.terminate(nil) }
}
