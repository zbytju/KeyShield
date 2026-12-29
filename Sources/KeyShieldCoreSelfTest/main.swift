import Foundation
import CoreGraphics
import KeyShieldCore

private var passedCount = 0
private var failedCount = 0

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
    if condition() {
        passedCount += 1
    } else {
        failedCount += 1
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
    }
}

private func runEventFilterTests() {
    var filter = KeyboardEventFilter()

    // 1. Standard keyDown is swallowed and counted
    let d1 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.keyDown.rawValue,
        isAutorepeat: false
    ))
    expect(d1 == FilterDecision(shouldSwallow: true, shouldCountAsPress: true), "Normal keyDown should swallow and count")
    expect(filter.blockedPressCount == 1, "blockedPressCount should be 1")

    // 2. Autorepeat keyDown (e.g. tablet resting continuously on key) is swallowed but NOT double-counted
    let d2 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.keyDown.rawValue,
        isAutorepeat: true
    ))
    expect(d2 == FilterDecision(shouldSwallow: true, shouldCountAsPress: false), "Autorepeat keyDown should swallow without incrementing press count")
    expect(filter.blockedPressCount == 1, "blockedPressCount should stay 1 after autorepeat")
    expect(filter.totalSwallowedEventCount == 2, "totalSwallowedEventCount should be 2")

    // 3. keyUp is swallowed and NOT counted
    let d3 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.keyUp.rawValue
    ))
    expect(d3 == FilterDecision(shouldSwallow: true, shouldCountAsPress: false), "keyUp should swallow without incrementing")
    expect(filter.blockedPressCount == 1, "blockedPressCount should stay 1 after keyUp")

    // 4. Modifier press (Shift down) swallows and counts once; Shift up swallows without counting
    let d4 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.flagsChanged.rawValue,
        modifierFlags: CGEventFlags.maskShift.rawValue
    ))
    expect(d4 == FilterDecision(shouldSwallow: true, shouldCountAsPress: true), "Modifier press should swallow and count")
    expect(filter.blockedPressCount == 2, "blockedPressCount should be 2 after Shift down")

    // Adding Command while Shift still held counts once
    let d5 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.flagsChanged.rawValue,
        modifierFlags: CGEventFlags.maskShift.rawValue | CGEventFlags.maskCommand.rawValue
    ))
    expect(d5 == FilterDecision(shouldSwallow: true, shouldCountAsPress: true), "Second modifier press should count")
    expect(filter.blockedPressCount == 3, "blockedPressCount should be 3")

    // Releasing Command while Shift stays held swallows without counting
    let d6 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.flagsChanged.rawValue,
        modifierFlags: CGEventFlags.maskShift.rawValue
    ))
    expect(d6 == FilterDecision(shouldSwallow: true, shouldCountAsPress: false), "Modifier release should not count")
    expect(filter.blockedPressCount == 3, "blockedPressCount should stay 3")

    // Releasing Shift swallows without counting
    let d7 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.flagsChanged.rawValue,
        modifierFlags: 0
    ))
    expect(d7 == FilterDecision(shouldSwallow: true, shouldCountAsPress: false), "Final modifier release should not count")
    expect(filter.blockedPressCount == 3, "blockedPressCount should stay 3")

    // 5. System-defined media/brightness/volume key (subtype 8, keyDown non-repeat: 0x0A00)
    let mediaKeyDownData1 = (0 << 16) | (0x0A << 8)
    let d8 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: kKeyShieldSystemDefinedEventRawValue,
        systemDefinedSubtype: kKeyShieldAuxControlButtonsSubtype,
        systemDefinedData1: mediaKeyDownData1
    ))
    expect(d8 == FilterDecision(shouldSwallow: true, shouldCountAsPress: true), "Media keyDown should swallow and count")
    expect(filter.blockedPressCount == 4, "blockedPressCount should be 4")

    // Media keyDown autorepeat (bit 0 set) swallows without counting
    let mediaRepeatData1 = (0 << 16) | (0x0A << 8) | 0x01
    let d9 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: kKeyShieldSystemDefinedEventRawValue,
        systemDefinedSubtype: kKeyShieldAuxControlButtonsSubtype,
        systemDefinedData1: mediaRepeatData1
    ))
    expect(d9 == FilterDecision(shouldSwallow: true, shouldCountAsPress: false), "Media autorepeat should swallow without counting")

    // Media keyUp (0x0B00) swallows without counting
    let mediaKeyUpData1 = (0 << 16) | (0x0B << 8)
    let d10 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: kKeyShieldSystemDefinedEventRawValue,
        systemDefinedSubtype: kKeyShieldAuxControlButtonsSubtype,
        systemDefinedData1: mediaKeyUpData1
    ))
    expect(d10 == FilterDecision(shouldSwallow: true, shouldCountAsPress: false), "Media keyUp should swallow without counting")

    // 6. Unrelated system-defined event (e.g. aux mouse button subtype 7) MUST pass through untouched
    let d11 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: kKeyShieldSystemDefinedEventRawValue,
        systemDefinedSubtype: 7,
        systemDefinedData1: mediaKeyDownData1
    ))
    expect(d11 == FilterDecision(shouldSwallow: false, shouldCountAsPress: false), "Aux mouse systemDefined event must NOT be swallowed")

    // 7. Mouse/trackpad events MUST pass through untouched
    let d12 = filter.evaluate(KeyboardEventDescriptor(
        eventTypeRawValue: CGEventType.leftMouseDown.rawValue
    ))
    expect(d12 == FilterDecision(shouldSwallow: false, shouldCountAsPress: false), "Mouse events must NOT be swallowed")

    // 8. Reset session clears counters and modifier tracking
    filter.resetSession()
    expect(filter.blockedPressCount == 0, "resetSession should zero blockedPressCount")
    expect(filter.totalSwallowedEventCount == 0, "resetSession should zero totalSwallowedEventCount")
    expect(filter.lastObservedModifiers == 0, "resetSession should zero lastObservedModifiers")
}

private func runPreferencesTests() {
    let suiteName = "com.keyshield.selftest.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        expect(false, "Failed to create isolated UserDefaults suite")
        return
    }
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = PreferencesStore(defaults: defaults)
    let initial = store.load()
    expect(initial.keepDisplayAwakeWhileLocked == true, "Default keepDisplayAwakeWhileLocked should be true")
    expect(initial.autoUnlockOnSleepOrLock == true, "Default autoUnlockOnSleepOrLock should be true")

    let updated = KeyShieldPreferences(keepDisplayAwakeWhileLocked: false, autoUnlockOnSleepOrLock: true)
    store.save(updated)
    expect(store.load() == updated, "Saved preferences should round-trip accurately")

    let updated2 = KeyShieldPreferences(keepDisplayAwakeWhileLocked: true, autoUnlockOnSleepOrLock: false)
    store.save(updated2)
    expect(store.load() == updated2, "Second preferences save should round-trip accurately")
}

private func runDisplaySleepGuardTests() {
    let guardObj = DisplaySleepGuard()
    expect(guardObj.isActive == false, "DisplaySleepGuard starts inactive")
    let activated = guardObj.setActive(true)
    expect(activated == true, "DisplaySleepGuard should activate assertion")
    expect(guardObj.isActive == true, "DisplaySleepGuard should report active")
    // Idempotent second activate
    expect(guardObj.activate() == true, "Idempotent activate should succeed")
    expect(guardObj.isActive == true, "DisplaySleepGuard stays active")
    guardObj.deactivate()
    expect(guardObj.isActive == false, "DisplaySleepGuard should become inactive after deactivate")
    // Idempotent second deactivate
    guardObj.deactivate()
    expect(guardObj.isActive == false, "Idempotent deactivate stays inactive")
}

runEventFilterTests()
runPreferencesTests()
runDisplaySleepGuardTests()

print("KeyShieldCoreSelfTest: \(passedCount) passed, \(failedCount) failed")
if failedCount > 0 {
    exit(1)
}
