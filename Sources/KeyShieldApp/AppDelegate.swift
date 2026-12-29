import AppKit
import Foundation
import KeyShieldCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine = KeyboardLockEngine()
    private let sleepGuard = DisplaySleepGuard()
    private let preferencesStore = PreferencesStore()
    private let hudController = TransientHUDController()

    private var preferences: KeyShieldPreferences = KeyShieldPreferences()
    private var statusItem: NSStatusItem!
    private var contextMenu: NSMenu!
    private var blockedCountMenuItem: NSMenuItem?
    private var isMenuOpen: Bool = false

    private var willSleepObserver: NSObjectProtocol?
    private var screenLockObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isAnotherInstanceRunning() {
            NSApp.terminate(nil)
            return
        }

        preferences = preferencesStore.load()
        setupStatusItem()
        setupContextMenu()
        setupEngineCallbacks()
        setupSystemObservers()
        updateStatusBarAppearance()
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeSystemObservers()
        _ = engine.unlock()
        sleepGuard.deactivate()
        hudController.dismissImmediately()
    }

    // MARK: - Single Instance

    private func isAnotherInstanceRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        return running.contains { $0.processIdentifier != currentPID }
    }

    // MARK: - Status Bar Setup

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func setupContextMenu() {
        contextMenu = NSMenu()
        contextMenu.delegate = self
    }

    private func setupEngineCallbacks() {
        engine.onBlockedCountChanged = { [weak self] newCount in
            Task { @MainActor [weak self] in
                guard let self, self.isMenuOpen, self.engine.isLocked else { return }
                self.blockedCountMenuItem?.title = "本次已拦截误触：\(newCount) 次"
            }
        }
    }

    private func updateStatusBarAppearance() {
        guard let button = statusItem.button else { return }
        let isLocked = engine.isLocked

        let symbolName = isLocked ? "lock.shield.fill" : "keyboard"
        let weight: NSFont.Weight = isLocked ? .medium : .regular
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: weight)

        if let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: isLocked ? "键盘已锁定" : "键盘未锁定"
        )?.withSymbolConfiguration(config) {
            image.isTemplate = true
            button.image = image
            button.title = ""
        } else {
            button.image = nil
            button.title = isLocked ? "🔒" : "⌨"
        }

        if isLocked {
            button.toolTip = "KeyShield · 键盘已锁定（左键解锁 · 右键菜单）"
        } else {
            button.toolTip = "KeyShield · 未锁定（左键锁定键盘 · 右键菜单）"
        }
    }

    // MARK: - Status Bar Interaction

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            toggleLock()
            return
        }

        let isRightClick = event.type == .rightMouseUp
        let isControlClick = event.type == .leftMouseUp && event.modifierFlags.contains(.control)

        if isRightClick || isControlClick {
            rebuildContextMenu()
            statusItem.menu = contextMenu
            statusItem.button?.performClick(nil)
        } else {
            toggleLock()
        }
    }

    private func rebuildContextMenu() {
        contextMenu.removeAllItems()
        blockedCountMenuItem = nil

        let snap = engine.snapshot()

        // Status summary
        let statusTitle = snap.isLocked ? "状态：键盘已锁定" : "状态：未锁定（正常输入）"
        let statusHeader = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusHeader.isEnabled = false
        contextMenu.addItem(statusHeader)

        // Blocked keypress statistics
        let statsTitle: String
        if snap.isLocked {
            statsTitle = "本次已拦截误触：\(snap.currentBlockedCount) 次"
        } else if snap.hasCompletedSession {
            statsTitle = "上次锁定拦截：\(snap.lastSessionBlockedCount) 次"
        } else {
            statsTitle = "本次已拦截误触：0 次"
        }
        let statsItem = NSMenuItem(title: statsTitle, action: nil, keyEquivalent: "")
        statsItem.isEnabled = false
        blockedCountMenuItem = statsItem
        contextMenu.addItem(statsItem)

        if snap.isLocked && snap.secureInputActive {
            let secureItem = NSMenuItem(
                title: "提示：当前处于密码/安全输入，切出后拦截生效",
                action: nil,
                keyEquivalent: ""
            )
            secureItem.isEnabled = false
            contextMenu.addItem(secureItem)
        }

        if !PermissionChecker.isAccessibilityGranted() {
            contextMenu.addItem(.separator())
            let grantItem = NSMenuItem(
                title: "授予“辅助功能”权限…",
                action: #selector(openAccessibilitySettingsAction(_:)),
                keyEquivalent: ""
            )
            grantItem.target = self
            contextMenu.addItem(grantItem)
        }

        contextMenu.addItem(.separator())

        // Direct toggle action
        let toggleItem = NSMenuItem(
            title: snap.isLocked ? "解锁键盘" : "锁定键盘",
            action: #selector(toggleLockFromMenu(_:)),
            keyEquivalent: ""
        )
        toggleItem.target = self
        contextMenu.addItem(toggleItem)

        contextMenu.addItem(.separator())

        // Keep display awake while locked
        let keepAwakeItem = NSMenuItem(
            title: "锁定时保持屏幕常亮",
            action: #selector(toggleKeepDisplayAwake(_:)),
            keyEquivalent: ""
        )
        keepAwakeItem.target = self
        keepAwakeItem.state = preferences.keepDisplayAwakeWhileLocked ? .on : .off
        contextMenu.addItem(keepAwakeItem)

        // Auto-unlock on system sleep / screen lock
        let autoUnlockItem = NSMenuItem(
            title: "休眠或锁屏时自动解锁",
            action: #selector(toggleAutoUnlockOnSleep(_:)),
            keyEquivalent: ""
        )
        autoUnlockItem.target = self
        autoUnlockItem.state = preferences.autoUnlockOnSleepOrLock ? .on : .off
        contextMenu.addItem(autoUnlockItem)

        contextMenu.addItem(.separator())

        // Accessibility check entry
        let permTitle = PermissionChecker.isAccessibilityGranted()
            ? "辅助功能权限：已授权"
            : "检查“辅助功能”权限…"
        let permItem = NSMenuItem(
            title: permTitle,
            action: #selector(checkPermissionAction(_:)),
            keyEquivalent: ""
        )
        permItem.target = self
        contextMenu.addItem(permItem)

        contextMenu.addItem(.separator())

        // Quit
        let quitItem = NSMenuItem(
            title: "退出 KeyShield",
            action: #selector(quitApp(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = self
        contextMenu.addItem(quitItem)
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        blockedCountMenuItem = nil
        statusItem.menu = nil
    }

    // MARK: - Core Lock / Unlock Flow

    private func toggleLock() {
        if engine.isLocked {
            unlockKeyboard(showHUD: true)
        } else {
            lockKeyboard()
        }
    }

    private func lockKeyboard() {
        let result = engine.lock()
        switch result {
        case .success(let startInfo):
            syncDisplaySleepGuard()
            updateStatusBarAppearance()

            if startInfo.secureInputActive {
                hudController.show(
                    symbolName: "lock.shield.fill",
                    title: "键盘已锁定",
                    subtitle: "检测到密码/安全输入，切出输入框后自动生效",
                    duration: 2.5
                )
            } else {
                let sub = preferences.keepDisplayAwakeWhileLocked
                    ? "触控板保持可用 · 屏幕防息屏已开启"
                    : "触控板保持可用 · 再次点击图标解锁"
                hudController.show(
                    symbolName: "lock.shield.fill",
                    title: "键盘已锁定",
                    subtitle: sub,
                    duration: 1.15
                )
            }

        case .failure(.accessibilityPermissionMissing):
            _ = PermissionChecker.requestAccessibilityPrompt()
            showAccessibilityGuideAlert(isRetryAfterGrant: false)

        case .failure(.eventTapCreationFailed):
            showAccessibilityGuideAlert(isRetryAfterGrant: true)
        }
    }

    private func unlockKeyboard(showHUD: Bool) {
        guard engine.isLocked else { return }
        let blockedCount = engine.unlock()
        syncDisplaySleepGuard()
        updateStatusBarAppearance()

        if showHUD {
            let sub = blockedCount > 0
                ? "已恢复输入 · 本次共拦截 \(blockedCount) 次误触"
                : "已恢复正常键盘输入"
            hudController.show(
                symbolName: "keyboard",
                title: "键盘已解锁",
                subtitle: sub,
                duration: 1.15
            )
        }
    }

    private func syncDisplaySleepGuard() {
        let shouldKeepAwake = engine.isLocked && preferences.keepDisplayAwakeWhileLocked
        _ = sleepGuard.setActive(shouldKeepAwake)
    }

    // MARK: - System Sleep & Screen Lock Observers

    private func setupSystemObservers() {
        willSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSleepOrScreenLock()
            }
        }

        screenLockObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemSleepOrScreenLock()
            }
        }
    }

    private func removeSystemObservers() {
        if let willSleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(willSleepObserver)
            self.willSleepObserver = nil
        }
        if let screenLockObserver {
            DistributedNotificationCenter.default().removeObserver(screenLockObserver)
            self.screenLockObserver = nil
        }
    }

    private func handleSystemSleepOrScreenLock() {
        guard preferences.autoUnlockOnSleepOrLock, engine.isLocked else { return }
        unlockKeyboard(showHUD: false)
    }

    // MARK: - Menu Actions

    @objc private func toggleLockFromMenu(_ sender: NSMenuItem) {
        toggleLock()
    }

    @objc private func toggleKeepDisplayAwake(_ sender: NSMenuItem) {
        preferences.keepDisplayAwakeWhileLocked.toggle()
        preferencesStore.save(preferences)
        syncDisplaySleepGuard()
    }

    @objc private func toggleAutoUnlockOnSleep(_ sender: NSMenuItem) {
        preferences.autoUnlockOnSleepOrLock.toggle()
        preferencesStore.save(preferences)
    }

    @objc private func openAccessibilitySettingsAction(_ sender: NSMenuItem) {
        PermissionChecker.openAccessibilitySettings()
    }

    @objc private func checkPermissionAction(_ sender: NSMenuItem) {
        if PermissionChecker.isAccessibilityGranted() {
            showInfoAlert(
                title: "辅助功能权限已就绪",
                message: "KeyShield 已获得系统“辅助功能”权限，点击状态栏图标即可一键锁定或解锁键盘。"
            )
        } else {
            _ = PermissionChecker.requestAccessibilityPrompt()
            showAccessibilityGuideAlert(isRetryAfterGrant: false)
        }
    }

    @objc private func quitApp(_ sender: NSMenuItem) {
        _ = engine.unlock()
        sleepGuard.deactivate()
        NSApp.terminate(nil)
    }

    // MARK: - Alerts

    private func showAccessibilityGuideAlert(isRetryAfterGrant: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if isRetryAfterGrant {
            alert.messageText = "需要刷新“辅助功能”授权"
            alert.informativeText = """
            系统拒绝创建键盘事件拦截通道。如果 KeyShield 已在“辅助功能”列表中，请先将其移除（点减号）或关闭后再重新开启，然后再次点击状态栏图标锁定。
            """
        } else {
            alert.messageText = "需要授予“辅助功能”权限"
            alert.informativeText = """
            KeyShield 需要 macOS“辅助功能”权限才能全局拦截键盘与顶部媒体/亮度按键（全程离线，不记录任何输入内容）。

            请在“系统设置 → 隐私与安全性 → 辅助功能”中开启 KeyShield，完成后即可点击状态栏图标使用。
            """
        }
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后再说")

        if alert.runModal() == .alertFirstButtonReturn {
            PermissionChecker.openAccessibilitySettings()
        }
    }

    private func showInfoAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好的")
        alert.runModal()
    }
}
