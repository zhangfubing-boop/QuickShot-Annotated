import AppKit

/// Small headless entry point used for automated verification from a terminal:
///   QuickShot --capture full --out /tmp/shot.png
///   QuickShot --check-permission
/// It is not used by the normal menu-bar app.
enum CLI {
    static func runIfNeeded() -> Bool {
        let args = CommandLine.arguments
        guard args.count > 1 else { return false }
        guard let command = args.dropFirst().first, command.hasPrefix("--") else { return false }

        switch command {
        case "--capture":
            guard args.count > 2, let mode = parseMode(args[2]) else {
                FileHandle.standardError.write("usage: --capture <region|window|full> [--out path]\n".data(using: .utf8)!)
                exit(2)
            }
            let out = value(of: "--out", in: args)
            exit(capture(mode: mode, out: out))
        case "--check-permission":
            // NOTE: this result belongs to the CLI/shell attribution, NOT to
            // the GUI app launched by LaunchServices. Do not use it as proof
            // that the menu-bar app has Screen Recording access.
            let s = PermissionDiagnostics.capture()
            print(s.preflight ? "granted" : "denied")
            print(PermissionDiagnostics.describe(s))
            Diagnostics.log("check-permission: \(PermissionDiagnostics.describe(s))")
            exit(s.preflight ? 0 : 1)
        case "--diagnose-permission":
            let s = PermissionDiagnostics.capture()
            print(PermissionDiagnostics.describe(s))
            print("TCC attribution: \(s.launchPath)")
            Diagnostics.log("diagnose-permission: \(PermissionDiagnostics.describe(s))")
            exit(0)
        case "--selftest":
            exit(SelfTest.run())
        case "--demo-annotation":
            exit(demoAnnotation())
        case "--demo-canvas":
            exit(demoCanvas())
        case "--demo-tools":
            exit(demoTools())
        case "--demo-gestures":
            exit(demoGestures())
        case "--demo-window":
            // Opens the editor, then falls through to the normal run loop so
            // the window stays visible for visual verification.
            demoWindow()
            return false
        case "--gesture-window":
            // Live editor + replayed down/move/up sequences, kept visible for
            // a real screenshot of the repaired interactions.
            gestureWindow()
            return true
        case "--demo-menu":
            // Boots the real app and pops the status menu, so the shortcut
            // labels can be compared with the user's current preferences.
            return false
        case "--demo-settings":
            // Boots the real app and opens the settings window; the log shows
            // whether global hotkeys survive it.
            return false
        case "--demo-session":
            // Real capture → session editor, exercising the live app path.
            demoSession()
            return true
        case "--version":
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
            print("QuickShot 标注版 \(version)")
            exit(0)
        default:
            return false
        }
    }

    private static func parseMode(_ raw: String) -> CaptureMode? {
        switch raw.lowercased() {
        case "region", "area": return .region
        case "window": return .window
        case "full", "screen": return .fullScreen
        default: return nil
        }
    }

    private static func value(of flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// Headless end-to-end check of the live session path: real capture →
    /// annotation window → optional automatic copy action. Never returns.
    private static func demoSession() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        AnnotationSession.shared.start(mode: .fullScreen)
        if CommandLine.arguments.contains("--auto-copy") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                AnnotationWindowController.shared.performCopy()
            }
        } else if CommandLine.arguments.contains("--auto-save") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                AnnotationWindowController.shared.performSave()
            }
        } else if CommandLine.arguments.contains("--auto-cancel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                AnnotationWindowController.shared.performCancel()
            }
        }
        NSApp.run()
    }

    /// Opens the live editor and replays down/move/up sequences through the
    /// canvas's real gesture path, including tool switches. Kept visible so a
    /// screenshot can confirm the repaired interactions in a real NSWindow.
    private static func gestureWindow() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        guard FileStore.shared.stageExists(),
              let png = try? Data(contentsOf: FileStore.shared.stagingURL) else {
            FileHandle.standardError.write("no staged capture\n".data(using: .utf8)!)
            return
        }
        let editor = AnnotationWindowController.shared
        editor.onFinish = { NSApp.terminate(nil) }
        editor.onAction = { action in
            switch action {
            case .copy(let data): return ClipboardService.copy(pngData: data)
            case .save(let data):
                _ = try? FileStore.shared.save(pngData: data)
                return false
            }
        }
        editor.open(pngData: png)

        // Scale the 960x540 reference trajectory to the live canvas size.
        let live = editor.canvasSize
        let sx = max(live.width, 1) / 960
        let sy = max(live.height, 1) / 540
        let point = { (x: CGFloat, y: CGFloat) -> NSPoint in NSPoint(x: x * sx, y: y * sy) }
        let sequences: [(AnnotationTool, [AnnotationGestureEvent])] = [
            (.arrow, [.down(point(840, 450)), .move(point(720, 380)),
                      .move(point(620, 300)), .up(point(520, 230))]),
            (.rectangle, [.down(point(430, 250)), .move(point(300, 180)), .up(point(120, 80))]),
            (.pen, [.down(point(80, 400)), .move(point(150, 380)), .move(point(230, 420)),
                    .move(point(310, 390)), .up(point(380, 410))]),
            (.rectangle, [.down(point(700, 60)), .move(point(800, 110)), .up(point(890, 150))]),
            (.arrow, [.down(point(90, 200)), .move(point(180, 240)), .up(point(260, 290))])
        ]

        var steps: [() -> Void] = []
        for (tool, events) in sequences {
            steps.append { AnnotationWindowController.shared.performToolSwitch(tool) }
            for event in events {
                steps.append { AnnotationWindowController.shared.performGesture(event) }
            }
        }
        var index = 0
        func step() {
            guard index < steps.count else {
                Diagnostics.log("gesture replay done: \(steps.count) steps, shapes=\(AnnotationWindowController.shared.shapeCount)")
                return
            }
            steps[index]()
            index += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: step)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: step)
        NSApp.run()
    }

    /// Opens the editor on the most recent capture and keeps the app running
    /// (diagnostic only). Uses the same session API as the live capture path.
    private static func demoWindow() {
        _ = NSApplication.shared
        guard FileStore.shared.stageExists(),
              let png = try? Data(contentsOf: FileStore.shared.stagingURL) else {
            FileHandle.standardError.write("no staged capture\n".data(using: .utf8)!)
            return
        }
        let editor = AnnotationWindowController.shared
        editor.onFinish = { NSApp.terminate(nil) }
        editor.onAction = { action in
            switch action {
            case .copy(let data):
                return ClipboardService.copy(pngData: data)
            case .save(let data):
                _ = try? FileStore.shared.save(pngData: data)
                return false
            }
        }
        editor.open(pngData: png)
    }

    /// Renders the actual AnnotationCanvas drawing path offscreen, so the
    /// on-screen preview can be verified without GUI automation.
    private static func demoCanvas() -> Int32 {
        guard FileStore.shared.stageExists(),
              let png = try? Data(contentsOf: FileStore.shared.stagingURL),
              let image = NSImage(data: png) else {
            FileHandle.standardError.write("no staged capture\n".data(using: .utf8)!)
            return 1
        }
        _ = NSApplication.shared
        let size = NSSize(width: 960, height: 540)
        let canvas = AnnotationCanvas(image: image)
        canvas.frame = NSRect(origin: .zero, size: size)
        canvas.addShape(.rectangle(from: CGPoint(x: 150, y: 105),
                                   to: CGPoint(x: 480, y: 280)))
        canvas.addShape(.arrow(from: CGPoint(x: 750, y: 420),
                               to: CGPoint(x: 440, y: 230)))
        canvas.addShape(.pen(points: (0...24).map {
            CGPoint(x: 120 + CGFloat($0) * 22, y: 430 + sin(CGFloat($0) * 0.55) * 22)
        }))
        canvas.addShape(.text(at: CGPoint(x: 560, y: 60),
                              string: "QuickShot 文字标注", fontSize: 26))

        let output = NSImage(size: size)
        output.lockFocus()
        canvas.draw(canvas.bounds)
        output.unlockFocus()
        guard let tiff = output.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write("canvas render failed\n".data(using: .utf8)!)
            return 1
        }
        let destination = URL(fileURLWithPath:
            (value(of: "--out", in: CommandLine.arguments) ?? "/tmp/quickshot-canvas-demo.png")
                .replacingOccurrences(of: "~", with: NSHomeDirectory()))
        try? data.write(to: destination)
        print("canvas \(destination.path) (\(data.count) bytes)")
        return 0
    }

    /// Renders the shapes produced by real down/move/up gesture sequences:
    /// drag-arrow, drag-rectangle (including a reverse drag) and freehand pen.
    /// Proves the repaired interaction produces visible, correct marks.
    private static func demoGestures() -> Int32 {
        guard FileStore.shared.stageExists(),
              let png = try? Data(contentsOf: FileStore.shared.stagingURL),
              let image = NSImage(data: png) else {
            FileHandle.standardError.write("no staged capture\n".data(using: .utf8)!)
            return 1
        }
        _ = NSApplication.shared
        let size = NSSize(width: 960, height: 540)
        let canvas = AnnotationCanvas(image: image)
        canvas.frame = NSRect(origin: .zero, size: size)

        func drive(_ tool: AnnotationTool, _ events: [AnnotationGestureEvent]) {
            var state = AnnotationGesture(tool: tool)
            for event in events {
                if let shape = state.handle(event) { canvas.addShape(shape) }
            }
        }
        let point = { (x: CGFloat, y: CGFloat) -> NSPoint in NSPoint(x: x, y: y) }

        // 1. Arrow: press fixes the tail, drag adjusts direction/length.
        drive(.arrow, [.down(point(840, 450)), .move(point(720, 380)),
                       .move(point(620, 300)), .up(point(520, 230))])
        // 2. Rectangle: press fixes one corner, drag resizes live (reverse drag).
        drive(.rectangle, [.down(point(430, 250)), .move(point(300, 180)), .up(point(120, 80))])
        // 3. Pen: continuous stroke along the dragged trajectory.
        var penEvents: [AnnotationGestureEvent] = [.down(point(80, 400))]
        for step in 1...24 {
            let x = 80 + CGFloat(step) * 26
            penEvents.append(.move(point(x, 400 + sin(CGFloat(step) * 0.5) * 26)))
        }
        penEvents.append(.up(point(710, 400)))
        drive(.pen, penEvents)
        // 4. Consecutive annotations of different tools.
        drive(.rectangle, [.down(point(700, 60)), .move(point(800, 110)), .up(point(890, 150))])
        drive(.arrow, [.down(point(90, 200)), .move(point(180, 240)), .up(point(260, 290))])

        return renderCanvasOffscreen(canvas, size: size, defaultOut: "/tmp/quickshot-gestures-demo.png")
    }

    /// Lock-focus render of a canvas into a PNG, for visual verification.
    private static func renderCanvasOffscreen(_ canvas: AnnotationCanvas,
                                             size: NSSize,
                                             defaultOut: String) -> Int32 {
        let output = NSImage(size: size)
        output.lockFocus()
        canvas.draw(canvas.bounds)
        output.unlockFocus()
        guard let tiff = output.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write("canvas render failed\n".data(using: .utf8)!)
            return 1
        }
        let destination = URL(fileURLWithPath:
            (value(of: "--out", in: CommandLine.arguments) ?? defaultOut)
                .replacingOccurrences(of: "~", with: NSHomeDirectory()))
        try? data.write(to: destination)
        print("gestures \(destination.path) (\(data.count) bytes)")
        return 0
    }

    /// Headless render of all four tools on a real capture, so pen/text
    /// orientation and placement can be inspected without GUI automation.
    private static func demoTools() -> Int32 {
        guard FileStore.shared.stageExists(),
              let png = try? Data(contentsOf: FileStore.shared.stagingURL),
              let size = AnnotationRenderer.imageSize(of: png) else {
            FileHandle.standardError.write("no staged capture; run --capture full first\n".data(using: .utf8)!)
            return 1
        }
        let w = size.width, h = size.height
        let penPoints: [CGPoint] = (0...30).map {
            CGPoint(x: w * 0.10 + w * 0.34 * CGFloat($0) / 30,
                    y: h * 0.74 + sin(CGFloat($0) * 0.55) * h * 0.035)
        }
        let shapes: [AnnotationShape] = [
            .rectangle(from: CGPoint(x: w * 0.14, y: h * 0.16),
                       to: CGPoint(x: w * 0.48, y: h * 0.46)),
            .arrow(from: CGPoint(x: w * 0.80, y: h * 0.70),
                   to: CGPoint(x: w * 0.50, y: h * 0.40)),
            .pen(points: penPoints),
            .text(at: CGPoint(x: w * 0.52, y: h * 0.10),
                  string: "QuickShot 标注测试", fontSize: 26)
        ]
        guard let output = AnnotationRenderer.render(
            pngData: png,
            shapes: shapes,
            viewSize: size,
            strokeWidth: max(8, w / 300)
        ) else {
            FileHandle.standardError.write("four-tool render failed\n".data(using: .utf8)!)
            return 1
        }
        let destination = URL(fileURLWithPath:
            (value(of: "--out", in: CommandLine.arguments) ?? "/tmp/quickshot-tools-demo.png")
                .replacingOccurrences(of: "~", with: NSHomeDirectory()))
        do {
            try? FileManager.default.removeItem(at: destination)
            try output.write(to: destination)
        } catch {
            FileHandle.standardError.write("write failed: \(error)\n".data(using: .utf8)!)
            return 1
        }
        print("tools \(destination.path) (\(output.count) bytes, \(Int(w))x\(Int(h)), shapes=\(shapes.count))")
        return 0
    }

    /// Headless proof that the annotation renderer works on a real screenshot:
    /// adds one red box + one arrow to `last-capture.png` and writes the result.
    private static func demoAnnotation() -> Int32 {
        guard FileStore.shared.stageExists(),
              let png = try? Data(contentsOf: FileStore.shared.stagingURL) else {
            FileHandle.standardError.write("no staged capture; run --capture full first\n".data(using: .utf8)!)
            return 1
        }
        guard let size = AnnotationRenderer.imageSize(of: png) else {
            FileHandle.standardError.write("cannot decode staged PNG\n".data(using: .utf8)!)
            return 1
        }
        let w = size.width
        let h = size.height
        let shapes: [AnnotationShape] = [
            .rectangle(from: CGPoint(x: w * 0.16, y: h * 0.20),
                       to: CGPoint(x: w * 0.50, y: h * 0.52)),
            .arrow(from: CGPoint(x: w * 0.78, y: h * 0.72),
                   to: CGPoint(x: w * 0.46, y: h * 0.44))
        ]
        guard let output = AnnotationRenderer.render(
            pngData: png,
            shapes: shapes,
            viewSize: size,
            strokeWidth: max(8, w / 300)
        ) else {
            FileHandle.standardError.write("annotation render failed\n".data(using: .utf8)!)
            return 1
        }

        let destination = URL(fileURLWithPath:
            (value(of: "--out", in: CommandLine.arguments) ?? "/tmp/quickshot-annotation-demo.png")
                .replacingOccurrences(of: "~", with: NSHomeDirectory()))
        do {
            try? FileManager.default.removeItem(at: destination)
            try output.write(to: destination)
        } catch {
            FileHandle.standardError.write("write failed: \(error)\n".data(using: .utf8)!)
            return 1
        }
        print("annotated \(destination.path) (\(output.count) bytes, \(Int(w))x\(Int(h)))")

        if CommandLine.arguments.contains("--copy") {
            let ok = ClipboardService.copy(pngData: output)
            print("clipboard=\(ok)")
            return ok ? 0 : 1
        }
        return 0
    }

    private static func capture(mode: CaptureMode, out: String?) -> Int32 {
        var finished = false
        var outcome: Result<URL, CaptureError>?

        CaptureService.shared.capture(mode: mode) { result in
            outcome = result
            finished = true
        }

        let deadline = Date().addingTimeInterval(120)
        while !finished, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }

        switch outcome {
        case .success(let url):
            let wantsCopy = CommandLine.arguments.contains("--copy")
            let wantsSave = CommandLine.arguments.contains("--save")
            let result = CapturePipeline.finish(staged: url, copy: wantsCopy, saveToFile: wantsSave)
            print("result: \(result.message)")

            if let out {
                do {
                    let destination = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.copyItem(at: url, to: destination)
                    print("saved \(destination.path)")
                } catch {
                    FileHandle.standardError.write("copy failed: \(error)\n".data(using: .utf8)!)
                    return 1
                }
            } else {
                print("captured \(url.path)")
            }
            return result.copied || !wantsCopy ? 0 : 1
        case .failure(let error):
            FileHandle.standardError.write("failed: \(error.localizedDescription)\n".data(using: .utf8)!)
            return 1
        case .none:
            FileHandle.standardError.write("failed: timeout\n".data(using: .utf8)!)
            return 1
        }
    }
}
