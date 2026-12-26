import SwiftUI
import AppKit

struct Dashboard: View {
    @ObservedObject var m: Controller
    @ObservedObject var loginItem: LoginAtStartup
    @Environment(\.openURL) private var openURL
    @State private var permissionsOpen = false
    @State private var confirmReset = false
    @State private var recording: RecordedControl?
    private struct RecordedControl: Identifiable { let id: Int }
    let permissionAssistant: PermissionAssistant
    @State private var part = Part.main
    @State private var number = "1000"
    @State private var edited = false
    @State private var power = 50.0
    @State private var angle = 0.0
    @State private var more = false
    @State private var extendedSpeed = false
    @State private var wheelModeExpanded = false
    @State private var holdExpanded = false
    @State private var wheelHapticsExpanded = false
    @State private var gestureButtonExpanded = false
    private var unavailable: Bool { m.busy || (m.mouse != nil && !m.monitoring) }
    private var selectedDPI: Int? { DPI.parse(number) }

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Text("MX Master 4").font(.title2.bold()).padding(.trailing,10)
                ConnectionDot(connected:m.mouse != nil)
                Text(m.mouse == nil ? "Нет подключения" : "Подключено").foregroundStyle(.secondary)
                Button {
                    m.checkNow()
                    withAnimation(.easeOut(duration:0.45)) { angle += 360 }
                } label: { Image(systemName:"arrow.clockwise").rotationEffect(.degrees(angle)) }
                    .buttonStyle(.plain).help("Обновить подключение")
                if m.mouse != nil {
                    Label(m.battery.title, systemImage: m.battery.symbol)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help(m.battery.detail).accessibilityLabel(m.battery.detail)
                }
                Spacer()
                nav(.sensor,"cursorarrow")
                nav(.pad,"waveform")
                Divider().frame(height:18)
                Button { presentPermissions() } label: {
                    Label(m.access.hasAll ? m.access.title : "Разрешения",
                          systemImage: m.access.hasAll ? "checkmark.circle.fill" : "lock.shield")
                        .foregroundStyle(m.access.hasAll ? Color.green : Color.primary)
                }.buttonStyle(.plain)
                 .help(m.access.summary(modern: Permission.modernLabel))
                 .popover(isPresented: $permissionsOpen, arrowEdge: .bottom) { permissionSummary }
                appOptions
            }.padding(.horizontal,25).frame(height:70)
            Divider()
            HStack(spacing:0) {
                MouseMap(part:$part,finish:m.finish,settings:m.settings).frame(maxHeight:.infinity)
                    .background(RadialGradient(colors:[Color.teal.opacity(0.10),.clear],center:.center,startRadius:25,endRadius:310))
                Divider()
                VStack(alignment:.leading,spacing:18) {
                    HStack {
                        Text(panelTitle).font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if m.busy { ProgressView().controlSize(.small) }
                    }
                    ScrollView {
                        VStack(alignment:.leading,spacing:16) {
                            switch part {
                            case .sensor: pointer
                            case .pad: touch
                            case .thumb:
                                scrollControls(horizontal: true)
                                feedbackRow(.horizontal, title: "Вибрация при прокрутке")
                                extendedScroll(horizontal: true)
                            case .main: primaryWheel
                            case .forward,.back: assignment(part == .forward ? 4 : 3)
                            case .gesture,.mode,.panel:
                                if let cid = part.cid { assignment(cid) }
                            case .left,.right:
                                clickFeedback(part == .left ? .left : .right,title:"Вибрация")
                                holdDisclosure
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(5)
                    }.id(part)
                    if !m.status.isEmpty { Text(m.status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
                    if let need = missing {
                        Button { presentPermissions() } label: { Label(need,systemImage:"lock") }.controlSize(.small)
                    }
                }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity).background(.thinMaterial)
            }
        }.tint(.teal)
        .alert("Сбросить все настройки MX Control?", isPresented: $confirmReset) {
            Button("Отмена", role: .cancel) {}
            Button("Сбросить", role: .destructive) { m.resetAppSettings() }
        } message: {
            Text("Вернутся стандартные кнопки, прокрутка, вибрация и вид приложения в этом аккаунте. Отложенные изменения отменятся. Текущие параметры в памяти мыши и разрешения macOS не меняются.")
        }
        .sheet(item: $recording) { target in
            ShortcutSheet(existing: m.settings.customShortcut(for: target.id)) { shortcut in
                m.settings.setCustomShortcut(shortcut, for: target.id)
                recording = nil
            } cancel: { recording = nil }
        }
        .onAppear {
            number = String(m.settings.pendingDPI ?? m.dpi ?? m.settings.targetDPI ?? 1000)
            power = Double(m.settings.pendingStrength ?? m.strength ?? 50)
        }
        .onChange(of:part) { _,_ in
            m.status = ""
            extendedSpeed = false
            wheelModeExpanded = false
            holdExpanded = false
            wheelHapticsExpanded = false
            gestureButtonExpanded = false
        }
        .onChange(of:m.settingsResetRevision) { _,_ in
            edited = false
            number = String(m.dpi ?? 1000)
            power = Double(m.strength ?? 50)
            extendedSpeed = false
        }
        .onChange(of:m.dpi) { _, value in if let value, !edited { number = String(value) } }
        .onChange(of:m.strength) { _, value in if let value { power = Double(value) } }
    }

    private var appOptions: some View {
        Menu {
            Text("MX Control \(AppVersion.current)")
            Divider()
            Toggle("Автозапуск при входе в macOS", isOn: Binding(get: { loginItem.isEnabled }, set: loginItem.setEnabled))
            if loginItem.needsSystemSettings {
                Button("Настройки автозапуска macOS…") { loginItem.openSystemSettings() }
            }
            Toggle("Показывать значок в строке меню", isOn: Binding(get: { m.showsMenuIcon }, set: m.showMenuIcon))
            Picker("Цвет мыши", selection: Binding(get: { m.finish }, set: m.chooseFinish)) {
                ForEach(Finish.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(m.mouse == nil)
            if let projectURL = URL(string: "https://github.com/Cloncher-code/mx-control") {
                Button { openURL(projectURL) } label: {
                    Label("Проект на GitHub", systemImage: "arrow.up.right.square")
                }
            }
            Divider()
            Button("Сбросить все настройки…", role: .destructive) { confirmReset = true }
                .disabled(m.busy)
        } label: { Image(systemName: "gearshape").accessibilityLabel("Настройки приложения") }
         .menuStyle(.borderlessButton)
         .fixedSize()
         .help("Даже без значка настройки открываются через Finder, Dock или Spotlight.")
    }

    private func presentPermissions() {
        m.checkPermissions()
        permissionsOpen = true
    }

    private var permissionSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            if m.access.hasAll {
                Label(m.access.title, systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(.green)
            } else {
                Text(m.access.title).font(.headline)
                ForEach(m.access.missing, id: \.self) { permission in
                    Label(permission.guide(modern: Permission.modernLabel).title, systemImage: "circle")
                }
                Button("Настроить") {
                    permissionsOpen = false
                    permissionAssistant.present(m)
                }.buttonStyle(.borderedProminent)
            }
        }.padding(16).frame(minWidth: 222, alignment: .leading)
    }

    private var showsMissionControl: Bool {
        part == .gesture && m.settings.assignedAction(SpecialPlan.gesture) == .overview
    }

    private var panelTitle: String {
        switch part {
        case .left: return "Левый клик"
        case .right: return "Правый клик"
        case .mode: return "Кнопка режима"
        case .gesture: return showsMissionControl ? "Mission Control" : "Кнопка жестов"
        default: return part.rawValue
        }
    }

    private var missing: String? {
        if m.mouse == nil { return nil }
        if let key = part.cid {
            if !m.monitoring { return "Проверить доступ к мыши" }
            let action = m.settings.buttons[key]
            if !m.posting && (action?.needsKeyboard == true || (part == .gesture && action == .overview)) {
                return "Проверить отправку сочетаний"
            }
        } else if [.sensor,.pad,.left,.right].contains(part) {
            if !m.monitoring { return "Проверить доступ к мыши" }
        } else if !m.posting && m.settings.buttons.values.contains(where: { $0.needsKeyboard }) {
            return "Проверить отправку сочетаний"
        } else if m.settings.modifiesInput && !m.trusted &&
                    (m.settings.hasScrollAdjustments || part == .main) {
            return "Проверить обработку ввода"
        }
        if m.settings.needsFeedback && !m.monitoring { return "Проверить доступ к мыши" }
        return nil
    }

    private func nav(_ item:Part,_ icon:String) -> some View {
        Button { part = item } label: {
            Label(item.rawValue,systemImage:icon).padding(.horizontal,12).padding(.vertical,7)
                .foregroundStyle(part == item ? Color.black : Color.primary)
                .background(part == item ? Color.mint : Color.clear,in:Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private func original(_ key:Int) -> String {
        switch key {
        case 2: return "Средний клик"
        case 3: return "Назад (по умолчанию)"
        case 4: return "Вперёд (по умолчанию)"
        case 0xc4: return "Сменить режим"
        default: return "Без переназначения"
        }
    }

    private func assignmentPicker(_ id: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(id == 2 ? "Нажатие" : "Действие",
                   selection: Binding(get: { m.settings.assignedAction(id) }, set: { action in
                if action == .customShortcut { recording = RecordedControl(id: id) }
                else { m.settings.assign(action, to: id) }
            })) {
                ForEach(Action.allCases) { action in
                    Text(action == .original ? original(id) :
                         action == .customShortcut ? m.settings.customShortcut(for: id)?.caption ?? action.rawValue :
                            action.rawValue).tag(action)
                }
            }.controlSize(.regular)
            if m.settings.customShortcut(for: id) != nil {
                Button("Изменить сочетание…") { recording = RecordedControl(id: id) }.controlSize(.small)
            }
        }
    }

    @ViewBuilder private func assignment(_ id: Int) -> some View {
        if id == SpecialPlan.gesture && showsMissionControl {
            missionControls
            DisclosureGroup("Настройки кнопки", isExpanded: $gestureButtonExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    assignmentPicker(id)
                    clickFeedback(.gesture, title: "Вибрация при клике")
                }.padding(.top, 8)
            }
        } else {
            assignmentPicker(id)
            if let event = Feedback.clicks[id] ?? Feedback.special[id] {
                clickFeedback(event, title: "Вибрация")
                if Feedback.special[id] != nil,
                   m.settings.assignedAction(id) == .original, m.settings.waveFor(event) != nil {
                    Text("Для вибрации назначьте кнопке действие.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var missionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Направление").font(.headline)
                Picker("Направление жестов", selection: Binding(
                    get: { m.settings.invertedGestures == true },
                    set: { m.settings.invertedGestures = $0 })) {
                    Text("Обычное").tag(false)
                    Text("Обратное").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                Text(m.settings.invertedGestures == true ? "Взмах влево → стол справа" : "Взмах влево → стол слева")
                    .font(.caption).foregroundStyle(.secondary)
            }
            clickFeedback(.missionSwipe, title: "Вибрация при жесте")
            if m.gestureMode != .active {
                Text(gestureHelp).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var gestureHelp: String {
        if m.mouse == nil { return "Подключите мышь для проверки жестов." }
        if !m.monitoring { return "Для кнопки жестов нужен доступ к мыши." }
        switch m.gestureMode {
        case .inactive, .connecting: return "Проверяем кнопку жестов…"
        case .unavailable: return "Кнопка недоступна. Закройте другие программы управления мышью и переподключите её."
        case .clickOnly:
            if !m.posting { return "Нажатие открывает Mission Control. Для смены рабочих столов разрешите отправку сочетаний клавиш." }
            if !m.desktop.canSwitch { return "Доступно только нажатие. Проверьте сочетания для рабочих столов в настройках клавиатуры macOS." }
            return "Нажатие открывает Mission Control. Мышь не подтвердила поддержку движения при удержании."
        case .active: return ""
        }
    }

    private var primaryWheel: some View {
        VStack(alignment: .leading, spacing: 16) {
            scrollControls(horizontal: false)
            assignmentPicker(2)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                DisclosureGroup("Режим прокрутки", isExpanded: $wheelModeExpanded) {
                    if wheelModeExpanded {
                        MagSpeedPanel(model: m).id(m.settingsResetRevision).padding(.top, 8)
                    }
                }
                extendedScroll(horizontal: false)
                DisclosureGroup("Вибрация колеса", isExpanded: $wheelHapticsExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        feedbackRow(.vertical, title: "При прокрутке")
                        clickFeedback(.middle, title: "При нажатии")
                    }.padding(.top, 8)
                }
            }
        }
    }

    private func scrollControls(horizontal: Bool) -> some View {
        let speed = horizontal ? $m.settings.speedX : $m.settings.speedY
        let reverse = horizontal ? $m.settings.reverseX : $m.settings.reverseY
        let actual = ScrollSpeed.percentage(speed.wrappedValue)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Скорость прокрутки").font(.headline)
                Spacer()
                Text(String(format: "%.0f %%", actual)).monospacedDigit()
            }
            speedSlider(speed, range: ScrollSpeed.standard, title: "Скорость прокрутки, 0–150%")
            if actual == 0 {
                Text("Прокрутка выключена").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Обратная прокрутка", isOn: reverse)
        }
    }

    private func extendedScroll(horizontal: Bool) -> some View {
        let speed = horizontal ? $m.settings.speedX : $m.settings.speedY
        let actual = ScrollSpeed.percentage(speed.wrappedValue)
        return DisclosureGroup(isExpanded: $extendedSpeed) {
            speedSlider(speed, range: ScrollSpeed.extended, title: "Повышенная скорость, 150–500%")
                .padding(.top, 6)
        } label: {
            Text(actual > ScrollSpeed.standard.upperBound
                ? "Повышенная скорость · \(Int(actual.rounded())) %"
                : "Повышенная скорость (150–500%)")
        }
    }

    private func speedSlider(_ speed: Binding<Double>, range: ClosedRange<Double>, title: String) -> some View {
        Slider(value: Binding(
            get: { ScrollSpeed.bounded(ScrollSpeed.percentage(speed.wrappedValue), in: range) },
            set: { speed.wrappedValue = ScrollSpeed.factor($0, in: range) }
        ), in: range, step: 5)
        .accessibilityLabel(title)
    }

    private func enter(_ value:Int) { number = String(value); edited = true }
    private func apply() {
        guard let n = selectedDPI, DPI.valid(n), !unavailable else { return }
        edited = false
        m.changeDPI(n)
    }
    @ViewBuilder private var pointer: some View {
        let nearest = DPI.nearest(selectedDPI ?? m.dpi ?? 1000)
        HStack {
            TextField("DPI",text:Binding(get:{number},set:{number = $0;edited = true})).font(.title.monospacedDigit()).frame(width:110).onSubmit(apply)
            Stepper("Изменить DPI",onIncrement:{enter(DPI.nearest(nearest+50))},onDecrement:{enter(DPI.nearest(nearest-50))}).labelsHidden()
            Text("DPI").font(.headline)
            Spacer()
            Button(m.mouse == nil ? "Сохранить" : "Применить") { apply() }.buttonStyle(.borderedProminent).disabled(unavailable || selectedDPI != nearest)
        }
        if selectedDPI != nearest {
            if selectedDPI != nil { Button("Использовать \(nearest) DPI") { enter(nearest) } }
            else { Text("Введите целое число.").foregroundStyle(.orange) }
        }
        DPIScale(value:nearest,change:enter)
        Toggle("Восстанавливать DPI при подключении",isOn:Binding(
            get:{ m.settings.restoreDPI ?? (m.settings.pendingDPI != nil || m.settings.targetDPI != nil) },
            set:{ flag in
                m.settings.restoreDPI = flag
                if flag { m.settings.targetDPI = m.dpi ?? m.settings.targetDPI }
            }))
            .help("Повторно применяет последний сохранённый DPI после сна или переподключения.")
    }

    private func feedbackRow(_ event:Feedback,title:String? = nil) -> some View {
        WaveSelector(title: title ?? event.rawValue, event: event, current: m.settings.waveID(event),
                     choices: WaveMenu(supported: m.waves), choose: { m.settings.setWave($0, for: event) })
    }
    private var trackpadHint: some View {
        let detail = "В стиле трекпада Mac: слабый, средний и сильный отклик. MX Master 4 проигрывает собственные эффекты, поэтому ощущение не идентично."
        return Image(systemName: "info.circle")
            .font(.caption).foregroundStyle(.secondary)
            .help(detail).accessibilityLabel("В стиле трекпада Mac").accessibilityHint(detail)
    }

    private func clickFeedback(_ event: Feedback, title: String? = nil) -> some View {
        let level = m.settings.clickLevel(event)
        let choices = WaveMenu(supported: m.waves)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text(title ?? event.rawValue).font(.headline)
                trackpadHint
                Spacer()
            }
            Picker(title ?? event.rawValue, selection: Binding(
                get: { m.settings.clickLevel(event) },
                set: { m.settings.setClickLevel($0, for: event) })) {
                ForEach(ClickLevel.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }.pickerStyle(.segmented).controlSize(.small).labelsHidden()
            if level == .other {
                let current = m.settings.waveID(event)
                let all = (choices.primary + choices.other).sorted()
                Menu {
                    ForEach(all, id: \.self) { wave in
                        Button { m.settings.selectClickWave(Int(wave), for: event) } label: {
                            if current == Int(wave) {
                                Label(WaveMenu.name(Int(wave)), systemImage: "checkmark")
                            } else { Text(WaveMenu.name(Int(wave))) }
                        }
                    }
                } label: {
                    Text(current == -1 ? "Выбрать эффект…" : WaveMenu.name(current))
                }.disabled(all.isEmpty)
                 .accessibilityLabel("Другой эффект: \(event.rawValue)")
            }
            if level != .off, m.settings.waveID(event) != -1,
               m.settings.playableWave(event, supported: m.waves) == nil {
                Text("Этот эффект сейчас недоступен. Выбор сохранён.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var holdDisclosure: some View {
        DisclosureGroup("Долгое нажатие", isExpanded: $holdExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Дополнительный отклик для левой и правой кнопок. При перетаскивании не срабатывает.")
                    .font(.caption).foregroundStyle(.secondary)
                feedbackRow(.hold, title: "Дополнительная вибрация")
                if m.settings.waveFor(.hold) != nil {
                    let ms = m.settings.holdDelay
                    HStack { Text("Задержка"); Spacer(); Text("\(ms) мс").monospacedDigit() }
                    Slider(value:Binding(get:{Double(ms)},set:{m.settings.holdMilliseconds = Int(($0/50).rounded())*50}),in:50...1000)
                        .accessibilityLabel("Задержка дополнительной вибрации")
                }
            }.padding(.top, 6)
        }
    }
    @ViewBuilder private var touch: some View {
        Toggle("Отклик на события",isOn:Binding(get:{m.settings.feedbackEnabled != false},set:{m.settings.feedbackEnabled = $0})).toggleStyle(.switch)
        HStack {
            Text("Сила").font(.headline)
            Spacer()
            Text("\(Int(power)) %")
            Button(m.mouse == nil ? "Сохранить" : "Применить") { m.intensity(UInt8(power)) }.disabled(unavailable)
        }
        Slider(value:Binding(get:{power},set:{power = $0.rounded()}),in:0...100)
        Divider()
        clickFeedback(.left)
        clickFeedback(.right)
        holdDisclosure
        DisclosureGroup("Другие события",isExpanded:$more) {
            VStack(spacing:12) {
                ForEach([Feedback.middle,.back,.forward,.horizontal,.vertical,.app,.space,.dpi,.connected],id:\.self) { event in
                    if event.hasButtonPresets { clickFeedback(event) }
                    else { feedbackRow(event) }
                }
            }.padding(.top,10)
        }
    }
}


private struct ShortcutSheet: View {
    let save: (CustomShortcut) -> Void
    let cancel: () -> Void
    @State private var draft: ShortcutDraft

    init(existing: CustomShortcut?, save: @escaping (CustomShortcut) -> Void, cancel: @escaping () -> Void) {
        _draft = State(initialValue: ShortcutDraft(existing: existing))
        self.save = save
        self.cancel = cancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Своё сочетание").font(.title2.weight(.semibold))
            VStack(spacing: 5) {
                Text(draft.listening ? "Нажмите клавишу или сочетание" : (draft.savable?.caption ?? ""))
                    .font(draft.listening ? .body : .title3.monospaced())
                    .foregroundStyle(draft.listening ? Color.secondary : Color.primary)
                if draft.listening, let existing = draft.candidate {
                    Text("Текущее: \(existing.caption)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            if draft.invalid {
                Text("Эту клавишу macOS не передала как обычное нажатие. Попробуйте другую.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if draft.listening {
                    Menu("Tab / Esc") {
                        ForEach(ShortcutDraft.SpecialKey.allCases, id: \.self) { key in
                            Button(key.label) { draft.choose(key) }
                        }
                    }.controlSize(.small)
                    .accessibilityLabel("Назначить Tab или Esc")
                } else {
                    Button("Перезаписать") { draft.recordAgain() }.controlSize(.small)
                }
                Spacer()
                Button("Отмена", action: cancel).keyboardShortcut(.cancelAction)
                Button("Сохранить") { if let value = draft.savable { save(value) } }
                    .keyboardShortcut(.defaultAction).disabled(draft.savable == nil)
            }
        }
        .padding(22).frame(width: 415)
        .background(ShortcutMonitor { event in
            draft.receive(code: event.keyCode, modifiers: UInt64(event.modifierFlags.rawValue),
                          label: Self.label(event), repeated: event.isARepeat) == .consumed
        })
    }

    private static func label(_ event: NSEvent) -> String {
        let names: [UInt16: String] = [36:"↩",48:"⇥",49:"Пробел",51:"⌫",53:"Esc",76:"↵",
                                      115:"Home",116:"PgUp",117:"⌦",119:"End",121:"PgDn",
                                      123:"←",124:"→",125:"↓",126:"↑"]
        if let name = names[event.keyCode] { return name }
        let function: [UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
        if let i = function.firstIndex(of: event.keyCode) { return "F\(i + 1)" }
        return event.charactersIgnoringModifiers?.uppercased() ?? ""
    }
}

private struct ShortcutMonitor: NSViewRepresentable {
    let receive: (NSEvent) -> Bool

    final class MonitorView: NSView {
        var receive: (NSEvent) -> Bool = { _ in false }
        private var token: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      self.receive(event) else { return event }
                return nil
            }
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token); self.token = nil }
        }
    }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.receive = receive
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) { view.receive = receive }
    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }
}
