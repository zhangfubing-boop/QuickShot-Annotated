import AppKit

/// Moves captures into ~/Pictures/QuickShot with a date-stamped filename, and
/// keeps the most recent capture around so it can be saved later on demand.
final class FileStore {
    static let shared = FileStore()

    private let fm = FileManager.default

    /// ~/Pictures/QuickShot-Annotated — kept separate from the stable version.
    var saveDirectory: URL {
        let pictures = fm.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("QuickShot-Annotated", isDirectory: true)
    }

    /// ~/Library/Application Support/QuickShot-Annotated
    private var supportDirectory: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("QuickShot-Annotated", isDirectory: true)
    }

    /// Working file that `screencapture` writes into.
    var stagingURL: URL {
        supportDirectory.appendingPathComponent("last-capture.png")
    }

    /// Scratch directory holding the per-capture temporary files.
    private var capturesDirectory: URL {
        supportDirectory.appendingPathComponent("captures", isDirectory: true)
    }

    /// Stable PNG referenced by the clipboard's `public.file-url` entry.
    /// Overwritten on each copy, never deleted while it may still be pasted.
    var clipboardFileURL: URL {
        supportDirectory
            .appendingPathComponent("clipboard", isDirectory: true)
            .appendingPathComponent("QuickShot-Clipboard.png")
    }

    /// Materialises the copied image so clipboard-sync tools that only
    /// understand file references receive real bytes instead of an empty file.
    @discardableResult
    func writeClipboardCopy(pngData: Data) throws -> URL {
        let url = clipboardFileURL
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData.write(to: url, options: .atomic)
        return url
    }

    /// Unique destination for one screenshot run. Using a fresh path per capture
    /// guarantees a stale file can never be mistaken for a new capture.
    func makeCaptureTarget() throws -> URL {
        try fm.createDirectory(at: capturesDirectory, withIntermediateDirectories: true)
        return capturesDirectory.appendingPathComponent("\(UUID().uuidString).png")
    }

    /// Promotes a successful capture to `last-capture.png` and drops the temp file.
    func promoteToStaging(_ tempURL: URL) throws {
        let destination = stagingURL
        try? fm.removeItem(at: destination)
        try fm.copyItem(at: tempURL, to: destination)
        try? fm.removeItem(at: tempURL)
    }

    func discard(_ tempURL: URL) {
        try? fm.removeItem(at: tempURL)
    }

    /// Removes leftovers from a crash or a forced quit.
    func purgeScratchFiles() {
        guard let items = try? fm.contentsOfDirectory(at: capturesDirectory, includingPropertiesForKeys: nil) else { return }
        for item in items where item.pathExtension == "png" {
            try? fm.removeItem(at: item)
        }
    }

    func prepareDirectories() throws {
        try fm.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: capturesDirectory, withIntermediateDirectories: true)
        purgeScratchFiles()
    }

    func ensureSaveDirectory() throws {
        try fm.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
    }

    /// Copies the staged capture into the Pictures folder with a timestamped name.
    @discardableResult
    func saveStagedCopy() throws -> URL {
        let source = stagingURL
        guard fm.fileExists(atPath: source.path) else {
            throw FileError.nothingToSave
        }
        let data = try Data(contentsOf: source)
        return try save(pngData: data)
    }

    /// Writes an in-memory PNG (possibly annotated) with a timestamped name.
    @discardableResult
    func save(pngData: Data) throws -> URL {
        try ensureSaveDirectory()
        var destination = saveDirectory.appendingPathComponent(Self.filename())
        var counter = 2
        while fm.fileExists(atPath: destination.path) {
            destination = saveDirectory.appendingPathComponent(Self.filename(suffix: "-\(counter)"))
            counter += 1
        }
        try pngData.write(to: destination, options: .atomic)
        return destination
    }

    func stageExists() -> Bool {
        fm.fileExists(atPath: stagingURL.path)
    }

    func clearStaging() {
        try? fm.removeItem(at: stagingURL)
    }

    func openSaveDirectory() {
        try? ensureSaveDirectory()
        NSWorkspace.shared.open(saveDirectory)
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private static func filename(suffix: String = "") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "QuickShot标注_\(formatter.string(from: Date()))\(suffix).png"
    }

    enum FileError: LocalizedError {
        case nothingToSave

        var errorDescription: String? {
            switch self {
            case .nothingToSave: return "没有可保存的截图"
            }
        }
    }
}
