import Foundation

enum DPI {
    static let minimum = 200
    static let maximum = 8000
    static let step = 50
    static let marks = [200, 800, 1600, 3200, 6400, 8000]
    static func clamp(_ value: Int) -> Int { min(maximum, max(minimum, value)) }
    static func nearest(_ n: Int) -> Int { ((clamp(n) + step / 2) / step) * step }
    static func valid(_ n: Int) -> Bool { n == nearest(n) }
    static func parse(_ text: String) -> Int? { Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }

    static func position(_ value: Int) -> Double {
        sqrt(Double(clamp(value) - minimum) / Double(maximum - minimum))
    }
    static func target(fraction: Double, width: Double) -> Int? {
        guard fraction.isFinite, width.isFinite, width > 0 else { return nil }
        let x = min(1.0, max(0.0, fraction))
        if let nearestMark = marks.min(by: { abs(position($0) - x) < abs(position($1) - x) }),
           abs(position(nearestMark) - x) * width < 3 {
            return nearestMark
        }
        let continuous = Double(minimum) + x * x * Double(maximum - minimum)
        return nearest(Int(continuous.rounded()))
    }
}

enum DPIWire {
    typealias Request = (UInt8, [UInt8]) throws -> [UInt8]

    static func read(_ request: Request) throws -> Int {
        let data = try request(2, [])
        guard data.count >= 3, data[0] == 0 else { throw LinkError.mismatch }
        let dpi = Int(data[1]) << 8 | Int(data[2])
        guard (DPI.minimum...DPI.maximum).contains(dpi) else { throw LinkError.mismatch }
        return dpi
    }

    static func apply(_ dpi: Int, _ request: Request) throws {
        guard DPI.valid(dpi) else { throw LinkError.unsupported }
        _ = try request(3, [0, UInt8(dpi >> 8), UInt8(truncatingIfNeeded: dpi)])
        guard try read(request) == dpi else { throw LinkError.mismatch }
    }
}


enum HapticStrengthWire {
    typealias Request = (UInt8, [UInt8]) throws -> [UInt8]

    static func decode(_ data: [UInt8]) throws -> UInt8 {
        guard data.count >= 2 else { throw LinkError.mismatch }
        if data[0] & 1 == 0 { return 0 }
        guard data[1] <= 100 else { throw LinkError.mismatch }
        return data[1]
    }

    static func reconcile(_ target: UInt8?, _ request: Request) throws -> UInt8 {
        let config = try request(1, [])
        let current = try decode(config)
        guard let target, current != target else { return current }
        guard target <= 100 else { throw LinkError.unsupported }
        let flags = target == 0 ? config[0] & 0xfe : config[0] | 1
        _ = try request(2, [flags, target])
        guard try decode(request(1, [])) == target else { throw LinkError.mismatch }
        return target
    }
}
