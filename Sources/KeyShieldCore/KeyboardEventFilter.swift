import Foundation
import CoreGraphics

/// System-defined event type raw value (`NX_SYSDEFINED` = 14).
public let kKeyShieldSystemDefinedEventRawValue: UInt32 = 14

/// Auxiliary control buttons subtype (`NX_SUBTYPE_AUX_CONTROL_BUTTONS` = 8),
/// covering brightness, volume, mute, media playback, keyboard backlight, etc.
public let kKeyShieldAuxControlButtonsSubtype: Int16 = 8

/// Normalized metadata extracted from a `CGEvent` for pure, testable filtering.
public struct KeyboardEventDescriptor: Equatable, Sendable {
    public let eventTypeRawValue: UInt32
    public let isAutorepeat: Bool
    public let modifierFlags: UInt64
    public let systemDefinedSubtype: Int16?
    public let systemDefinedData1: Int?

    public init(
        eventTypeRawValue: UInt32,
        isAutorepeat: Bool = false,
        modifierFlags: UInt64 = 0,
        systemDefinedSubtype: Int16? = nil,
        systemDefinedData1: Int? = nil
    ) {
        self.eventTypeRawValue = eventTypeRawValue
        self.isAutorepeat = isAutorepeat
        self.modifierFlags = modifierFlags
        self.systemDefinedSubtype = systemDefinedSubtype
        self.systemDefinedData1 = systemDefinedData1
    }
}

/// Filtering decision for a single intercepted input event.
public struct FilterDecision: Equatable, Sendable {
    /// `true` when the event must be swallowed (return `nil` from `CGEventTap`).
    public let shouldSwallow: Bool
    /// `true` when this event counts as a new user/object keypress toward blocked statistics.
    public let shouldCountAsPress: Bool

    public init(shouldSwallow: Bool, shouldCountAsPress: Bool) {
        self.shouldSwallow = shouldSwallow
        self.shouldCountAsPress = shouldCountAsPress
    }
}

/// Mask of physical keyboard modifier bits we track for `flagsChanged` press detection.
private let trackedModifierMask: UInt64 =
    CGEventFlags.maskAlphaShift.rawValue |
    CGEventFlags.maskShift.rawValue |
    CGEventFlags.maskControl.rawValue |
    CGEventFlags.maskAlternate.rawValue |
    CGEventFlags.maskCommand.rawValue |
    CGEventFlags.maskSecondaryFn.rawValue

/// Stateful, pure event classifier that decides which events to swallow while locked
/// and counts discrete keypresses without inflating counts on continuous key-repeat.
public struct KeyboardEventFilter: Sendable {
    public private(set) var lastObservedModifiers: UInt64 = 0
    public private(set) var blockedPressCount: Int = 0
    public private(set) var totalSwallowedEventCount: Int = 0

    public init() {}

    /// Resets session counters and modifier tracking when entering a new lock session.
    public mutating func resetSession() {
        lastObservedModifiers = 0
        blockedPressCount = 0
        totalSwallowedEventCount = 0
    }

    /// Evaluates an event while locked. Returns whether to swallow it and updates statistics.
    public mutating func evaluate(_ descriptor: KeyboardEventDescriptor) -> FilterDecision {
        switch descriptor.eventTypeRawValue {
        case CGEventType.keyDown.rawValue:
            totalSwallowedEventCount += 1
            let shouldCount = !descriptor.isAutorepeat
            if shouldCount {
                blockedPressCount += 1
            }
            return FilterDecision(shouldSwallow: true, shouldCountAsPress: shouldCount)

        case CGEventType.keyUp.rawValue:
            totalSwallowedEventCount += 1
            return FilterDecision(shouldSwallow: true, shouldCountAsPress: false)

        case CGEventType.flagsChanged.rawValue:
            totalSwallowedEventCount += 1
            let currentMods = descriptor.modifierFlags & trackedModifierMask
            let newlyPressed = currentMods & ~lastObservedModifiers
            lastObservedModifiers = currentMods
            let shouldCount = newlyPressed != 0
            if shouldCount {
                blockedPressCount += 1
            }
            return FilterDecision(shouldSwallow: true, shouldCountAsPress: shouldCount)

        case kKeyShieldSystemDefinedEventRawValue:
            // Only swallow auxiliary keyboard/media control keys (brightness, volume, media, etc.).
            // Leave unrelated system-defined events (such as auxiliary mouse buttons) untouched.
            guard descriptor.systemDefinedSubtype == kKeyShieldAuxControlButtonsSubtype else {
                return FilterDecision(shouldSwallow: false, shouldCountAsPress: false)
            }
            totalSwallowedEventCount += 1
            let shouldCount = Self.isAuxControlKeyDownNonRepeat(data1: descriptor.systemDefinedData1)
            if shouldCount {
                blockedPressCount += 1
            }
            return FilterDecision(shouldSwallow: true, shouldCountAsPress: shouldCount)

        default:
            return FilterDecision(shouldSwallow: false, shouldCountAsPress: false)
        }
    }

    /// Parses macOS `NX_SUBTYPE_AUX_CONTROL_BUTTONS` `data1` bit layout:
    /// - bits 16..31: key code (e.g. volume up/down, brightness up/down, play/pause)
    /// - bits 8..15: key state (`0x0A` = keyDown, `0x0B` = keyUp)
    /// - bit 0: repeat flag (`1` = autorepeat)
    public static func isAuxControlKeyDownNonRepeat(data1: Int?) -> Bool {
        guard let data1 else { return false }
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isRepeat = (keyFlags & 0x0001) != 0
        return keyState == 0x0A && !isRepeat
    }
}
