import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let settingsController = SettingsWindowController()
    private let prefs = Preferences.shared

    private var menuSaveLastItem: NSMenuItem?
    private var menuPermissionItem: NSMenuItem?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        HotKeyManager.shared.setPaused(false)
        AnnotationSession.shared.onFinish = { [weak self] in
            self?.registerHotKeys()
        }

        // Hotkeys stay live while the settings window is merely open: the user
        // can still capture without closing it. They are released only while a
        // recorder field is actually listening for a new combination.
        settingsController.onRecordingChange = { [weak self] recording in
            HotKeyManager.shared.setPaused(recording)
            if !recording { self?.reapplyHotKeys(showAlert: false) }
        }
        settingsController.onClosed = { [weak self] in
            HotKeyManager.shared.setPaused(false)
            self?.reapplyHotKeys(showAlert: true)
        }

        buildStatusItem()
        buildMenu()
        refreshMenuHotKeyLabels()

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Diagnostics.log("launch QuickShot \(version) on \(ProcessInfo.processInfo.operatingSystemVersionString)")
        Diagnostics.log("activationPolicy=\(NSApp.activationPolicy().rawValue) statusItemButton=\(statusItem.button != nil) bundleID=\(Bundle.main.bundleIdentifier ?? "nil")")
        let snapshot = PermissionDiagnostics.capture()
        Diagnostics.log("screenRecording=\(snapshot.preflight ? "granted" : "denied")")
        Diagnostics.log("permission diagnose: \(PermissionDiagnostics.describe(snapshot))")

        let failures = registerHotKeys()
        let registered = [prefs.regionHotKey, prefs.windowHotKey, prefs.fullScreenHotKey]
            .map { $0.displayString }
            .joined(separator: ", ")
        Diagnostics.log("hotkeys registered: \(registered) failures=\(failures.count)")
        failures.forEach { Diagnostics.log("hotkey failure \($0.combo.displayString) status=\($0.status)") }

        if !failures.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.presentHotKeyConflicts(failures)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.checkPermissionOnFirstRun()
        }

        // Diagnostic-only: pops the status menu for a visual check of the
        // shortcut labels against the current preferences.
        if CommandLine.arguments.contains("--demo-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.statusItem.button?.performClick(nil)
            }
        }

        // Diagnostic-only: verifies that opening the settings window no longer
        // kills the global hotkeys (they are released only while recording).
        if CommandLine.arguments.contains("--demo-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                Diagnostics.log("before settings: \(HotKeyManager.shared.statusDescription)")
                self?.openSettings()
                Diagnostics.log("settings open: \(HotKeyManager.shared.statusDescription)")
            }
        }

        // Diagnostic-only: creates /tmp/qs_probe_gui to make a GUI-attributed
        // instance run one real capture, so screencapture's actual result can
        // be checked without Accessibility permission. Never active by default.
        if FileManager.default.fileExists(atPath: "/tmp/qs_probe_gui") {
            Diagnostics.log("GUI probe: sentinel found, running fullScreen capture")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                AnnotationSession.shared.start(mode: .fullScreen)
            }
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - Status item & menu

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(
                systemSymbolName: "camera.viewfinder",
                accessibilityDescription: "QuickShot"
            )
            image?.isTemplate = true
            button.image = image
            button.toolTip = "QuickShot 标注版 — 截图即标注"
        }
        statusItem.menu = menu
    }

    private func buildMenu() {
        menu.autoenablesItems = false
        menu.delegate = self

        menu.addItem(captureItem(
            title: "区域截图", action: #selector(captureRegion),
            combo: prefs.regionHotKey, tag: 1
        ))
        menu.addItem(captureItem(
            title: "窗口截图", action: #selector(captureWindow),
            combo: prefs.windowHotKey, tag: 2
        ))
        menu.addItem(captureItem(
            title: "全屏截图", action: #selector(captureFullScreen),
            combo: prefs.fullScreenHotKey, tag: 3
        ))

        menu.addItem(.separator())

        let saveLast = NSMenuItem(
            title: "保存最近一次截图…",
            action: #selector(saveLastCapture),
            keyEquivalent: "s"
        )
        saveLast.keyEquivalentModifierMask = [.command, .shift]
        saveLast.target = self
        menuSaveLastItem = saveLast
        menu.addItem(saveLast)

        let openFolder = NSMenuItem(
            title: "打开截图文件夹",
            action: #selector(openFolder),
            keyEquivalent: ""
        )
        openFolder.target = self
        menu.addItem(openFolder)

        menu.addItem(.separator())

        let settings = NSMenuItem(
            title: "快捷键设置…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settings.keyEquivalentModifierMask = [.command]
        settings.target = self
        menu.addItem(settings)

        let permission = NSMenuItem(
            title: "屏幕录制权限…",
            action: #selector(openPermissionPane),
            keyEquivalent: ""
        )
        permission.target = self
        menuPermissionItem = permission
        menu.addItem(permission)

        menu.addItem(.separator())

        let about = NSMenuItem(
            title: "关于 QuickShot 标注版",
            action: #selector(showAbout),
            keyEquivalent: ""
        )
        about.target = self
        menu.addItem(about)

        let quit = NSMenuItem(
            title: "退出 QuickShot 标注版",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.target = self
        menu.addItem(quit)
    }

    private func captureItem(title: String, action: Selector, combo: HotKeyCombo, tag: Int) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: combo.menuKeyEquivalent)
        item.keyEquivalentModifierMask = combo.menuModifierFlags
        item.target = self
        item.tag = tag
        return item
    }

    /// Menu titles / key equivalents must follow the preferences, not the
    /// values captured at launch. Called on every menu open and after every
    /// hotkey change, so the displayed shortcut is always the active one.
    private func refreshMenuHotKeyLabels() {
        let bindings: [(tag: Int, title: String, combo: HotKeyCombo)] = [
            (1, "区域截图", prefs.regionHotKey),
            (2, "窗口截图", prefs.windowHotKey),
            (3, "全屏截图", prefs.fullScreenHotKey)
        ]
        for item in menu.items {
            guard let entry = bindings.first(where: { $0.tag == item.tag }) else { continue }
            Self.applyHotKey(entry.combo, title: entry.title, to: item)
        }
    }

    /// Single source of truth for how a capture menu item shows its shortcut.
    /// Kept static and side-effect free so the self-test can verify it.
    static func applyHotKey(_ combo: HotKeyCombo, title: String, to item: NSMenuItem) {
        item.keyEquivalent = combo.menuKeyEquivalent
        item.keyEquivalentModifierMask = combo.menuModifierFlags
        // Keys without a key equivalent (F-keys, arrows) still need to be
        // visible in the menu, so they are appended to the title.
        item.title = combo.menuKeyEquivalent.isEmpty
            ? "\(title)（\(combo.displayString)）"
            : title
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenuHotKeyLabels()
        installMenuKeyMonitor()

        let capturing = CaptureService.shared.isCapturing
        for item in menu.items where (1...3).contains(item.tag) {
            item.isEnabled = !capturing
        }
        menuSaveLastItem?.isEnabled = FileStore.shared.stageExists()

        if let permissionItem = menuPermissionItem {
            let granted = ScreenPermission.isGranted
            permissionItem.title = granted
                ? "屏幕录制权限：已授权"
                : "屏幕录制权限：未授权（查看修复步骤）"
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if let monitor = menuKeyMonitor {
            NSEvent.removeMonitor(monitor)
            menuKeyMonitor = nil
        }
    }

    // MARK: - Hotkeys

    /// Carbon hotkey events are not delivered while a menu is tracking, so a
    /// local monitor covers the "menu is open, press the shortcut" case for
    /// every key — including F-keys that have no NSMenuItem key equivalent.
    private var menuKeyMonitor: Any?

    private func installMenuKeyMonitor() {
        guard menuKeyMonitor == nil else { return }
        menuKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let bindings: [(HotKeyCombo, CaptureMode)] = [
                (self.prefs.regionHotKey, .region),
                (self.prefs.windowHotKey, .window),
                (self.prefs.fullScreenHotKey, .fullScreen)
            ]
            for (combo, mode) in bindings where combo.matches(event) {
                Diagnostics.log("hotkey from open menu: \(mode.displayName) \(combo.displayString)")
                self.menu.cancelTracking()
                self.performCapture(mode)
                return nil
            }
            return event
        }
    }

    private func reapplyHotKeys(showAlert: Bool) {
        let failures = registerHotKeys()
        if showAlert, !failures.isEmpty { presentHotKeyConflicts(failures) }
    }

    @discardableResult
    private func registerHotKeys() -> [HotKeyManager.Failure] {
        HotKeyManager.shared.unregisterAll()
        refreshMenuHotKeyLabels()
        var failures: [HotKeyManager.Failure] = []

        let bindings: [(HotKeyCombo, CaptureMode)] = [
            (prefs.regionHotKey, .region),
            (prefs.windowHotKey, .window),
            (prefs.fullScreenHotKey, .fullScreen)
        ]
        for (combo, mode) in bindings {
            let status = HotKeyManager.shared.register(combo, action: { [weak self] in
                self?.performCapture(mode)
            })
            if let status {
                failures.append(HotKeyManager.Failure(combo: combo, status: status))
            }
        }
        return failures
    }

    /// Called from the settings panel while hotkeys are suspended: probe only,
    /// so the user still gets conflict feedback without stealing keys.
    private func probeHotKeys() -> [HotKeyManager.Failure] {
        var failures: [HotKeyManager.Failure] = []
        for combo in [prefs.regionHotKey, prefs.windowHotKey, prefs.fullScreenHotKey] {
            if let status = HotKeyManager.shared.probe(combo) {
                failures.append(HotKeyManager.Failure(combo: combo, status: status))
            }
        }
        return failures
    }

    // MARK: - Capture

    @objc private func captureRegion() { performCapture(.region) }
    @objc private func captureWindow() { performCapture(.window) }
    @objc private func captureFullScreen() { performCapture(.fullScreen) }

    private func performCapture(_ mode: CaptureMode) {
        AnnotationSession.shared.start(mode: mode)
    }

    // MARK: - Menu actions

    @objc private func saveLastCapture() {
        guard FileStore.shared.stageExists() else {
            ToastController.shared.show("还没有可保存的截图", symbol: "exclamationmark.triangle.fill")
            return
        }
        do {
            let url = try FileStore.shared.saveStagedCopy()
            ToastController.shared.show("已保存 \(url.lastPathComponent)", symbol: "square.and.arrow.down")
        } catch {
            presentError("保存失败：\(error.localizedDescription)")
        }
    }

    @objc private func openFolder() {
        FileStore.shared.openSaveDirectory()
    }

    @objc private func openSettings() {
        settingsController.show { [weak self] in
            guard let self else { return [] }
            // While recording, only probe: registering would steal the keys
            // the recorder is listening for. Otherwise apply immediately.
            if self.settingsController.isRecording { return self.probeHotKeys() }
            return self.registerHotKeys()
        }
    }

    @objc private func openPermissionPane() {
        // Do NOT call request() here: TCC has already recorded a decision, so
        // it returns false without prompting and just adds noise to the log.
        let s = PermissionDiagnostics.capture()
        Diagnostics.log("permission menu: \(PermissionDiagnostics.describe(s))")
        if s.preflight {
            ToastController.shared.show("屏幕录制权限：已授权", symbol: "checkmark.circle.fill")
            return
        }
        presentPermissionAlert()
    }

    @objc private func showAbout() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let alert = NSAlert()
        alert.messageText = "QuickShot 标注版 \(version)"
        alert.informativeText = """
        轻量 macOS 截图工具（菜单栏常驻）——截图后直接进入标注窗口。

        区域截图    \(prefs.regionHotKey.displayString)
        窗口截图    \(prefs.windowHotKey.displayString)
        全屏截图    \(prefs.fullScreenHotKey.displayString)

        标注工具：P 画笔 · A 箭头 · R 框选 · T 文字
        ⌘Z 撤销 · ⌘⇧Z 重做 · ⌘S 保存 PNG · ↩ 或 ⌘C 复制到剪贴板并关闭 · Esc 放弃
        不画任何标注直接 ↩ = 复制原图。

        保存目录：\(FileStore.shared.saveDirectory.path)
        截图与标注仅在本机处理，不联网、不上传。
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Alerts

    private func presentPermissionAlert() {
        let s = PermissionDiagnostics.capture()
        let alert = NSAlert()
        alert.messageText = "“屏幕录制”已开启，但本应用仍被拒绝"
        alert.informativeText = """
        系统设置里开关为开、这里仍提示未授权，通常是 TCC 记录与当前应用签名不匹配（ad-hoc 签名每次重新编译后 cdhash 会变）。

        按顺序做一次：
        1. 菜单「退出 QuickShot 标注版」彻底退出，确认后台无残留进程。
        2. 系统设置 › 隐私与安全性 › 屏幕录制：把「QuickShot 标注版」关 → 开，强制写入新记录。
        3. 从 Finder 双击 /Applications/QuickShot 标注版.app 重新启动。
        4. 仍失败：在【本机终端】（非远程/沙箱终端）执行
           tccutil reset ScreenCapture com.fubing.quickshot.annotated.v2
        然后重启应用，系统会重新弹出授权框。

        当前诊断：\(PermissionDiagnostics.describe(s))
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "复制诊断信息")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            ScreenPermission.openSystemSettings()
        case .alertSecondButtonReturn:
            ClipboardService.copyText(PermissionDiagnostics.describe(s))
            ToastController.shared.show("诊断信息已复制", symbol: "doc.on.clipboard")
        default:
            break
        }
    }

    private func checkPermissionOnFirstRun() {
        // isGranted (CGPreflight) is the authoritative state; request() only
        // triggers the first-time system prompt and its return value is NOT a
        // permission status once TCC has recorded a decision.
        let preflight = ScreenPermission.isGranted
        Diagnostics.log("permission check: preflight=\(preflight ? "granted" : "denied")")
        guard !preflight else { return }
        let prompted = ScreenPermission.request()
        Diagnostics.log("permission request result=\(prompted) (prompt outcome, not current status)")
        // No alert at launch: preflight can be a false negative for GUI
        // attribution. Only surface fix steps when screencapture actually
        // fails, or when the user opens the permission menu item.
        Diagnostics.log("permission launch state: preflight=false (advisory only; real check is screencapture)")
    }

    private func presentHotKeyConflicts(_ failures: [HotKeyManager.Failure]) {
        let lines = failures.map { "· \($0.combo.displayString) — \(HotKeyManager.describe($0.status))" }
        let alert = NSAlert()
        alert.messageText = "部分快捷键注册失败"
        alert.informativeText = (["以下快捷键无法生效："] + lines + ["可在“快捷键设置…”中改用其它组合。"]).joined(separator: "\n")
        alert.alertStyle = .warning
        alert.addButton(withTitle: "修改快捷键")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            openSettings()
        }
    }

    private func presentError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "操作失败"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

}
