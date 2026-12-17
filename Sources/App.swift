import SwiftUI

struct Dashboard: View {
    @ObservedObject var m: Controller
    @Environment(\.openURL) private var openURL
    @State private var permissionsOpen = false
    @State private var confirmReset = false
    let permissionAssistant: PermissionAssistant
    @State private var part = Part.main
    @State private var number = "1000"
    @State private var edited = false
    @State private var power = 50.0
    @State private var angle = 0.0
    @State private var more = false
    @State private var extendedSpeed = false
    private var unavailable: Bool { m.busy || m.mouse == nil || !m.monitoring }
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
                        Text(part.rawValue).font(.system(size:23,weight:.bold))
                        Spacer()
                        if m.busy { ProgressView().controlSize(.small) }
                    }
                    ScrollView {
                        VStack(alignment:.leading,spacing:18) {
                            switch part {
                            case .sensor: pointer
                            case .pad: touch
                            case .thumb: wheel(true)
                            case .main: MagSpeedPanel(model: m).id(m.settingsResetRevision); Divider(); wheel(false); Divider(); assignment(2)
                            case .forward,.back: assignment(part == .forward ? 4 : 3)
                            case .gesture,.mode,.panel:
                                if let cid = part.cid { assignment(cid) }
                            case .left,.right:
                                feedbackRow(part == .left ? .left : .right,title:"Вибрация")
                                holdOptions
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
        .onAppear {
            number = String(m.dpi ?? m.settings.targetDPI ?? 1000)
            power = Double(m.strength ?? 50)
        }
        .onChange(of:part) { _,_ in m.status = ""; extendedSpeed = false }
        .onChange(of:m.settingsResetRevision) { _,_ in
            edited = false
            number = String(m.dpi ?? 1000)
            extendedSpeed = false
        }
        .onChange(of:m.dpi) { _, value in if let value, !edited { number = String(value) } }
        .onChange(of:m.strength) { _, value in if let value { power = Double(value) } }
    }

    private var appOptions: some View {
        Menu {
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
        } else if m.settings.modifiesInput && !m.active { return "Проверить обработку ввода" }
        else if !m.posting && m.settings.buttons.values.contains(where: { $0.needsKeyboard }) { return "Проверить отправку сочетаний" }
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
        case 3: return "Стандартная кнопка «Назад»"
        case 4: return "Стандартная кнопка «Вперёд»"
        case 0xc4: return "Смена режима прокрутки"
        default: return "Без переназначения"
        }
    }

    @ViewBuilder private func assignment(_ id:Int) -> some View {
        Text(id == 2 ? "Нажатие колеса" : "Действие").font(.headline)
        Picker("Действие",selection:Binding(get:{ m.settings.assignedAction(id) },set:{ m.settings.assign($0, to: id) })) {
            ForEach(Action.allCases) { Text($0 == .original ? original(id) : $0.rawValue).tag($0) }
        }.labelsHidden().controlSize(.large).frame(maxWidth:.infinity,alignment:.leading)
        if id == SpecialPlan.gesture && m.settings.buttons[id] == .overview {
            Text(gestureHelp).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        if let event = Feedback.clicks[id] { feedbackRow(event,title:id == 2 ? "Вибрация при нажатии" : "Вибрация") }
        if let event = Feedback.special[id], (m.settings.buttons[id] ?? .original) != .original {
            feedbackRow(event,title:"Вибрация")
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
        case .active:
            let directions = m.desktop.key(.left) == nil ? "вправо" : (m.desktop.key(.right) == nil ? "влево" : "влево или вправо")
            return "Нажмите и отпустите для Mission Control. Чтобы сменить рабочий стол, удерживайте кнопку и сдвиньте мышь \(directions)."
        }
    }

    @ViewBuilder private func wheel(_ horizontal:Bool) -> some View {
        let speed = horizontal ? $m.settings.speedX : $m.settings.speedY
        let reverse = horizontal ? $m.settings.reverseX : $m.settings.reverseY
        let actual = ScrollSpeed.percentage(speed.wrappedValue)
        HStack {
            Text("Скорость прокрутки").font(.headline)
            Spacer()
            Text(String(format: "%.0f %%", actual)).monospacedDigit()
        }
        speedSlider(speed, range: ScrollSpeed.standard, title: "Скорость прокрутки, 0–150%")
        if actual == 0 {
            Text("Прокрутка выключена").font(.caption).foregroundStyle(.secondary)
        } else if actual > ScrollSpeed.standard.upperBound {
            Text("Используется повышенная скорость. Измените верхний ползунок, чтобы вернуться к обычной.")
                .font(.caption).foregroundStyle(.secondary)
        }
        DisclosureGroup("Дополнительно", isExpanded: $extendedSpeed) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Повышенная скорость: 150–500%").font(.caption)
                speedSlider(speed, range: ScrollSpeed.extended, title: "Повышенная скорость, 150–500%")
            }.padding(.top, 6)
        }
        Toggle("Обратное направление",isOn:reverse)
        feedbackRow(horizontal ? .horizontal : .vertical,title:"Вибрация при прокрутке")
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
            Button("Применить") { apply() }.buttonStyle(.borderedProminent).disabled(unavailable || selectedDPI != nearest)
        }
        if selectedDPI != nearest {
            if selectedDPI != nil { Button("Использовать \(nearest) DPI") { enter(nearest) } }
            else { Text("Введите целое число.").foregroundStyle(.orange) }
        }
        DPIScale(value:nearest,change:enter)
        Toggle("Восстанавливать DPI при подключении",isOn:Binding(
            get:{ m.settings.restoreDPI ?? (m.settings.targetDPI != nil) },
            set:{ flag in
                m.settings.restoreDPI = flag
                if flag { m.settings.targetDPI = m.dpi ?? m.settings.targetDPI }
            }))
            .help("Повторно применяет последний сохранённый DPI после сна или переподключения.")
    }

    private func feedbackRow(_ event:Feedback,title:String? = nil) -> some View {
        WaveSelector(title: title ?? event.rawValue, event: event, current: m.settings.waveID(event),
                     choices: WaveMenu(supported: m.waves), unavailable: unavailable,
                     choose: { m.settings.setWave($0, for: event) }, test: m.testPulse)
    }
    @ViewBuilder private var holdOptions: some View {
        feedbackRow(.hold)
        if m.settings.waveFor(.hold) != nil {
            let ms = m.settings.holdMilliseconds ?? 200
            HStack { Text("Порог удержания"); Spacer(); Text("\(ms) мс").monospacedDigit() }
            Slider(value:Binding(get:{Double(ms)},set:{m.settings.holdMilliseconds = Int(($0/50).rounded())*50}),in:50...1000)
        }
    }
    @ViewBuilder private var touch: some View {
        Toggle("Отклик на события",isOn:Binding(get:{m.settings.feedbackEnabled != false},set:{m.settings.feedbackEnabled = $0})).toggleStyle(.switch)
        HStack {
            Text("Сила").font(.headline)
            Spacer()
            Text("\(Int(power)) %")
            Button("Применить") { m.intensity(UInt8(power)) }.disabled(unavailable)
        }
        Slider(value:Binding(get:{power},set:{power = $0.rounded()}),in:0...100)
        Divider()
        feedbackRow(.left)
        feedbackRow(.right)
        holdOptions
        DisclosureGroup("Другие события",isExpanded:$more) {
            VStack(spacing:12) {
                ForEach([Feedback.middle,.back,.forward,.horizontal,.vertical,.app,.space,.dpi,.connected],id:\.self) { event in feedbackRow(event) }
            }.padding(.top,10)
        }
    }
}
