import AppKit
import ApplicationServices

enum AccessibilityRequestResult {
    case trusted
    case prompted
    case alreadyPrompted
}

@MainActor
enum AccessibilityPermission {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
    private static var promptedThisLaunch = false

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Register the current signed build once. Repeating this call on every
    /// paste stacks a system prompt underneath Paste Pro's own explanation.
    static func requestOnce() -> AccessibilityRequestResult {
        if isTrusted { return .trusted }
        guard !promptedThisLaunch else { return .alreadyPrompted }
        promptedThisLaunch = true
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary) ? .trusted : .prompted
    }

    static func openSettings() {
        NSWorkspace.shared.open(settingsURL)
    }
}
