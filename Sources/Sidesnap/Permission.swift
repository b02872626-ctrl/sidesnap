import AppKit

/// Screen Recording permission. macOS decides it; Sidesnap can only ask and
/// point people to System Settings.
enum Permission {
    static var hasAccess: Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS (shows the system prompt the first time) and opens the
    /// Screen Recording page in System Settings.
    static func openSettings() {
        _ = CGRequestScreenCaptureAccess()
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        NSWorkspace.shared.open(url)
    }

    /// Accessibility, needed only by Scroll snap to scroll other apps.
    static var canScroll: Bool { AXIsProcessTrusted() }

    /// Explains why, then shows macOS's own prompt and the Accessibility page.
    static func askToScroll() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Let Sidesnap scroll for you"
        alert.informativeText = "Scroll snap scrolls the area you pick and stitches one long screenshot. macOS asks you to allow this under Privacy & Security › Accessibility. Sidesnap only uses it to scroll during a Scroll snap; everything else works without it."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Shown when a capture shortcut is pressed without access, so nothing
    /// blank ever lands on the shelf.
    static func showMissingAlert() {
        MenuIcon.shared.state = .needsAccess
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Sidesnap can't see your screen"
        alert.informativeText = "Screen access is turned off, so nothing was captured. Turn on Sidesnap in Privacy & Security › Screen Recording, then try again."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }
}
