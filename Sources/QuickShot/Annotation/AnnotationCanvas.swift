import AppKit
import Carbon.HIToolbox

/// Interactive canvas: displays the current capture and handles the four
/// annotation tools. The view is NOT flipped; shape drawing uses one explicit
/// top-left transform, matching AnnotationRenderer exactly.
///
/// Pointer state lives entirely in `AnnotationGesture`. The canvas only
/// translates NSEvents into shape-space points, so down/move/up, tool switches
/// and window dragging can never get out of sync.
final class AnnotationCanvas: NSView {

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private let baseImage: NSImage
    private var gesture: AnnotationGesture

    var tool: AnnotationTool {
        get { gesture.tool }
        set {
            // A pending inline text editor belongs to the old tool.
            if textField != nil { commitText() }
            gesture.setTool(newValue) // also discards any in-flight stroke
            needsDisplay = true
            onToolChange?()
        }
    }

    private(set) var shapes: [AnnotationShape] = []
    private var redoStack: [AnnotationShape] = []
    var canRedo: Bool { !redoStack.isEmpty }

    var onChange: (() -> Void)?
    var onToolChange: (() -> Void)?
    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    var onSave: (() -> Void)?

    private var textField: NSTextField?

    init(image: NSImage) {
        self.baseImage = image
        self.gesture = AnnotationGesture()
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// View point (bottom-left origin) → shape point (top-left origin), clamped
    /// to the canvas so a drag that leaves the card cannot draw outside it.
    private func shapePoint(_ event: NSEvent) -> NSPoint {
        let p = convert(event.locationInWindow, from: nil)
        return NSPoint(
            x: min(max(0, p.x), bounds.width),
            y: min(max(0, bounds.height - p.y), bounds.height)
        )
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.current?.imageInterpolation = .high

        // NSImage handles its own orientation in a non-flipped view.
        baseImage.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)

        // Identical transform to the renderer: top-left origin, y downward.
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        for shape in shapes {
            AnnotationRenderer.draw(shape, in: context)
        }
        if let preview = gesture.preview {
            AnnotationRenderer.draw(preview, in: context)
        }
        context.restoreGState()
    }

    // MARK: - Mouse

    /// Single entry point for pointer logic. Real NSEvents and the diagnostic
    /// gesture replay both go through here, so there is one code path to verify.
    func handleGesture(_ event: AnnotationGestureEvent) {
        if let shape = gesture.handle(event) { commit(shape) }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard event.buttonNumber == 0 else { return } // left button only
        if textField != nil {
            commitText() // clicking elsewhere commits the pending text, nothing else
            return
        }
        window?.makeFirstResponder(self)
        let point = shapePoint(event)
        if gesture.tool == .text {
            beginText(at: point)
            return
        }
        handleGesture(.down(point)) // capture start + pin the tool
    }

    override func mouseDragged(with event: NSEvent) {
        guard gesture.isDrawing else { return }
        handleGesture(.move(shapePoint(event)))
    }

    override func mouseUp(with event: NSEvent) {
        guard gesture.isDrawing else { return }
        handleGesture(.up(shapePoint(event)))
    }

    /// Drops any in-flight stroke and inline editor (Esc / window teardown).
    func cancelActiveGesture() {
        if textField != nil { cancelText() }
        gesture.cancel()
        needsDisplay = true
    }

    // MARK: - Text tool (inline editor)

    private func beginText(at point: NSPoint) {
        let height: CGFloat = 32
        let width = min(CGFloat(240), bounds.width)
        let field = NSTextField(frame: NSRect(
            x: min(max(0, point.x), max(0, bounds.width - width)),
            y: min(max(0, bounds.height - point.y - height / 2), max(0, bounds.height - height)),
            width: width,
            height: height
        ))
        field.font = .boldSystemFont(ofSize: AnnotationStyle.textFontSize)
        field.textColor = AnnotationStyle.red
        field.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.94)
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.placeholderString = "输入文字，↩ 提交"
        field.delegate = self
        field.target = self
        field.action = #selector(commitText)
        addSubview(field)
        textField = field
        window?.makeFirstResponder(field)
    }

    @objc private func commitText() {
        guard let field = textField else { return }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty {
            let top = field.frame.origin.y + field.frame.height
            let at = NSPoint(x: field.frame.origin.x, y: bounds.height - top)
            commit(.text(at: at, string: value, fontSize: AnnotationStyle.textFontSize))
        }
        cancelText()
    }

    /// First Esc leaves the inline text field; a second one cancels the session.
    private func cancelText() {
        textField?.removeFromSuperview()
        textField = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    // MARK: - Editing history

    func addShape(_ shape: AnnotationShape) {
        commit(shape)
    }

    private func commit(_ shape: AnnotationShape) {
        shapes.append(shape)
        redoStack.removeAll()
        onChange?()
        needsDisplay = true
    }

    func undo() {
        guard let last = shapes.popLast() else { return }
        redoStack.append(last)
        onChange?()
        needsDisplay = true
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        shapes.append(next)
        onChange?()
        needsDisplay = true
    }

    func clear() {
        guard !shapes.isEmpty else { return }
        redoStack.append(contentsOf: shapes)
        shapes.removeAll()
        onChange?()
        needsDisplay = true
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch Int(event.keyCode) {
        case kVK_Escape:
            if textField != nil {
                cancelText()
            } else if gesture.isDrawing {
                cancelActiveGesture()
            } else {
                onCancel?()
            }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            onDone?()
        case kVK_ANSI_Z where flags.contains(.command):
            if flags.contains(.shift) { redo() } else { undo() }
        case kVK_ANSI_S where flags.contains(.command):
            onSave?()
        case kVK_ANSI_C where flags.contains(.command):
            onDone?()
        default:
            if !flags.contains(.command), !flags.contains(.control), !flags.contains(.option),
               let characters = event.charactersIgnoringModifiers,
               let newTool = AnnotationTool.tool(for: characters) {
                tool = newTool
            } else {
                super.keyDown(with: event)
            }
        }
    }
}

extension AnnotationCanvas: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelText()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitText()
            return true
        }
        return false
    }
}
