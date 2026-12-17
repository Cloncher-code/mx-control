import Foundation

// Capture only input types that can produce an enabled feature. Keep the two
// wheel sources as a compatibility fallback when a device omits HID sender ID.
struct InputDemand: Equatable {
    struct Kind: OptionSet {
        let rawValue: UInt16
        static let leftDown = Kind(rawValue: 1 << 0)
        static let leftUp = Kind(rawValue: 1 << 1)
        static let rightDown = Kind(rawValue: 1 << 2)
        static let rightUp = Kind(rawValue: 1 << 3)
        static let otherDown = Kind(rawValue: 1 << 4)
        static let otherUp = Kind(rawValue: 1 << 5)
        static let otherDrag = Kind(rawValue: 1 << 6)
        static let scroll = Kind(rawValue: 1 << 7)
        static let leftDrag = Kind(rawValue: 1 << 8)
        static let rightDrag = Kind(rawValue: 1 << 9)
    }
    let kinds: Kind
    let modifying: Bool
    let canModifySource: Bool
    let wheels: Set<Feedback>
    let appFeedback: Bool
    let spaceFeedback: Bool

    init(settings: Settings, access: PermissionAccess, connected: Bool, supports: [UInt8]?,
         firmwareButtons: Set<Int> = []) {
        func vibration(_ event: Feedback) -> Bool {
            guard connected, access.monitoring, settings.feedbackEnabled != false else { return false }
            return settings.playableWave(event, supported: supports) != nil
        }

        let canEdit = connected && access.modifying
        canModifySource = canEdit
        let remapping = canEdit && (2...6).contains { !firmwareButtons.contains($0) && settings.action($0) != .original }
        let scaling = canEdit && settings.hasScrollAdjustments
        var types: Kind = []
        if vibration(.left) { types.insert(.leftDown) }
        if vibration(.right) { types.insert(.rightDown) }
        if vibration(.hold) { types.formUnion([.leftDown, .leftUp, .leftDrag, .rightDown, .rightUp, .rightDrag]) }
        if remapping { types.formUnion([.otherDown, .otherUp, .otherDrag]) }
        if [2, 3, 4].contains(where: { key in
            !firmwareButtons.contains(key) && (Feedback.clicks[key].map(vibration) ?? false)
        }) { types.insert(.otherDown) }
        let axes = Set([Feedback.vertical, .horizontal].filter(vibration))
        if scaling || !axes.isEmpty { types.insert(.scroll) }
        kinds = types
        modifying = remapping || scaling
        wheels = axes
        appFeedback = vibration(.app)
        spaceFeedback = vibration(.space)
    }
}
