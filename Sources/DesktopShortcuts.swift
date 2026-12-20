import Foundation

struct KeyFlags: OptionSet {
    let rawValue: UInt64
    // CGEventFlags / NX device-independent modifier mask bits. Bridge only in
    // the macOS adapter; Linux exercises the same persisted hotkey parser.
    static let shift = KeyFlags(rawValue: 1 << 17)
    static let control = KeyFlags(rawValue: 1 << 18)
    static let option = KeyFlags(rawValue: 1 << 19)
    static let command = KeyFlags(rawValue: 1 << 20)
    static let numericPad = KeyFlags(rawValue: 1 << 21)
    static let fn = KeyFlags(rawValue: 1 << 23)
}


// A read-only view of the three symbolic shortcuts. The preference schema is
// not an Apple API; use the documented defaults only when an entry is absent,
// never when the user has disabled it or its data cannot be interpreted.
struct DesktopShortcuts: Equatable {
    struct Key: Equatable {
        let code: UInt16
        let flags: KeyFlags
    }
    struct Stroke: Equatable {
        let code: UInt16
        let down: Bool
        let flags: KeyFlags
    }

    private let keys: [Action: Key]
    var canSwitch: Bool { keys[.left] != nil || keys[.right] != nil }
    func key(_ action: Action) -> Key? { keys[action] }

    init(_ records: [String: Any] = [:]) {
        var result = [Action: Key]()
        let standard: [(Action, String, Key)] = [
            (.left, "79", Key(code: 123, flags: .control)),
            (.right, "81", Key(code: 124, flags: .control)),
            (.overview, "32", Key(code: 126, flags: .control)),
            (.appWindows, "33", Key(code: 125, flags: .control)),
            (.showDesktop, "36", Key(code: 103, flags: []))
        ]
        for (action, id, initial) in standard {
            if let record = records[id] {
                guard let entry = record as? [String: Any],
                      (entry["enabled"] as? NSNumber)?.boolValue == true else { continue }
                if let data = entry["value"] {
                    guard let map = data as? [String: Any], map["type"] as? String == "standard",
                          let p = map["parameters"] as? [Int], p.count == 3,
                          (0..<128).contains(p[1]), !(54...63).contains(p[1]),
                          let raw = UInt64(exactly: p[2]) else { continue }
                    let flags = KeyFlags(rawValue: raw)
                    let valid: KeyFlags = [.command, .shift, .control, .option, .fn, .numericPad]
                    guard flags.isSubset(of: valid),
                          !flags.intersection([.command, .control, .option]).isEmpty ||
                            Self.functionKeys.contains(UInt16(p[1])) else { continue }
                    result[action] = Key(code: UInt16(p[1]), flags: flags)
                    continue
                }
            }
            result[action] = initial
        }
        keys = result
    }

    static let functionKeys: Set<UInt16> =
        [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    private static let modifiers: [(UInt16, KeyFlags)] =
        [(59, .control), (58, .option), (56, .shift), (55, .command)]

    func strokes(_ action: Action, held: KeyFlags) -> [Stroke] {
        guard let key = keys[action] else { return [] }
        return Self.strokes(key, held: held)
    }

    static func strokes(_ key: Key, held: KeyFlags) -> [Stroke] {
        let physical = held.intersection([.control, .option, .shift, .command, .fn])
        // Don't release a physical key or send a different command under an
        // unrelated modifier the user is holding.
        guard physical.isSubset(of: key.flags) else { return [] }
        var result = [Stroke]()
        var flags = physical
        let added = Self.modifiers.filter { key.flags.contains($0.1) && !physical.contains($0.1) }
        for (code, bit) in added {
            flags.insert(bit)
            result.append(Stroke(code: code, down: true, flags: flags))
        }
        var main = key.flags
        if (123...126).contains(key.code) { main.formUnion([.fn, .numericPad]) }
        if Self.functionKeys.contains(key.code) { main.insert(.fn) }
        result.append(Stroke(code: key.code, down: true, flags: main))
        result.append(Stroke(code: key.code, down: false, flags: main))
        for (code, bit) in added.reversed() {
            flags.remove(bit)
            result.append(Stroke(code: code, down: false, flags: flags))
        }
        return result
    }
}

struct CustomShortcut: Codable, Equatable {
    let code: UInt16
    let modifiers: UInt64
    let label: String
    static let supported: KeyFlags = [.control, .option, .shift, .command]

    var isValid: Bool {
        let flags = KeyFlags(rawValue: modifiers)
        // 54–63 are modifier-only key codes; 127 is not an ordinary key.
        return code < 127 && !(54...63).contains(code) && flags.isSubset(of: Self.supported)
            && !label.isEmpty && label.count <= 12
            && label.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .privateUse
            }
    }

    var caption: String {
        let bits = KeyFlags(rawValue: modifiers)
        return [(KeyFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { bits.contains($0.0) }.map { $0.1 }.joined() + label
    }

    func strokes(held: KeyFlags) -> [DesktopShortcuts.Stroke] {
        guard isValid else { return [] }
        return DesktopShortcuts.strokes(.init(code: code, flags: KeyFlags(rawValue: modifiers)), held: held)
    }
}


struct ShortcutDraft {
    enum EventResult: Equatable { case passThrough, consumed }
    enum SpecialKey: UInt16, CaseIterable {
        case tab = 48, escape = 53
        var label: String { self == .tab ? "Tab" : "Esc" }
    }

    private(set) var listening = true
    private(set) var candidate: CustomShortcut?
    private(set) var invalid = false

    init(existing: CustomShortcut?) { candidate = existing?.isValid == true ? existing : nil }

    var savable: CustomShortcut? { listening ? nil : candidate }

    mutating func recordAgain() { listening = true; invalid = false }

    // Only heard in the active sheet. Leave Tab/Esc available for focus
    // and cancellation; the explicit menu can assign either as a key.
    mutating func receive(code: UInt16, modifiers: UInt64, label: String,
                          repeated: Bool = false) -> EventResult {
        guard listening else { return .passThrough }
        let flags = modifiers & CustomShortcut.supported.rawValue
        if flags == 0, SpecialKey(rawValue: code) != nil { return .passThrough }
        guard !repeated else { return .consumed }
        capture(CustomShortcut(code: code, modifiers: flags, label: label))
        return .consumed
    }

    mutating func choose(_ key: SpecialKey) {
        guard listening else { return }
        capture(CustomShortcut(code: key.rawValue, modifiers: 0, label: key.label))
    }

    private mutating func capture(_ value: CustomShortcut) {
        guard value.isValid else { invalid = true; return }
        candidate = value
        invalid = false
        listening = false
    }
}
