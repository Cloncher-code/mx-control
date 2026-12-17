import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

enum Finish: String, CaseIterable {
    case white = "Белая", graphite = "Графитовая"

    #if canImport(CryptoKit)
    static func profileKey(_ serial: String?, defaults: UserDefaults = .standard) -> String? {
        profileKey(serial, defaults: defaults) { Data(SHA256.hash(data: $0)) }
    }
    #endif

    // The test runner supplies the hash on platforms without CryptoKit.
    // The buffered identity, salting, encoding and storage logic is shared.
    static func profileKey(_ serial: String?, defaults: UserDefaults, digest: (Data) -> Data) -> String? {
        guard let serial = serial?.trimmingCharacters(in:.whitespacesAndNewlines).uppercased(),
              !serial.isEmpty, serial.contains(where: { $0 != "0" }) else { return nil }
        let salt = defaults.string(forKey:"finish.salt") ?? UUID().uuidString
        if defaults.string(forKey:"finish.salt") == nil { defaults.set(salt,forKey:"finish.salt") }
        let hash = digest(Data((salt + ":" + serial).utf8))
        return "finish." + hash.base64EncodedString()
    }

    static func resolve(key: String?, variant: UInt8?, defaults: UserDefaults = .standard) -> Finish {
        if let key, let value = defaults.string(forKey:key), let saved = Finish(rawValue:value) { return saved }
        if let variant, variant > 0, let value = defaults.string(forKey:"b042.variant.\(variant)"),
           let learned = Finish(rawValue:value) { return learned }
        return .white
    }

    func remember(key:String?,variant:UInt8?,defaults:UserDefaults = .standard) {
        if let key { defaults.set(rawValue,forKey:key) }
        if let variant, variant > 0 { defaults.set(rawValue,forKey:"b042.variant.\(variant)") }
    }
}
