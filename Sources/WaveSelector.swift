import SwiftUI

struct WaveSelector: View {
    let title: String
    let event: Feedback
    let current: Int
    let choices: WaveMenu
    let unavailable: Bool
    let choose: (Int) -> Void
    let test: (UInt8) -> Void

    private func option(_ id: Int) -> some View {
        Button { choose(id) } label: {
            if current == id {
                Label(WaveMenu.name(id), systemImage: "checkmark")
            } else {
                Text(WaveMenu.name(id))
            }
        }
    }

    var body: some View {
        let playable = choices.playable(current)
        let name = WaveMenu.name(current)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Menu {
                    option(-1)
                    ForEach(choices.primary, id: \.self) { option(Int($0)) }
                    if !choices.other.isEmpty {
                        Divider()
                        Menu("Другие варианты") {
                            ForEach(choices.other, id: \.self) { option(Int($0)) }
                        }
                    }
                } label: {
                    Text(name).lineLimit(1).minimumScaleFactor(0.85)
                }
                .frame(width: 156)
                .accessibilityLabel(event.rawValue).accessibilityValue(name)
                Button { if let playable { test(playable) } } label: { Image(systemName: "play.fill") }
                    .disabled(unavailable || playable == nil)
                    .help("Проверить сигнал").accessibilityLabel("Проверить сигнал: \(event.rawValue)")
            }
            if current != -1 && playable == nil {
                Text("«\(name)» пока недоступен. Назначение сохранено.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
