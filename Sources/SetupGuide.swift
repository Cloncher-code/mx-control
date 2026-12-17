import AppKit
import SwiftUI

// A small window owned by MX Control, not a sheet over the app and not an
// overlay injected into System Settings. It floats only while open, does not
// inspect any other app, and can be moved or dismissed at any time.
@MainActor
final class PermissionAssistant: NSObject, NSWindowDelegate {
    private var panel: NSPanel?

    func present(_ model: Controller) {
        model.checkPermissions()
        guard let current = model.access.current else { return }
        if let panel {
            panel.orderFrontRegardless()
            _ = Self.openSettings(current)
            return
        }

        let width: CGFloat = 375
        let height: CGFloat = 420
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let host = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .utilityWindow],
                           backing: .buffered, defer: false)
        host.title = "Разрешения MX Control"
        host.isReleasedWhenClosed = false
        host.isFloatingPanel = true
        host.hidesOnDeactivate = false
        host.collectionBehavior = [.moveToActiveSpace]
        host.level = .floating
        host.delegate = self
        let opened = Self.openSettings(current)
        host.contentViewController = NSHostingController(rootView: SetupGuide(
            model: model,
            initiallyOpened: opened,
            open: { Self.openSettings($0) },
            close: { [weak self] in self?.panel?.close() }
        ))
        host.setContentSize(NSSize(width: width, height: height))
        if let area = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame {
            // Anchor to the trailing edge of the current display, not the
            // location or content of someone else's window.
            let outer = host.frame
            host.setFrameOrigin(NSPoint(x: max(area.minX, area.maxX - outer.width - 18),
                                        y: max(area.minY, area.midY - outer.height / 2)))
        }
        panel = host
        host.orderFrontRegardless()
    }

    private static func openSettings(_ permission: Permission) -> Bool {
        let path = permission.guide(modern: Permission.modernLabel)
        if let url = path.deepLink, NSWorkspace.shared.open(url) { return true }
        return NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app", isDirectory: true))
    }

    func dismiss() { panel?.close() }

    func windowWillClose(_ notification: Notification) { panel = nil }
}

struct SetupGuide: View {
    @ObservedObject var model: Controller
    @State private var opened: Bool
    let open: (Permission) -> Bool
    let close: () -> Void

    init(model: Controller, initiallyOpened: Bool, open: @escaping (Permission) -> Bool, close: @escaping () -> Void) {
        self.model = model
        _opened = State(initialValue: initiallyOpened)
        self.open = open
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Настройка разрешений", systemImage: "lock.shield")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let current = model.access.current {
                let step = current.guide(modern: Permission.modernLabel)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !opened {
                            Text("Настройки не открылись автоматически. Используйте путь ниже.")
                                .foregroundStyle(.secondary)
                        }
                        Text(step.route).font(.callout).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Текущий шаг", systemImage: "arrow.right.circle.fill")
                                .font(.caption.bold()).foregroundStyle(.teal)
                            Text(step.title).font(.headline)
                            Text(step.feature).font(.callout)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityElement(children: .combine)
                        Text("Включите MX Control. Если приложения нет в списке, нажмите «+» и добавьте текущую копию.")
                        if let warning = step.warning {
                            Text(warning).font(.callout).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Button("Открыть раздел") { opened = open(current) }.buttonStyle(.borderedProminent)
                    Button("Найти MX Control") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
            } else {
                Label(model.access.title, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Spacer()
            }
            Divider()
            HStack {
                Button("Проверить") { model.checkPermissions() }
                Spacer()
                Button("Закрыть") { close() }.keyboardShortcut(.cancelAction)
            }
        }
        .font(.body).tint(.teal).padding(18)
        .frame(width: 375, height: 420)
        .onChange(of: model.access.current) { _, step in
            if step == nil { close() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.checkPermissions()
        }
    }
}
