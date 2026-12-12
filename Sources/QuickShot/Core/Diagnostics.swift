import AppKit

/// Minimal append-only log so runtime behaviour can be verified without
/// Screen Recording permission (which a headless shell cannot obtain).
enum Diagnostics {
    private static let queue = DispatchQueue(label: "com.fubing.quickshot.log")

    static var logURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("QuickShot-Annotated", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("quickshot.log")
    }

    static func log(_ message: String) {
        let line = "[\(timestamp())] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        queue.sync {
            let url = logURL
            // Append-only. Permission troubleshooting needs the full launch
            // timeline, so never clear the log on startup.
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
            trimIfNeeded(url)
        }
    }

    /// Keep the last ~512 KB so the file cannot grow without bound.
    private static func trimIfNeeded(_ url: URL) {
        let limit: UInt64 = 512 * 1024
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber,
              size.uint64Value > limit,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let keep = String(text.suffix(400_000))
        try? keep.write(to: url, atomically: true, encoding: .utf8)
    }

    static func reset() {
        queue.sync {
            try? FileManager.default.removeItem(at: logURL)
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }
}
