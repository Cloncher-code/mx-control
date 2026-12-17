import Foundation

struct PendingMagSpeed: Codable, Equatable {
    var mode: MagSpeedMode = .automatic
    // nil means preserve the current hardware value, not send a guessed value.
    var threshold: UInt8?
    var force: UInt8?

    var valid: Bool {
        (threshold == nil || (mode == .automatic && (1...254).contains(threshold ?? 0))) &&
        (force == nil || (mode != .freeSpin && (1...100).contains(force ?? 0)))
    }

    func draft(for state: MagSpeedState) throws -> MagSpeedDraft {
        guard valid, force == nil || state.supportsForce else { throw MagSpeedError.invalid }
        var result = MagSpeedDraft(state)
        result.mode = mode
        if let threshold { result.threshold = threshold }
        if let force { result.force = force }
        return result
    }

    static let key = "magSpeed.pending.v1"
    static func load(_ defaults: UserDefaults = .standard) -> Self? {
        guard let data = defaults.data(forKey: key),
              let job = try? JSONDecoder().decode(Self.self, from: data), job.valid else { return nil }
        return job
    }

    static func save(_ job: Self?, _ defaults: UserDefaults = .standard) {
        if let job, job.valid, let data = try? JSONEncoder().encode(job) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

struct WheelSyncSchedule {
    private var start: TimeInterval?
    private var retries = RetrySchedule()
    var due: TimeInterval? { start ?? retries.due }

    mutating func trigger(at now: TimeInterval) {
        retries.reset()
        start = now + 0.6
    }

    mutating func started() {
        start = nil
        retries.started()
    }

    mutating func failed(at now: TimeInterval) {
        retries.failed(at: now, maxRetries: 2)
    }

    mutating func stop() { self = Self() }
}

enum AppPreferencesReset {
    static func apply(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: Settings.key)
        defaults.removeObject(forKey: Presentation.menuKey)
        PendingMagSpeed.save(nil, defaults)
        for key in defaults.dictionaryRepresentation().keys {
            let hashPrefix = "finish."
            let variantPrefix = "b042.variant."
            let isFinish = key.hasPrefix(hashPrefix) &&
                Data(base64Encoded: String(key.dropFirst(hashPrefix.count)))?.count == 32
            let isVariant = key.hasPrefix(variantPrefix) &&
                UInt8(key.dropFirst(variantPrefix.count)).map { $0 > 0 } == true
            if isFinish || isVariant { defaults.removeObject(forKey: key) }
        }
        // Keep the salt, migration guard, onboarding, and all OS permissions.
    }
}
