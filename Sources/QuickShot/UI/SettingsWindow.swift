import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Recorder control

/// Click it, then press the desired combination. Esc aborts recording.
final class HotKeyRecorderView: NSView {
    var combo: HotKeyCombo {
        didSet { needsDisplay = true }
    }
    var onCapture: ((HotKeyCombo) -> Void)?
    /// Global hotkeys are released only while this is true, so the recorder can
    /// hear combinations that are currently registered.
    var onRecordingChange: ((Bool) -> Void)?

    private var isRecording = false {
        didSet {
            guard oldValue != isRecording else { return }
            needsDisplay = true
            onRecordingChange?(isRecording)
        }
    }

    init(combo: HotKeyCombo) {
        self.combo = combo
        super.init(frame: NSRect(x: 0, y: 0, width: 168, height: 28))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: 168, height: 28) }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !isRecording else { return }
        isRecording = true
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else {
            super.keyDown(with: event)
            return
        }

        if event.keyCode == UInt16(kVK_Escape),
           event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
            isRecording = false
            window?.makeFirstResponder(nil)
            return
        }

        guard let captured = HotKeyCombo(event: event) else {
            NSSound.beep()
            return
        }

        isRecording = false
        combo = captured
        window?.makeFirstResponder(nil)
        onCapture?(captured)
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
        if isRecording {
            NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
        } else {
            NSColor.controlBackgroundColor.setFill()
        }
        path.fill()

        (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = 1
        path.stroke()

        let text = isRecording ? "按下新的快捷键…" : combo.displayString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: isRecording ? NSColor.controlAccentColor : NSColor.labelColor
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let origin = NSPoint(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2
        )
        (text as NSString).draw(at: origin, withAttributes: attributes)
    }
}

struct HotKeyRecorder: NSViewRepresentable {
    let combo: HotKeyCombo
    let onCapture: (HotKeyCombo) -> Void
    let onRecordingChange: (Bool) -> Void

    func makeNSView(context: Context) -> HotKeyRecorderView {
        let view = HotKeyRecorderView(combo: combo)
        view.onCapture = onCapture
        view.onRecordingChange = onRecordingChange
        return view
    }

    func updateNSView(_ nsView: HotKeyRecorderView, context: Context) {
        nsView.combo = combo
        nsView.onCapture = onCapture
        nsView.onRecordingChange = onRecordingChange
    }
}

// MARK: - Model

final class SettingsModel: ObservableObject {
    @Published var region: HotKeyCombo
    @Published var window: HotKeyCombo
    @Published var fullScreen: HotKeyCombo
    @Published var defaultTool: AnnotationTool
    @Published var message: String?

    /// Called after any change so the app can re-register hotkeys.
    var onApply: (() -> [HotKeyManager.Failure])?
    /// True only while a recorder field is listening for a new combination.
    private(set) var isRecording = false
    var onRecordingChange: ((Bool) -> Void)?

    func recordingChanged(_ recording: Bool) {
        isRecording = recording
        onRecordingChange?(recording)
    }

    init() {
        let prefs = Preferences.shared
        region = prefs.regionHotKey
        window = prefs.windowHotKey
        fullScreen = prefs.fullScreenHotKey
        defaultTool = prefs.defaultAnnotationTool
    }

    func setRegion(_ combo: HotKeyCombo) { region = combo; commit() }
    func setWindow(_ combo: HotKeyCombo) { window = combo; commit() }
    func setFullScreen(_ combo: HotKeyCombo) { fullScreen = combo; commit() }
    func setDefaultTool(_ tool: AnnotationTool) {
        defaultTool = tool
        Preferences.shared.defaultAnnotationTool = tool
        message = nil
    }

    func resetToDefaults() {
        let prefs = Preferences.shared
        prefs.resetHotKeys()
        region = prefs.regionHotKey
        window = prefs.windowHotKey
        fullScreen = prefs.fullScreenHotKey
        commit()
    }

    private func commit() {
        guard validate() else { return }
        let prefs = Preferences.shared
        prefs.regionHotKey = region
        prefs.windowHotKey = window
        prefs.fullScreenHotKey = fullScreen

        let failures = onApply?() ?? []
        if let failure = failures.first {
            message = "\(failure.combo.displayString) 注册失败：\(HotKeyManager.describe(failure.status))"
        } else {
            message = "已生效"
        }
    }

    private func validate() -> Bool {
        let all = [region, window, fullScreen]
        guard all.allSatisfy({ $0.hasModifier }) else {
            message = "快捷键必须包含至少一个修饰键（⌃⌥⇧⌘）"
            return false
        }
        // Plain-⌘ letter combos would hijack the standard shortcut in every app.
        let blocked = ["⌘Q", "⌘W", "⌘H", "⌘M"]
        for combo in all where blocked.contains(combo.displayString) {
            message = "\(combo.displayString) 是系统标准快捷键，不允许设置为截图快捷键"
            return false
        }
        if Set(all.map { "\($0.keyCode)-\($0.carbonModifiers)" }).count != all.count {
            message = "三个快捷键不能重复"
            return false
        }
        return true
    }
}

// MARK: - SwiftUI panel

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("全局快捷键")
                .font(.headline)

            row(title: "区域截图", combo: model.region, onCapture: model.setRegion)
            row(title: "窗口截图", combo: model.window, onCapture: model.setWindow)
            row(title: "全屏截图", combo: model.fullScreen, onCapture: model.setFullScreen)

            Text("点击右侧方框后按下新的组合键；按 Esc 放弃。仅在录制时暂停全局快捷键，窗口打开也可截图。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            HStack {
                Text("默认标注工具")
                    .frame(width: 88, alignment: .leading)
                Picker("", selection: Binding(
                    get: { model.defaultTool },
                    set: { model.setDefaultTool($0) }
                )) {
                    ForEach(Array(AnnotationTool.allCases), id: \.self) { tool in
                        Text("\(tool.title) (\(tool.keyCharacter.uppercased()))").tag(tool)
                    }
                }
                .frame(width: 168)
                Spacer()
            }
            Text("截图后直接进入标注窗口；保存 PNG 只在编辑器内显式点击时发生。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let message = model.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(message.hasPrefix("已生效") ? Color.secondary : Color.red)
            }

            HStack {
                Button("打开截图文件夹") { FileStore.shared.openSaveDirectory() }
                Spacer()
                Button("恢复默认") { model.resetToDefaults() }
                Button("完成") { onClose() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 440)
    }

    private func row(
        title: String,
        combo: HotKeyCombo,
        onCapture: @escaping (HotKeyCombo) -> Void
    ) -> some View {
        HStack {
            Text(title)
                .frame(width: 88, alignment: .leading)
            HotKeyRecorder(combo: combo, onCapture: onCapture) { recording in
                model.recordingChanged(recording)
            }
            Spacer()
        }
    }
}

// MARK: - Window

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = SettingsModel()

    /// Called when a recorder field starts / stops listening. Opening the
    /// window alone no longer suspends global hotkeys.
    var onRecordingChange: ((Bool) -> Void)?
    /// Called when the window closes — the app restores global hotkeys.
    var onClosed: (() -> Void)?

    var isVisible: Bool { window?.isVisible ?? false }
    var isRecording: Bool { model.isRecording }

    func show(onApply: @escaping () -> [HotKeyManager.Failure]) {
        model.onApply = onApply
        model.onRecordingChange = { [weak self] recording in
            self?.onRecordingChange?(recording)
        }

        if window == nil {
            let hosting = NSHostingView(rootView: SettingsView(model: model) { [weak self] in
                self?.close()
            })
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 440, height: 396),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "QuickShot 设置"
            window.contentView = hosting
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            window.level = .floating
            self.window = window
        }

        window?.setContentSize(NSSize(width: 440, height: 396))
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
        onClosed?()
    }

    func windowWillClose(_ notification: Notification) {
        onClosed?()
    }
}

