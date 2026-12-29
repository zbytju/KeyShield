import Foundation

/// Persisted user preferences for KeyShield.
public struct KeyShieldPreferences: Equatable, Sendable {
    public var keepDisplayAwakeWhileLocked: Bool
    public var autoUnlockOnSleepOrLock: Bool

    public init(
        keepDisplayAwakeWhileLocked: Bool = true,
        autoUnlockOnSleepOrLock: Bool = true
    ) {
        self.keepDisplayAwakeWhileLocked = keepDisplayAwakeWhileLocked
        self.autoUnlockOnSleepOrLock = autoUnlockOnSleepOrLock
    }
}

/// Thin UserDefaults persistence wrapper with explicit defaults.
public final class PreferencesStore {
    public enum Keys {
        public static let keepDisplayAwakeWhileLocked = "keyshield.keepDisplayAwakeWhileLocked"
        public static let autoUnlockOnSleepOrLock = "keyshield.autoUnlockOnSleepOrLock"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> KeyShieldPreferences {
        let keepAwake: Bool
        if defaults.object(forKey: Keys.keepDisplayAwakeWhileLocked) == nil {
            keepAwake = true
        } else {
            keepAwake = defaults.bool(forKey: Keys.keepDisplayAwakeWhileLocked)
        }

        let autoUnlock: Bool
        if defaults.object(forKey: Keys.autoUnlockOnSleepOrLock) == nil {
            autoUnlock = true
        } else {
            autoUnlock = defaults.bool(forKey: Keys.autoUnlockOnSleepOrLock)
        }

        return KeyShieldPreferences(
            keepDisplayAwakeWhileLocked: keepAwake,
            autoUnlockOnSleepOrLock: autoUnlock
        )
    }

    public func save(_ prefs: KeyShieldPreferences) {
        defaults.set(prefs.keepDisplayAwakeWhileLocked, forKey: Keys.keepDisplayAwakeWhileLocked)
        defaults.set(prefs.autoUnlockOnSleepOrLock, forKey: Keys.autoUnlockOnSleepOrLock)
    }
}
