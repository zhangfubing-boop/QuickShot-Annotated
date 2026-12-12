import AppKit
import CoreGraphics
import Foundation

/// Explains *why* CGPreflightScreenCaptureAccess() returns what it returns.
///
/// TCC attributes Screen Recording access to the "responsible process", not
/// just the bundle id. A binary launched directly from a shell inherits the
/// shell's (or its host app's) grant; the same binary launched by LaunchServices
/// is attributed to itself. So `--check-permission` from a terminal is NOT a
/// valid proxy for the GUI app's permission state.
enum PermissionDiagnostics {

    struct Snapshot {
        let pid: Int32
        let ppid: Int32
        let parentName: String
        let parentBundleID: String
        let bundlePath: String
        let bundleID: String
        let cdhash: String
        let preflight: Bool
        let launchPath: String   // "launchd (GUI)" | "shell/CLI"
    }

    static func capture() -> Snapshot {
        let pid = getpid()
        let ppid = getppid()
        let parent = NSWorkspace.shared.runningApplications
            .first { $0.processIdentifier == ppid }

        return Snapshot(
            pid: pid,
            ppid: ppid,
            parentName: parent?.localizedName ?? "(unknown)",
            parentBundleID: parent?.bundleIdentifier ?? "(none)",
            bundlePath: Bundle.main.bundlePath,
            bundleID: Bundle.main.bundleIdentifier ?? "(none)",
            cdhash: codeHash(),
            preflight: CGPreflightScreenCaptureAccess(),
            launchPath: ppid == 1 ? "launchd (GUI)" : "shell/CLI (attributed to parent)"
        )
    }

    static func describe(_ s: Snapshot) -> String {
        """
        pid=\(s.pid) ppid=\(s.ppid) parent=\(s.parentName)(\(s.parentBundleID)) \
        launch=\(s.launchPath) bundle=\(s.bundleID) path=\(s.bundlePath) \
        cdhash=\(s.cdhash) preflight=\(s.preflight ? "granted" : "denied")
        """
    }

    /// Ad-hoc signature: cdhash changes on every rebuild, invalidating the TCC
    /// record even if System Settings still shows the switch as on.
    private static func codeHash() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dvvv", Bundle.main.bundlePath]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("CDHash=") {
                return String(trimmed.dropFirst("CDHash=".count))
            }
        }
        return "(unavailable)"
    }
}
