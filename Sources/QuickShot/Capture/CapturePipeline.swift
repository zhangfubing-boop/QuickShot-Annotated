import AppKit

/// Shared post-capture pipeline: clipboard write + optional PNG save.
/// Used by the menu-bar app (after every capture) and by the headless CLI,
/// so that both exercise exactly the same code path.
struct CaptureOutcome {
    let copied: Bool
    let savedURL: URL?
    let message: String
    let symbol: String
}

/// The single output decision made at the end of an annotation session.
/// Copy and save are peers; neither happens automatically on capture.
enum CaptureAction {
    case copy
    case save
    case copyAndSave
}

enum CapturePipeline {

    /// Session-based output: the edited PNG lives in memory until one of the
    /// three explicit actions is chosen in the editor.
    static func finish(pngData: Data, action: CaptureAction) -> CaptureOutcome {
        var parts: [String] = []
        var symbol = "checkmark.circle.fill"

        var copied = false
        if action != .save {
            copied = ClipboardService.copy(pngData: pngData)
            parts.append(copied ? "已复制到剪贴板" : "复制到剪贴板失败")
            if !copied { symbol = "exclamationmark.triangle.fill" }
        }

        var savedURL: URL?
        if action != .copy {
            do {
                savedURL = try FileStore.shared.save(pngData: pngData)
                parts.append("已保存 \(savedURL?.lastPathComponent ?? "-")")
            } catch {
                parts.append("保存失败：\(error.localizedDescription)")
                symbol = "exclamationmark.triangle.fill"
            }
        }

        Diagnostics.log("pipeline(data): action=\(action) copy=\(copied) save=\(savedURL?.lastPathComponent ?? "-")")

        return CaptureOutcome(
            copied: copied,
            savedURL: savedURL,
            message: parts.isEmpty ? "截图完成" : parts.joined(separator: "  ·  "),
            symbol: symbol
        )
    }

    /// CLI-only path: operates on the staged file, kept for headless tests.
    static func finish(staged url: URL, copy: Bool, saveToFile: Bool) -> CaptureOutcome {
        var parts: [String] = []
        var symbol = "checkmark.circle.fill"

        var copied = false
        if copy {
            copied = ClipboardService.copy(pngFile: url)
            parts.append(copied ? "已复制到剪贴板" : "复制到剪贴板失败")
            if !copied { symbol = "exclamationmark.triangle.fill" }
        }

        var savedURL: URL?
        if saveToFile {
            do {
                let saved = try FileStore.shared.saveStagedCopy()
                savedURL = saved
                parts.append("已保存 \(saved.lastPathComponent)")
            } catch {
                parts.append("保存失败：\(error.localizedDescription)")
                symbol = "exclamationmark.triangle.fill"
            }
        }

        Diagnostics.log("pipeline: copy=\(copied) save=\(savedURL?.lastPathComponent ?? "-")")

        return CaptureOutcome(
            copied: copied,
            savedURL: savedURL,
            message: parts.isEmpty ? "截图完成" : parts.joined(separator: "  ·  "),
            symbol: symbol
        )
    }
}
