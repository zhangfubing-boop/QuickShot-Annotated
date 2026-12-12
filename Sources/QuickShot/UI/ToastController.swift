import AppKit

/// Frosted-glass HUD. After a capture it can offer an inline "标注" button
/// that opens the annotation editor without going through the menu.
final class ToastController: NSObject {
    static let shared = ToastController()

    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?
    private var generation = 0
    private var pendingAction: (() -> Void)?
    private var currentGeneration = 0

    private override init() {}

    func show(
        _ text: String,
        symbol: String = "checkmark.circle.fill",
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        generation += 1
        currentGeneration = generation
        hideWorkItem?.cancel()
        pendingAction = action

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.ignoresMouseEvents = (action == nil)
        panel.contentView = makeContentView(text: text, symbol: symbol, actionTitle: actionTitle)
        panel.alphaValue = 0
        position(panel)
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 1
        }

        scheduleHide(after: action == nil ? 1.4 : 3.0)
    }

    private func scheduleHide(after delay: TimeInterval) {
        let snapshot = generation
        let item = DispatchWorkItem { [weak self] in
            self?.hide(generation: snapshot)
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func hide(generation snapshot: Int) {
        guard snapshot == generation, let panel else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            panel.animator().alphaValue = 0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }

    @objc private func runAction() {
        let action = pendingAction
        pendingAction = nil
        generation += 1
        hideWorkItem?.cancel()
        panel?.orderOut(nil)
        action?()
    }

    func mouseEntered(with event: NSEvent) {
        guard panel?.ignoresMouseEvents == false else { return }
        hideWorkItem?.cancel()
    }

    func mouseExited(with event: NSEvent) {
        guard panel?.ignoresMouseEvents == false else { return }
        scheduleHide(after: 0.7)
    }

    // MARK: - Panel

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.sharingType = .none
        panel.isMovable = false
        return panel
    }

    private func makeContentView(text: String, symbol: String, actionTitle: String?) -> NSView {
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 12
        glass.layer?.masksToBounds = true
        glass.layer?.borderWidth = 1
        glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor

        let imageView = NSImageView()
        imageView.image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        imageView.contentTintColor = symbol.contains("exclamation") || symbol.contains("triangle")
            ? .systemOrange
            : .controlAccentColor

        let label = NSTextField(labelWithString: text)
        label.textColor = .labelColor
        label.font = .systemFont(ofSize: 12.5, weight: .medium)

        var views: [NSView] = [imageView, label]
        if let actionTitle {
            let button = NSButton(
                title: actionTitle,
                target: self,
                action: #selector(runAction)
            )
            button.bezelStyle = .rounded
            button.isBordered = true
            button.bezelColor = .controlAccentColor
            button.contentTintColor = .white
            button.font = .systemFont(ofSize: 11, weight: .semibold)
            views.append(button)
        }

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
        ])

        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        glass.addTrackingArea(tracking)
        glass.layoutSubtreeIfNeeded()
        return glass
    }

    private func position(_ panel: NSPanel) {
        guard let content = panel.contentView else { return }
        let size = content.fittingSize
        content.frame = NSRect(origin: .zero, size: size)
        panel.setContentSize(size)

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + 96
        )
        panel.setFrameOrigin(origin)
    }
}
