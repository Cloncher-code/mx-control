import Foundation
import IOKit.hid

// macOS sometimes omits the private CG -> HID association. A non-exclusive,
// device-scoped value listener keeps wheel haptics working in that case without
// accepting unknown CGEvents (e.g. another mouse or a trackpad). Both feeds
// share the one PulseGate. No keyboard, pointer, or button values are requested.
final class WheelMonitor {
    private var device: IOHIDDevice?
    private var registry: UInt64?
    private var axes = Set<Feedback>()
    var buzz: ((Feedback) -> Void)?

    func update(_ mouse: Mouse?, axes: Set<Feedback>) {
        guard !axes.isEmpty else { stop(); return }
        guard registry != mouse?.registryID || self.axes != axes else { return }
        stop()
        guard let mouse, mouse.productID == 0xb042,
              let match = IORegistryEntryIDMatching(mouse.registryID) else { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        guard let hid = IOHIDDeviceCreate(kCFAllocatorDefault, service), IOHIDDeviceOpen(hid, 0) == 0 else { return }
        registry = mouse.registryID
        device = hid
        self.axes = axes
        var elements = [[String: Int]]()
        if axes.contains(.vertical) { elements.append([kIOHIDElementUsagePageKey: 0x01, kIOHIDElementUsageKey: 0x38]) }
        if axes.contains(.horizontal) { elements.append([kIOHIDElementUsagePageKey: 0x0c, kIOHIDElementUsageKey: 0x238]) }
        IOHIDDeviceSetInputValueMatchingMultiple(hid, elements as CFArray)
        IOHIDDeviceRegisterInputValueCallback(hid, { ctx, status, _, value in
            guard status == 0, let ctx else { return }
            let owner = Unmanaged<WheelMonitor>.fromOpaque(ctx).takeUnretainedValue()
            let element = IOHIDValueGetElement(value)
            guard let current = owner.device, IOHIDElementGetDevice(element) === current,
                  let event = MouseInput.axis(page: IOHIDElementGetUsagePage(element),
                                               usage: IOHIDElementGetUsage(element),
                                               delta: IOHIDValueGetIntegerValue(value)),
                  owner.axes.contains(event) else { return }
            owner.buzz?(event)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    func stop() {
        guard let device else { return }
        self.device = nil
        registry = nil
        axes.removeAll()
        IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, 0)
    }

    deinit { stop() }
}
