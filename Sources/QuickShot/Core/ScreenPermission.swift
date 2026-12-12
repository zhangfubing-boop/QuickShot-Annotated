import AppKit
import CoreGraphics

enum ScreenPermission {
    /// Authoritative, non-prompting status for THIS process's TCC attribution.
    /// Note: TCC attributes Screen Recording to the responsible process, so
    /// this can differ between the GUI app and the same binary run from a shell.
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Triggers the first-time system prompt. Its return value is the *prompt
    /// outcome*, not the current permission status: once TCC has recorded a
    /// decision, this returns false without showing any dialog.
    @discardableResult
    static func request() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        NSWorkspace.shared.open(url)
    }
}
