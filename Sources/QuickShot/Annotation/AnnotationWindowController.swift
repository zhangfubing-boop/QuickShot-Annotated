import AppKit

/// Explicit outputs produced by the editor. Copy and save are peers, and
/// neither happens until the user chooses one.
enum AnnotationAction {
    case copy(Data)
    case save(Data)
}

/// Floating annotation editor. The window body is a light frosted-glass
/// (NSVisualEffectView) panel; the screenshot sits on a rounded card with a
/// hairline border, leaving a soft translucent margin around it.
/// One capture = one session: the image shown here is the one being edited.
final class AnnotationWindowController: NSObject {

    /// Borderless NSWindow subclasses must opt in to key status, otherwise
    /// Esc / ⌘Z / ↩ never reach the canvas.
    private final class KeyableWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    /// Frosted background. A plain drag must never move the annotation window:
    /// with `isMovableByWindowBackground = true` on a borderless window, AppKit
    /// intercepts the canvas drag and the view never receives mouseDragged.
    /// Moving the window is an explicit, opt-in gesture: ⌥-drag on the blank
    /// glass margin (canvas and toolbar are hit-tested first, so they never
    /// reach this view).
    private final class DragGlassView: NSVisualEffectView {
        override func mouseDown(with event: NSEvent) {
            guard event.buttonNumber == 0,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.option) else {
                super.mouseDown(with: event)
                return
            }
            window?.performDrag(with: event)
        }
    }

    static let shared = AnnotationWindowController()

    /// Hard constraint: a plain drag on the capture must draw, never move the
    /// window. Exposed so the self-test can assert the interaction contract.
    static let backgroundDragEnabled = false

    private let padding: CGFloat = 26
    private let toolbarHeight: CGFloat = 80
    private let toolbarGap: CGFloat = 10

    private var window: NSWindow?
    private var canvas: AnnotationCanvas?
    private var pngData: Data?

    /// - Returns: whether the editor may close. A failed clipboard write
    ///   returns false so the window stays open for a retry / save fallback.
    var onAction: ((AnnotationAction) -> Bool)?
    var onCancel: (() -> Void)?
    var onFinish: (() -> Void)?

    private var toolButtons: [AnnotationTool: NSButton] = [:]
    private var undoButton: NSButton?
    private var redoButton: NSButton?
    private var clearButton: NSButton?
    private var hintLabel: NSTextField?

    var isVisible: Bool { window?.isVisible == true }
    var shapeCount: Int { canvas?.shapes.count ?? 0 }
    var canvasSize: NSSize { canvas?.bounds.size ?? .zero }

    // MARK: - Public

    func focus() {
        guard isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Diagnostic hook: triggers the same "copy to clipboard" path as the
    /// toolbar button / ↩ key, so headless runs can verify the full session.
    func performCopy() { done() }
    func performSave() { save() }
    func performCancel() { cancel() }

    /// Diagnostic hooks: replay pointer gestures / switch tools in the live
    /// window through the exact same canvas path as real mouse events.
    func performGesture(_ event: AnnotationGestureEvent) { canvas?.handleGesture(event) }
    func performToolSwitch(_ tool: AnnotationTool) { canvas?.tool = tool }

    /// Opens the editor on the just-captured PNG. No intermediate HUD, no
    /// "recent capture" lookup — the data comes straight from the capture call.
    func open(pngData: Data, defaultTool: AnnotationTool = .arrow) {
        guard let imageSize = AnnotationRenderer.imageSize(of: pngData),
              imageSize.width > 0, imageSize.height > 0,
              let nsImage = NSImage(data: pngData) else {
            Diagnostics.log("annotation open failed: cannot decode PNG")
            onFinish?()
            return
        }

        if isVisible {
            focus()
            return
        }

        self.pngData = pngData

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxImageWidth = visible.width * 0.76
        let maxImageHeight = visible.height * 0.68
        let fit = min(1, maxImageWidth / imageSize.width, maxImageHeight / imageSize.height)
        let display = NSSize(width: max(420, imageSize.width * fit),
                             height: max(240, imageSize.height * fit))

        let windowSize = NSSize(
            width: max(600, display.width + padding * 2),
            height: display.height + padding * 2 + toolbarHeight + toolbarGap
        )

        buildWindow(size: windowSize, display: display, image: nsImage)
        canvas?.tool = defaultTool

        Diagnostics.log("annotation open: image=\(Int(imageSize.width))x\(Int(imageSize.height)) display=\(Int(display.width))x\(Int(display.height)) tool=\(defaultTool.rawValue)")
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(canvas)
        updateToolbarState()
    }

    // MARK: - Window construction

    private func buildWindow(size: NSSize, display: NSSize, image: NSImage) {
        let window = KeyableWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        // MUST stay false: otherwise AppKit treats a canvas drag as a window
        // drag and mouseDragged never reaches AnnotationCanvas.
        window.isMovableByWindowBackground = Self.backgroundDragEnabled
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.animationBehavior = .alertPanel

        let glass = DragGlassView(frame: NSRect(origin: .zero, size: size))
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 18
        glass.layer?.masksToBounds = true
        // Hairline border drawn on the glass layer itself. A separate full-size
        // border NSView would swallow hit-tests for the blank margin.
        glass.layer?.borderWidth = 1
        glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        glass.autoresizingMask = [.width, .height]
        window.contentView = glass

        // Screenshot card — the current capture, not a previous one.
        let cardY = padding + toolbarHeight + toolbarGap
        let cardFrame = NSRect(x: padding, y: cardY, width: display.width, height: display.height)
        let card = NSView(frame: cardFrame)
        card.wantsLayer = true
        card.layer?.cornerRadius = 9
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor.white.withAlphaComponent(0.30).cgColor
        card.layer?.masksToBounds = true
        glass.addSubview(card)

        let canvas = AnnotationCanvas(image: image)
        canvas.frame = card.bounds
        canvas.autoresizingMask = [.width, .height]
        canvas.onChange = { [weak self] in self?.updateToolbarState() }
        canvas.onToolChange = { [weak self] in self?.updateToolbarState() }
        canvas.onCancel = { [weak self] in self?.cancel() }
        canvas.onDone = { [weak self] in self?.done() }
        canvas.onSave = { [weak self] in self?.save() }
        card.addSubview(canvas)
        self.canvas = canvas

        let toolbar = makeToolbar(width: size.width)
        toolbar.frame.origin = NSPoint(x: (size.width - toolbar.frame.width) / 2, y: 12)
        glass.addSubview(toolbar)

        self.window = window
        updateToolbarState()
    }

    private func makeToolbar(width: CGFloat) -> NSView {
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 11
        glass.layer?.masksToBounds = true
        glass.layer?.borderWidth = 1
        glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        // Row 1 — tools + editing history.
        var toolViews: [NSView] = []
        let tools = Array(AnnotationTool.allCases)
        for (index, tool) in tools.enumerated() {
            let button = makeButton(tool.title, symbol: tool.symbol, action: #selector(selectTool(_:)))
            button.tag = index
            button.toolTip = "\(tool.title) (\(tool.keyCharacter.uppercased()))"
            toolButtons[tool] = button
            toolViews.append(button)
        }
        undoButton = makeButton("撤销", symbol: "arrow.uturn.backward", action: #selector(undo))
        redoButton = makeButton("重做", symbol: "arrow.uturn.forward", action: #selector(redo))
        clearButton = makeButton("清空", symbol: "trash", action: #selector(clear))
        let toolsRow = NSStackView(views: toolViews + [separator(), undoButton!, redoButton!, clearButton!])
        configure(toolsRow)

        // Row 2 — hint + explicit outputs.
        let hint = NSTextField(labelWithString: "")
        hint.font = .systemFont(ofSize: 11, weight: .regular)
        hint.textColor = .secondaryLabelColor
        hintLabel = hint

        let saveButton = makeButton("保存 PNG", symbol: "square.and.arrow.down", action: #selector(save))
        let copyButton = makeButton("复制到剪贴板", symbol: "doc.on.clipboard", action: #selector(done))
        let cancelButton = makeButton("取消", symbol: "xmark", action: #selector(cancel))
        copyButton.bezelStyle = .rounded
        copyButton.isBordered = true
        copyButton.bezelColor = .controlAccentColor
        copyButton.contentTintColor = .white
        copyButton.font = .systemFont(ofSize: 11, weight: .semibold)
        let actionsRow = NSStackView(views: [hint, separator(), saveButton, copyButton, cancelButton])
        configure(actionsRow)

        let container = NSStackView(views: [toolsRow, actionsRow])
        container.orientation = .vertical
        container.alignment = .centerX
        container.spacing = 4
        container.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 10),
            container.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -10),
            container.topAnchor.constraint(equalTo: glass.topAnchor, constant: 5),
            container.bottomAnchor.constraint(equalTo: glass.bottomAnchor, constant: -5)
        ])

        let fitting = container.fittingSize
        glass.frame = NSRect(
            x: 0, y: 0,
            width: min(max(fitting.width + 20, 460), width - 32),
            height: 68
        )
        return glass
    }

    private func configure(_ stack: NSStackView) {
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
    }

    private func separator() -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 1),
            view.heightAnchor.constraint(equalToConstant: 18)
        ])
        return view
    }

    private func makeButton(_ title: String, symbol: String, action: Selector) -> NSButton {
        let button = NSButton(
            title: " " + title,
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(),
            target: self,
            action: action
        )
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.imagePosition = .imageLeading
        button.font = .systemFont(ofSize: 11, weight: .medium)
        button.contentTintColor = .secondaryLabelColor
        button.imageScaling = .scaleProportionallyDown
        return button
    }

    // MARK: - Actions

    @objc private func selectTool(_ sender: NSButton) {
        let tools = Array(AnnotationTool.allCases)
        guard sender.tag >= 0, sender.tag < tools.count else { return }
        canvas?.tool = tools[sender.tag]
        updateToolbarState()
    }

    @objc private func undo() { canvas?.undo() }
    @objc private func redo() { canvas?.redo() }
    @objc private func clear() { canvas?.clear() }

    @objc private func cancel() {
        Diagnostics.log("annotation session cancelled (no output)")
        canvas?.cancelActiveGesture()
        onCancel?()
        finish()
    }

    /// ↩ / ⌘C / 「复制到剪贴板」 → copy and close.
    @objc private func done() {
        guard let data = composedData() else {
            ToastController.shared.show("标注合成失败，可重试或改用保存 PNG", symbol: "exclamationmark.triangle.fill")
            return
        }
        Diagnostics.log("annotation done: shapes=\(canvas?.shapes.count ?? 0) output=\(data.count) bytes")
        let shouldClose = onAction?(.copy(data)) ?? true
        if shouldClose { finish() }
    }

    /// ⌘S / 「保存 PNG」 → write a file but keep the editor open.
    @objc private func save() {
        guard let data = composedData() else {
            ToastController.shared.show("标注合成失败，无法保存", symbol: "exclamationmark.triangle.fill")
            return
        }
        Diagnostics.log("annotation save: \(data.count) bytes (window stays open)")
        _ = onAction?(.save(data))
    }

    private func composedData() -> Data? {
        guard let pngData, let canvas else { return nil }
        if canvas.shapes.isEmpty { return pngData } // no marks → original PNG
        return AnnotationRenderer.render(
            pngData: pngData,
            shapes: canvas.shapes,
            viewSize: canvas.bounds.size
        )
    }

    private func updateToolbarState() {
        guard let canvas else { return }
        let selected: NSColor = .controlAccentColor
        let normal: NSColor = .secondaryLabelColor
        for (tool, button) in toolButtons {
            button.contentTintColor = canvas.tool == tool ? selected : normal
        }
        undoButton?.isEnabled = !canvas.shapes.isEmpty
        redoButton?.isEnabled = canvas.canRedo
        clearButton?.isEnabled = !canvas.shapes.isEmpty
        hintLabel?.stringValue = "\(canvas.tool.hint)  ·  P/A/R/T 切工具  ·  ⌥拖空白移窗口"
    }

    private func finish() {
        canvas?.cancelActiveGesture()
        window?.orderOut(nil)
        window = nil
        canvas = nil
        pngData = nil
        toolButtons.removeAll()
        undoButton = nil
        redoButton = nil
        clearButton = nil
        hintLabel = nil
        onFinish?()
    }
}
