import Foundation
import IOKit

struct Mouse: Equatable {
    let profile: String?
    let name: String
    let transport: String
    let productID: Int
    let registryID: UInt64
    let senders: Set<UInt64>

    static func matching() -> CFDictionary {
        let properties: [String: Any] = [
            "IOProviderClass": "IOHIDDevice",
            "IOPropertyMatch": ["VendorID": 0x046d, "ProductID": 0xb042]
        ]
        return properties as CFDictionary
    }

    static func connected() -> [Mouse] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching(), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var mice = [Mouse]()
        while true {
            let device = IOIteratorNext(iterator)
            guard device != 0 else { break }
            defer { IOObjectRelease(device) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard property("VendorID") as? Int == 0x046d,
                  let name = property("Product") as? String,
                  name.localizedCaseInsensitiveContains("MX Master 4"),
                  let productID = property("ProductID") as? Int else { continue }
            var id: UInt64 = 0
            guard productID == 0xb042, IORegistryEntryGetRegistryEntryID(device, &id) == 0, id != 0 else { continue }
            var senders: Set<UInt64> = [id]
            var children: io_iterator_t = 0
            if IORegistryEntryCreateIterator(device, kIOServicePlane, 1, &children) == 0 {
                defer { IOObjectRelease(children) }
                while true {
                    let child = IOIteratorNext(children)
                    if child == 0 { break }
                    var childID: UInt64 = 0
                    if IORegistryEntryGetRegistryEntryID(child, &childID) == 0, childID != 0 { senders.insert(childID) }
                    IOObjectRelease(child)
                }
            }
            mice.append(Mouse(profile: Finish.profileKey(property("SerialNumber") as? String), name: name, transport: property("Transport") as? String ?? "HID", productID: productID, registryID: id, senders: senders))
        }
        return mice
    }

    // Optional macOS fallback when the selected BLE mouse (or its own HID
    // service) exposes a percentage to the registry. Never search by name
    // or walk upward into a controller shared by other devices.
    func systemBatteryPercent() -> Double? {
        guard productID == 0xb042,
              let match = IORegistryEntryIDMatching(registryID) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func percentage(_ entry: io_registry_entry_t) -> Double? {
            guard let property = IORegistryEntryCreateCFProperty(entry, "BatteryPercent" as CFString,
                                                                 kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  CFGetTypeID(property) == CFNumberGetTypeID(),
                  let number = property as? NSNumber, BatteryReader.percent(number.doubleValue) != nil
            else { return nil }
            return number.doubleValue
        }
        if let valid = percentage(service) { return valid }
        var values = Set<Double>()
        for id in senders where id != registryID {
            guard let childMatch = IORegistryEntryIDMatching(id) else { continue }
            let child = IOServiceGetMatchingService(kIOMainPortDefault, childMatch)
            guard child != 0 else { continue }
            if let value = percentage(child) { values.insert(value) }
            IOObjectRelease(child)
        }
        return values.count == 1 ? values.first : nil
    }
}

// Registry notifications don't open a device and do not require Input
// Monitoring. They only hint when to re-enumerate the supported VID/PID.
final class MouseWatcher {
    private var port: IONotificationPortRef?
    private var source: CFRunLoopSource?
    private var arrival: io_iterator_t = 0
    private var removal: io_iterator_t = 0
    var change: (() -> Void)?

    @discardableResult
    func start() -> Bool {
        stop()
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return false }
        self.port = port
        let callback: IOServiceMatchingCallback = { context, iterator in
            guard MouseWatcher.drain(iterator), let context else { return }
            Unmanaged<MouseWatcher>.fromOpaque(context).takeUnretainedValue().change?()
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        // Each call consumes its own matching dictionary. The initial drain
        // arms notifications and is separate from the controller's first scan.
        let a = IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, Mouse.matching(), callback, context, &arrival)
        let r = IOServiceAddMatchingNotification(port, kIOTerminatedNotification, Mouse.matching(), callback, context, &removal)
        guard a == KERN_SUCCESS, r == KERN_SUCCESS,
              let source = IONotificationPortGetRunLoopSource(port)?.takeUnretainedValue() else {
            stop()
            return false
        }
        _ = Self.drain(arrival)
        _ = Self.drain(removal)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }

    private static func drain(_ iterator: io_iterator_t) -> Bool {
        guard iterator != 0 else { return false }
        var nonEmpty = false
        while true {
            let item = IOIteratorNext(iterator)
            guard item != 0 else { return nonEmpty }
            nonEmpty = true
            IOObjectRelease(item)
        }
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        source = nil
        if arrival != 0 { IOObjectRelease(arrival); arrival = 0 }
        if removal != 0 { IOObjectRelease(removal); removal = 0 }
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    deinit { stop() }
}
