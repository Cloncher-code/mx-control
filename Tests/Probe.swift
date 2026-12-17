import Foundation
@main struct Probe {
    static func main() {
        guard let mouse = Mouse.connected().first else { print("Offline"); return }
        print("MX Master 4 подключена")
        do {
            let link = try Link(mouse)
            print("DPI", try link.dpi())
            print("Steps",try link.request(link.feature(0x2201),1))
            print("Haptic index", try link.feature(0x19b0))
            print("Capabilities",try link.request(link.feature(0x19b0),0))
            let battery = BatteryReader.read(link.battery, systemPercent: mouse.systemBatteryPercent)
            print(battery?.detail ?? "Заряд недоступен")
        } catch { print(error.localizedDescription) }
    }
}
