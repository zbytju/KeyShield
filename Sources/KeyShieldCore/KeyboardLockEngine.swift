import Foundation
import AppKit
import CoreGraphics
import Carbon.HIToolbox

public struct LockStartInfo: Equatable, Sendable {
    public let secureInputActive: Bool

    public init(secureInputActive: Bool) {
        self.secureInputActive = secureInputActive
    }
}

public enum KeyboardLockError: Error, Equatable, LocalizedError, Sendable {
    case accessibilityPermissionMissing
    case eventTapCreationFailed

    public var errorDescription: String? {
        switch self {
        case .accessibilityPermissionMissing:
            return "未授予“辅助功能”权限，无法拦截全局键盘输入。"
        case .eventTapCreationFailed:
            return "创建系统键盘拦截通道失败。若已勾选权限，请在“系统设置 → 隐私与安全性 → 辅助功能”中先取消再重新开启 KeyShield。"
        }
    }
}

public struct LockStatusSnapshot: Equatable, Sendable {
    public let isLocked: Bool
    public let currentBlockedCount: Int
    public let lastSessionBlockedCount: Int
    public let hasCompletedSession: Bool
    public let secureInputActive: Bool

    public init(
        isLocked: Bool,
        currentBlockedCount: Int,
        lastSessionBlockedCount: Int,
        hasCompletedSession: Bool,
        secureInputActive: Bool
    ) {
        self.isLocked = isLocked
        self.currentBlockedCount = currentBlockedCount
        self.lastSessionBlockedCount = lastSessionBlockedCount
        self.hasCompletedSession = hasCompletedSession
        self.secureInputActive = secureInputActive
    }
}

/// Manages the dedicated-thread `CGEventTap` that silently swallows all keyboard
/// and auxiliary media/brightness/volume keys while leaving trackpad and mouse untouched.
public final class KeyboardLockEngine: @unchecked Sendable {
    public var onBlockedCountChanged: ((Int) -> Void)?

    private let stateLock = NSLock()
    private var filter = KeyboardEventFilter()
    private var locked: Bool = false
    private var lastSessionCount: Int = 0
    private var hasCompletedSession: Bool = false

    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var eventTap: CFMachPort?
    private var tapRunLoopSource: CFRunLoopSource?

    public init() {}

    deinit {
        _ = unlock()
    }

    public var isLocked: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return locked
    }

    public var isSecureInputEnabled: Bool {
        IsSecureEventInputEnabled()
    }

    public func snapshot() -> LockStatusSnapshot {
        stateLock.lock()
        let snap = LockStatusSnapshot(
            isLocked: locked,
            currentBlockedCount: filter.blockedPressCount,
            lastSessionBlockedCount: lastSessionCount,
            hasCompletedSession: hasCompletedSession,
            secureInputActive: IsSecureEventInputEnabled()
        )
        stateLock.unlock()
        return snap
    }

    /// Starts intercepting all keyboard and media/function keys.
    public func lock() -> Result<LockStartInfo, KeyboardLockError> {
        stateLock.lock()
        if locked {
            stateLock.unlock()
            return .success(LockStartInfo(secureInputActive: IsSecureEventInputEnabled()))
        }
        stateLock.unlock()

        guard PermissionChecker.isAccessibilityGranted() else {
            return .failure(.accessibilityPermissionMissing)
        }

        let startResult = startEventTapThread()
        switch startResult {
        case .success:
            stateLock.lock()
            filter.resetSession()
            locked = true
            stateLock.unlock()
            return .success(LockStartInfo(secureInputActive: IsSecureEventInputEnabled()))
        case .failure(let error):
            return .failure(error)
        }
    }

    /// Stops intercepting keyboard events and returns the number of keypresses blocked in this session.
    @discardableResult
    public func unlock() -> Int {
        stateLock.lock()
        let wasLocked = locked
        let sessionCount = filter.blockedPressCount
        locked = false
        if wasLocked {
            lastSessionCount = sessionCount
            hasCompletedSession = true
        }
        let tap = eventTap
        let source = tapRunLoopSource
        let runLoop = tapRunLoop
        eventTap = nil
        tapRunLoopSource = nil
        tapRunLoop = nil
        tapThread = nil
        stateLock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop, let source {
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
        }

        return sessionCount
    }

    // MARK: - Event Tap Lifecycle

    private func startEventTapThread() -> Result<Void, KeyboardLockError> {
        let readySemaphore = DispatchSemaphore(value: 0)
        var creationError: KeyboardLockError?

        let thread = Thread { [weak self] in
            guard let self else {
                readySemaphore.signal()
                return
            }

            let eventMask: CGEventMask =
                (1 << CGEventType.keyDown.rawValue) |
                (1 << CGEventType.keyUp.rawValue) |
                (1 << CGEventType.flagsChanged.rawValue) |
                (1 << kKeyShieldSystemDefinedEventRawValue)

            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: eventMask,
                callback: Self.eventTapCallback,
                userInfo: userInfo
            ) else {
                creationError = .eventTapCreationFailed
                readySemaphore.signal()
                return
            }

            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            let runLoop = CFRunLoopGetCurrent()

            self.stateLock.lock()
            self.eventTap = tap
            self.tapRunLoopSource = source
            self.tapRunLoop = runLoop
            self.stateLock.unlock()

            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            readySemaphore.signal()

            CFRunLoopRun()
        }

        thread.name = "com.keyshield.event-tap"
        thread.qualityOfService = .userInteractive

        stateLock.lock()
        tapThread = thread
        stateLock.unlock()

        thread.start()
        readySemaphore.wait()

        if let creationError {
            stateLock.lock()
            tapThread = nil
            stateLock.unlock()
            return .failure(creationError)
        }
        return .success(())
    }

    private static let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else {
            return Unmanaged.passUnretained(event)
        }
        let engine = Unmanaged<KeyboardLockEngine>.fromOpaque(userInfo).takeUnretainedValue()
        return engine.handleEvent(type: type, event: event)
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stateLock.lock()
            let shouldReenable = locked
            let tap = eventTap
            stateLock.unlock()
            if shouldReenable, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let descriptor: KeyboardEventDescriptor
        if type.rawValue == kKeyShieldSystemDefinedEventRawValue {
            var subtype: Int16? = nil
            var data1: Int? = nil
            autoreleasepool {
                if let nsEvent = NSEvent(cgEvent: event) {
                    subtype = nsEvent.subtype.rawValue
                    data1 = nsEvent.data1
                }
            }
            descriptor = KeyboardEventDescriptor(
                eventTypeRawValue: type.rawValue,
                systemDefinedSubtype: subtype,
                systemDefinedData1: data1
            )
        } else {
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            descriptor = KeyboardEventDescriptor(
                eventTypeRawValue: type.rawValue,
                isAutorepeat: isRepeat,
                modifierFlags: event.flags.rawValue
            )
        }

        stateLock.lock()
        guard locked else {
            stateLock.unlock()
            return Unmanaged.passUnretained(event)
        }
        let decision = filter.evaluate(descriptor)
        let newCount = filter.blockedPressCount
        let callback = onBlockedCountChanged
        stateLock.unlock()

        if decision.shouldCountAsPress, let callback {
            DispatchQueue.main.async {
                callback(newCount)
            }
        }

        if decision.shouldSwallow {
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}
