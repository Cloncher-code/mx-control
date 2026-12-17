import SwiftUI

struct MagSpeedPanel: View {
    @ObservedObject var model: Controller
    @State private var draft: MagSpeedDraft?
    @State private var detailsExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.pendingMagSpeed != nil || model.mouse == nil || !model.monitoring || model.magSpeedError != nil {
                OfflineMagSpeedPanel(model: model)
            } else if let state = model.magSpeed, let draft {
                controls(state, draft)
                    .disabled(model.busy || !model.monitoring)
            } else {
                Text(model.magSpeedError ?? explanation)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            resetDraft(model.magSpeed)
            model.showMagSpeed(true)
        }
        .onDisappear { model.showMagSpeed(false) }
        .onChange(of: model.magSpeed) { _, state in resetDraft(state) }
    }

    private var explanation: String {
        if model.mouse == nil { return "Подключите MX Master 4, чтобы настроить режим." }
        if !model.monitoring { return "Разрешите мониторинг ввода, чтобы прочитать режим колеса." }
        if model.busy { return "Читаю настройки колеса…" }
        return "Настройки колеса пока недоступны."
    }

    private func resetDraft(_ state: MagSpeedState?) {
        draft = state.map { MagSpeedDraft($0) }
    }

    private func controls(_ state: MagSpeedState, _ snapshot: MagSpeedDraft) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Режим прокрутки", selection: Binding(
                get: { draft?.mode ?? snapshot.mode },
                set: { draft?.mode = $0 }
            )) {
                ForEach(MagSpeedMode.allCases.filter { $0 != .automatic || state.thresholdEditable }) {
                    Text($0.title).tag($0)
                }
            }.labelsHidden().accessibilityLabel("Режим прокрутки")
            if snapshot.mode != .freeSpin,
               snapshot.mode == .automatic || (snapshot.force ?? state.defaultForce) != nil {
                DisclosureGroup(snapshot.mode == .automatic ? "Порог и сопротивление" : "Сопротивление щелчков",
                                isExpanded: $detailsExpanded) {
                    VStack(alignment: .leading, spacing: 9) {
                        if snapshot.mode == .automatic {
                            adjustable("Порог переключения", value: Binding(
                                get: { Double(draft?.threshold ?? snapshot.threshold) },
                                set: { draft?.threshold = UInt8($0) }
                            ), in: 1...254, suffix: "")
                            .help("Меньше порог — легче перейти к свободному вращению.")
                        }
                        if let force = snapshot.force ?? state.defaultForce {
                            adjustable("Сопротивление щелчков", value: Binding(
                                get: { Double(draft?.force ?? force) },
                                set: { draft?.force = UInt8($0) }
                            ), in: 1...100, suffix: "%")
                        }
                    }.padding(.top, 6)
                }
            }
            if ((try? snapshot.payload(from: state)) ?? [0, 0, 0]) != [0, 0, 0] {
                HStack {
                    Button("Отменить") { resetDraft(state) }
                    Spacer()
                    Button("Применить") { model.applyMagSpeed(snapshot, expected: state) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func adjustable(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, suffix: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.0f", value.wrappedValue) + suffix).monospacedDigit()
            }
            Slider(value: value, in: range, step: 1).accessibilityLabel(title)
        }
    }
}

private struct OfflineMagSpeedPanel: View {
    @ObservedObject var model: Controller
    @State private var plan = PendingMagSpeed()
    @State private var advanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            Picker("Режим прокрутки", selection: Binding(
                get: { plan.mode },
                set: { mode in
                    plan.mode = mode
                    if mode != .automatic { plan.threshold = nil }
                    if mode == .freeSpin { plan.force = nil }
                }
            )) {
                ForEach(MagSpeedMode.allCases) { Text($0.title).tag($0) }
            }
            if plan.mode != .freeSpin {
                DisclosureGroup("Дополнительно", isExpanded: $advanced) {
                    VStack(alignment: .leading, spacing: 8) {
                        if plan.mode == .automatic {
                            Toggle("Задать порог переключения", isOn: Binding(
                                get: { plan.threshold != nil },
                                set: { plan.threshold = $0 ? (model.magSpeed?.autoThreshold ?? 16) : nil }
                            ))
                            if let threshold = plan.threshold {
                                offlineSlider("Порог", value: Binding(
                                    get: { Double(plan.threshold ?? threshold) },
                                    set: { plan.threshold = UInt8($0) }
                                ), range: 1...254)
                            }
                        }
                        if model.magSpeed?.supportsForce != false {
                            Toggle("Задать сопротивление щелчков", isOn: Binding(
                                get: { plan.force != nil },
                                set: { plan.force = $0 ? (model.magSpeed?.initialForce ?? 50) : nil }
                            ))
                            if let force = plan.force {
                                offlineSlider("Сопротивление, %", value: Binding(
                                    get: { Double(plan.force ?? force) },
                                    set: { plan.force = UInt8($0) }
                                ), range: 1...100)
                            }
                        }
                    }.padding(.top, 5)
                }
            }
            if let failure = model.magSpeedSyncError ?? model.magSpeedError {
                Text(failure).font(.caption).foregroundStyle(.secondary)
                if model.pendingMagSpeed == nil, model.mouse != nil, model.monitoring {
                    Button("Повторить чтение") { model.refreshMagSpeed() }
                }
            }
            HStack {
                if model.pendingMagSpeed != nil {
                    Button("Отменить отложенное") { model.clearPendingMagSpeed() }
                }
                Spacer()
                if model.pendingMagSpeed == plan, model.mouse != nil, model.monitoring, model.magSpeedSyncError != nil {
                    Button("Повторить") { model.retryPendingMagSpeed() }
                } else {
                    Button(model.mouse == nil || !model.monitoring ? "Сохранить до подключения" : "Сохранить") {
                        model.savePendingMagSpeed(plan)
                    }.buttonStyle(.borderedProminent)
                        .disabled(!plan.valid || model.pendingMagSpeed == plan)
                }
            }
        }
        .disabled(model.busy)
        .onAppear { plan = model.pendingMagSpeed ?? PendingMagSpeed() }
        .onChange(of: model.pendingMagSpeed) { _, pending in plan = pending ?? PendingMagSpeed() }
    }

    private var subtitle: String {
        if model.pendingMagSpeed != nil {
            if model.mouse == nil { return "Сохранено. Применится после подключения MX Master 4." }
            if !model.monitoring { return "Сохранено. Ожидается разрешение «Мониторинг ввода»." }
            if model.magSpeedSyncError != nil { return "Не применилось. Настройка осталась сохранённой." }
            return "Сохранено. Ожидается подтверждение от мыши."
        }
        if !model.monitoring && model.mouse != nil {
            return "Настройку можно сохранить. Она применится, когда будет доступен мониторинг ввода."
        }
        return "Выберите режим сейчас. Он применится, когда мышь станет доступна."
    }

    private func offlineSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title + ": " + String(format: "%.0f", value.wrappedValue)).font(.caption)
            Slider(value: value, in: range, step: 1).accessibilityLabel(title)
        }
    }
}
