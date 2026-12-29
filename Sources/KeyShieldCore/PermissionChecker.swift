import Foundation
import AppKit
import ApplicationServices

public enum PermissionChecker {
    /// Checks whether macOS Accessibility permission is granted for the current process.
    public static func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Triggers the native macOS Accessibility prompt if permission has not been granted.
    @discardableResult
    public static func requestAccessibilityPrompt() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Opens System Settings directly to Privacy & Security -> Accessibility.
    @MainActor
    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
