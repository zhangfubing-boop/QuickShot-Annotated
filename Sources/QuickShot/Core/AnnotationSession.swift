import AppKit

/// Owns the single "capture → edit → output" session.
/// Shared by the menu-bar app and the headless verification CLI so both
/// exercise exactly the same code path.
final class AnnotationSession {
    static let shared = AnnotationSession()
    private init() {}

    /// AppDelegate uses this to re-register global hotkeys after editing.
    var onFinish: (() -> Void)?

    func start(mode: CaptureMode) {
        CaptureService.shared.capture(mode: mode) { [weak self] result in
            switch result {
            case .success(let url):
                guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil else {
                    Diagnostics.log("session: capture file cannot be decoded")
                    ToastController.shared.show("截图文件无法解码，请重试", symbol: "exclamationmark.triangle.fill")
                    return
                }
                // Staging is only a crash/recovery fallback, never the source
                // of truth for the editor.
                try? data.write(to: FileStore.shared.stagingURL, options: .atomic)
                self?.open(pngData: data)

            case .failure(.cancelled), .failure(.busy):
                break // Esc leaves nothing behind.
            case .failure(.permissionDenied):
                Diagnostics.log("session: screen recording permission denied (confirmed by screencapture)")
                ToastController.shared.show("屏幕录制被系统拒绝 · 点菜单栏查看修复步骤",
                                            symbol: "exclamationmark.triangle.fill")
            case .failure(let error):
                Diagnostics.log("session: capture failed \(error.localizedDescription)")
                ToastController.shared.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    func open(pngData: Data) {
        let editor = AnnotationWindowController.shared
        guard !editor.isVisible else {
            editor.focus()
            return
        }

        // Release global hotkeys so P/A/R/T, Esc, ⌘Z, ⌘S reach the editor.
        HotKeyManager.shared.setPaused(true)
        editor.onFinish = { [weak self] in
            HotKeyManager.shared.setPaused(false)
            self?.onFinish?()
        }
        editor.onCancel = {
            Diagnostics.log("session ended: cancelled, no clipboard/file output")
        }
        editor.onAction = { [weak self] action in
            self?.handle(action) ?? false
        }
        editor.open(pngData: pngData, defaultTool: Preferences.shared.defaultAnnotationTool)
    }

    /// Clipboard-sync / remote-desktop tools can replace the image with their
    /// own placeholder file right after a successful copy (observed: UU Remote
    /// rewrites the pasteboard to a 0-byte file URL). The write itself is fine,
    /// so verify shortly afterwards and say so instead of leaving the user with
    /// an "empty file" on the receiving side.
    private func watchClipboardAfterCopy() {
        let changeCount = NSPasteboard.general.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let pasteboard = NSPasteboard.general
            guard pasteboard.data(forType: .png) == nil,
                  pasteboard.data(forType: .tiff) == nil else { return }
            let types = pasteboard.types?.map { $0.rawValue }.joined(separator: ",") ?? "none"
            Diagnostics.log("clipboard image lost after copy: changeCount \(changeCount)->\(pasteboard.changeCount) types=\(types)")
            ToastController.shared.show(
                "图片被其他剪贴板工具覆盖，可能收到空文件；请改用「保存 PNG」，或关闭远程控制的剪贴板同步",
                symbol: "exclamationmark.triangle.fill"
            )
        }
    }

    /// Single output decision point. Returns whether the editor may close.
    private func handle(_ action: AnnotationAction) -> Bool {
        switch action {
        case .copy(let data):
            let outcome = CapturePipeline.finish(pngData: data, action: .copy)
            try? data.write(to: FileStore.shared.stagingURL, options: .atomic)
            ToastController.shared.show(outcome.message, symbol: outcome.symbol)
            Diagnostics.log("session ended: copy clipboard=\(outcome.copied)")
            if outcome.copied { watchClipboardAfterCopy() }
            return outcome.copied // failed clipboard keeps the window open

        case .save(let data):
            let outcome = CapturePipeline.finish(pngData: data, action: .save)
            try? data.write(to: FileStore.shared.stagingURL, options: .atomic)
            ToastController.shared.show(outcome.message, symbol: outcome.symbol)
            Diagnostics.log("session output: save=\(outcome.savedURL?.lastPathComponent ?? "failed")")
            return false // saving never closes the editor
        }
    }
}
