import Foundation
import IOKit.pwr_mgt

/// Manages a macOS power assertion preventing idle display sleep strictly while enabled.
public final class DisplaySleepGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var assertionID: IOPMAssertionID = 0
    private var isAssertionActive: Bool = false

    public init() {}

    deinit {
        deactivate()
    }

    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isAssertionActive
    }

    /// Synchronizes the display-sleep assertion with the desired state.
    @discardableResult
    public func setActive(_ active: Bool) -> Bool {
        if active {
            return activate()
        } else {
            deactivate()
            return true
        }
    }

    @discardableResult
    public func activate() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isAssertionActive {
            return true
        }
        var newID: IOPMAssertionID = 0
        let reason = "KeyShield is keeping the display awake while the keyboard is locked" as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &newID
        )
        if result == kIOReturnSuccess {
            assertionID = newID
            isAssertionActive = true
            return true
        }
        return false
    }

    public func deactivate() {
        lock.lock()
        let active = isAssertionActive
        let currentID = assertionID
        isAssertionActive = false
        assertionID = 0
        lock.unlock()

        if active {
            IOPMAssertionRelease(currentID)
        }
    }
}
