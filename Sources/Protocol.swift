import Foundation
import IOKit.hid

final class Link {
    let device: IOHIDDevice
    var onPacket: (([UInt8]) -> Void)?
    private let channel: HIDChannel
    private var pending: HIDRequest?
    private let buffer: UnsafeMutablePointer<UInt8>
    private let allowsRequest: () -> Bool
    private var features = [UInt16: UInt8]()

    init(_ mouse: Mouse, channel: HIDChannel = .commands, allowsRequest: @escaping () -> Bool = { true }) throws {
        guard allowsRequest() else { throw LinkError.absent }
        self.channel = channel
        self.allowsRequest = allowsRequest
        guard mouse.productID == 0xb042,
              let match = IORegistryEntryIDMatching(mouse.registryID) else { throw LinkError.absent }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard service != 0 else { throw LinkError.absent }
        defer { IOObjectRelease(service) }
        guard let hid = IOHIDDeviceCreate(kCFAllocatorDefault, service) else { throw LinkError.absent }
        let result = IOHIDDeviceOpen(hid, 0)
        guard result == 0 else { throw LinkError.access(result) }
        device = hid
        buffer = .allocate(capacity: 64)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 64, { ctx, status, _, _, id, bytes, count in
            guard status == 0, id == 17, count == 20, let ctx else { return }
            let link = Unmanaged<Link>.fromOpaque(ctx).takeUnretainedValue()
            guard link.pending != nil || link.onPacket != nil else { return }
            let packet = Array(UnsafeBufferPointer(start: bytes, count: count))
            if HIDRequest.isNotification(packet) { link.onPacket?(packet); return }
            link.pending?.accept(packet)
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
    }

    deinit {
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(device, 0)
        buffer.deallocate()
    }

    func request(_ index: UInt8, _ function: UInt8, _ args: [UInt8] = []) throws -> [UInt8] {
        guard index != 0xff, function < 16, args.count <= 16 else { throw LinkError.unsupported }
        guard allowsRequest() else { throw LinkError.absent }
        let request = channel.next(index, function)
        pending = request
        defer { pending = nil }
        let packet = request.header + args + [UInt8](repeating: 0, count: 16-args.count)
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 17, packet, 20)
        guard result == 0 else { throw LinkError.access(result) }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        while pending?.reply == nil {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            let reason = CFRunLoopRunInMode(.defaultMode, remaining, true)
            if reason == .finished || reason == .timedOut { break }
        }
        guard let reply = pending?.reply else { throw LinkError.timeout }
        if reply[2] == 255 { throw LinkError.rejected(reply[5]) }
        return Array(reply.dropFirst(4))
    }

    func feature(_ number: UInt16) throws -> UInt8 {
        if let index = features[number] { return index }
        let index = try request(0, 0, [UInt8(number >> 8),UInt8(truncatingIfNeeded: number)])[0]
        guard index > 0, index != 0xff else { throw LinkError.unsupported }
        features[number] = index
        return index
    }

    func dpi() throws -> Int {
        let index = try feature(0x2201)
        return try DPIWire.read { try self.request(index, $0, $1) }
    }
    func apply(_ value: Int) throws {
        guard DPI.valid(value) else { throw LinkError.unsupported }
        let index = try feature(0x2201)
        try DPIWire.apply(value) { try self.request(index, $0, $1) }
    }
    func battery(_ featureID: UInt16, _ function: UInt8) throws -> [UInt8] {
        try request(feature(featureID), function)
    }
    func play(_ wave: UInt8) throws {
        _ = try request(feature(0x19b0), 4, [wave])
    }
}
