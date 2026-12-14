import AppKit
import Carbon.HIToolbox

/// Headless verification of everything that does not need Screen Recording
/// permission: PNG encoding, clipboard round-trip, file naming, directory
/// creation and the "save last capture" path.
enum SelfTest {
    private static var failures = 0

    static func run() -> Int32 {
        _ = NSApplication.shared
        print("QuickShot self-test")
        print("-------------------")

        // 1. Synthetic PNG (no screen access required)
        guard let png = makeSyntheticPNG() else {
            print("FAIL  encode PNG")
            return 1
        }
        check("encode synthetic PNG", png.count > 1000, "\(png.count) bytes")

        // 2. Directories
        do {
            try FileStore.shared.prepareDirectories()
            check("create ~/Pictures/QuickShot", FileManager.default.fileExists(atPath: FileStore.shared.saveDirectory.path), FileStore.shared.saveDirectory.path)
        } catch {
            check("create ~/Pictures/QuickShot", false, "\(error)")
        }

        // 3. Staging write (what screencapture would produce)
        let staging = FileStore.shared.stagingURL
        do {
            try png.write(to: staging)
            let size = (try? FileManager.default.attributesOfItem(atPath: staging.path)[.size] as? NSNumber)?.intValue ?? 0
            check("write staging file", size == png.count, staging.path)
        } catch {
            check("write staging file", false, "\(error)")
        }

        // 4. Clipboard round-trip
        let copied = ClipboardService.copy(pngData: png)
        let pasteboard = NSPasteboard.general
        let readBack = pasteboard.data(forType: .png)
        let hasTIFF = pasteboard.data(forType: .tiff) != nil
        check("clipboard write (png)", copied && readBack != nil, "png=\(readBack?.count ?? 0) bytes, tiff=\(hasTIFF)")

        // 4b. Clipboard compatibility: sync tools need a real file reference,
        //     and an empty payload must never be reported as a success.
        let fileRef = pasteboard.propertyList(forType: .fileURL) as? String
        let companion = FileStore.shared.clipboardFileURL
        let companionSize = (try? FileManager.default.attributesOfItem(atPath: companion.path)[.size] as? NSNumber)?.intValue ?? 0
        check("clipboard publishes a file URL", fileRef?.hasPrefix("file://") == true, fileRef ?? "nil")
        check("clipboard companion file has real bytes", companionSize == png.count, "\(companionSize) bytes")
        check("clipboard read-back is non-empty", (readBack?.count ?? 0) == png.count)
        check("empty PNG is rejected, not copied", ClipboardService.copy(pngData: Data()) == false)
        check("clipboard still valid after rejected write", (pasteboard.data(forType: .png)?.count ?? 0) > 0)

        // 5. Save with timestamped filename + collision handling
        do {
            let first = try FileStore.shared.saveStagedCopy()
            let second = try FileStore.shared.saveStagedCopy()
            let nameOK = first.lastPathComponent.hasPrefix("QuickShot标注_")
                && first.pathExtension == "png"
                && first.lastPathComponent.contains("_")
            check("save PNG with timestamp name", nameOK, first.lastPathComponent)
            check("collision fallback", first.path != second.path, second.lastPathComponent)
            let savedSize = (try? FileManager.default.attributesOfItem(atPath: first.path)[.size] as? NSNumber)?.intValue ?? 0
            check("saved file is valid PNG", savedSize == png.count, "\(savedSize) bytes")
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        } catch {
            check("save PNG with timestamp name", false, "\(error)")
        }

        // 6. HotKeyCombo formatting
        let region = Preferences.defaultRegion
        check("hotkey display string", region.displayString == "⌃⇧2", region.displayString)
        check("default window hotkey", Preferences.defaultWindow.displayString == "⌃⇧4", Preferences.defaultWindow.displayString)
        check("default fullscreen hotkey", Preferences.defaultFullScreen.displayString == "⌃⇧3", Preferences.defaultFullScreen.displayString)

        // 7. Hotkey registration availability (probe only, released immediately)
        if let status = HotKeyManager.shared.probe(region) {
            check("register ⌃⇧2 globally", false, HotKeyManager.describe(status))
        } else {
            check("register ⌃⇧2 globally", true, "available")
        }

        // 8. Annotation renderer (rectangle + arrow → new PNG)
        let shapes: [AnnotationShape] = [
            .rectangle(from: CGPoint(x: 80, y: 60), to: CGPoint(x: 260, y: 170)),
            .arrow(from: CGPoint(x: 400, y: 240), to: CGPoint(x: 230, y: 130))
        ]
        if let annotated = AnnotationRenderer.render(
            pngData: png,
            shapes: shapes,
            viewSize: NSSize(width: 480, height: 300),
            strokeWidth: 6
        ) {
            let decodes = NSImage(data: annotated) != nil
            check("annotation render (box + arrow)", annotated.count > png.count / 2 && decodes,
                  "\(annotated.count) bytes")
        } else {
            check("annotation render (box + arrow)", false, "renderer returned nil")
        }

        // 9. Four-tool render (box + arrow + pen + text)
        let penPoints: [CGPoint] = (0...12).map {
            CGPoint(x: 20 + CGFloat($0) * 20, y: 250 + sin(CGFloat($0) * 0.7) * 10)
        }
        let allShapes: [AnnotationShape] = [
            .rectangle(from: CGPoint(x: 60, y: 50), to: CGPoint(x: 220, y: 140)),
            .arrow(from: CGPoint(x: 400, y: 240), to: CGPoint(x: 260, y: 150)),
            .pen(points: penPoints),
            .text(at: CGPoint(x: 60, y: 20), string: "文字 Text 123", fontSize: 22)
        ]
        if let all = AnnotationRenderer.render(
            pngData: png,
            shapes: allShapes,
            viewSize: NSSize(width: 480, height: 300),
            strokeWidth: 6
        ) {
            check("render four tools (pen + text)", NSImage(data: all) != nil && all.count > png.count / 2,
                  "\(all.count) bytes")
        } else {
            check("render four tools (pen + text)", false, "renderer returned nil")
        }

        // 10. No marks → the original image, unchanged dimensions
        if let plain = AnnotationRenderer.render(
            pngData: png, shapes: [], viewSize: NSSize(width: 480, height: 300)
        ), let size = AnnotationRenderer.imageSize(of: plain),
           let original = AnnotationRenderer.imageSize(of: png) {
            check("empty annotation keeps original",
                  size.width == original.width && size.height == original.height,
                  "\(Int(size.width))x\(Int(size.height))")
        } else {
            check("empty annotation keeps original", false, "render returned nil")
        }

        // 11. Copy action writes clipboard only — never a file
        let filesBefore = pngCount()
        let copyOutcome = CapturePipeline.finish(pngData: png, action: .copy)
        check("copy action writes clipboard", copyOutcome.copied)
        check("copy action does not save file", pngCount() == filesBefore)

        // 12. Save action writes exactly one PNG (editor stays open)
        let saveOutcome = CapturePipeline.finish(pngData: png, action: .save)
        check("save action writes PNG", saveOutcome.savedURL != nil,
              saveOutcome.savedURL?.lastPathComponent ?? "-")
        check("save action adds one file", pngCount() == filesBefore + 1)
        if let saved = saveOutcome.savedURL {
            try? FileManager.default.removeItem(at: saved)
        }

        // 13. Tool model
        check("default tool is arrow", Preferences.shared.defaultAnnotationTool == .arrow,
              Preferences.shared.defaultAnnotationTool.rawValue)
        check("P/A/R/T key mapping",
              AnnotationTool.tool(for: "p") == .pen &&
              AnnotationTool.tool(for: "a") == .arrow &&
              AnnotationTool.tool(for: "r") == .rectangle &&
              AnnotationTool.tool(for: "t") == .text)

        // 14. Undo / redo / clear history
        if let image = NSImage(data: png) {
            let canvas = AnnotationCanvas(image: image)
            canvas.frame = NSRect(origin: .zero, size: NSSize(width: 480, height: 300))
            canvas.addShape(.rectangle(from: .init(x: 10, y: 10), to: .init(x: 100, y: 100)))
            canvas.undo()
            check("canvas undo + canRedo", canvas.shapes.isEmpty && canvas.canRedo)
            canvas.redo()
            check("canvas redo", canvas.shapes.count == 1)
            canvas.clear()
            check("canvas clear", canvas.shapes.isEmpty && canvas.canRedo)
        } else {
            check("canvas history", false, "cannot decode synthetic PNG")
        }

        // 15. Pointer gesture state machine: the three drag interactions,
        //    tool switching and event conflicts, verified without NSEvents.
        gestureChecks()

        // 16. Menu shortcut display + hotkey suspension policy
        menuAndSettingsChecks()

        // 17. Permission state (informational)
        let granted = ScreenPermission.isGranted
        print(granted ? "INFO  Screen Recording: granted" : "INFO  Screen Recording: NOT granted (manual approval required)")

        print("-------------------")
        print(failures == 0 ? "RESULT: all checks passed" : "RESULT: \(failures) check(s) failed")
        return failures == 0 ? 0 : 1
    }

    // MARK: - Menu shortcuts & hotkey suspension

    private static func keyEvent(_ keyCode: Int, _ flags: NSEvent.ModifierFlags) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: UInt16(keyCode)
        )
    }

    private static func menuAndSettingsChecks() {
        // Menu items must follow the *current* preference, not launch values.
        let item = NSMenuItem(title: "区域截图", action: nil, keyEquivalent: "")
        AppDelegate.applyHotKey(Preferences.defaultRegion, title: "区域截图", to: item)
        check("menu shows the default region shortcut",
              item.keyEquivalent == "2" && item.keyEquivalentModifierMask == [.control, .shift],
              "keyEquivalent=\(item.keyEquivalent)")

        let custom = HotKeyCombo(keyCode: UInt32(kVK_ANSI_7),
                                 carbonModifiers: UInt32(controlKey) | UInt32(optionKey))
        AppDelegate.applyHotKey(custom, title: "区域截图", to: item)
        check("menu follows a changed shortcut",
              item.keyEquivalent == "7" && item.keyEquivalentModifierMask == [.control, .option]
                && item.title == "区域截图",
              "\(custom.displayString) -> \(item.keyEquivalent)")

        let f5 = HotKeyCombo(keyCode: UInt32(kVK_F5), carbonModifiers: UInt32(controlKey))
        AppDelegate.applyHotKey(f5, title: "区域截图", to: item)
        check("F-key shortcut stays readable in the menu title",
              item.keyEquivalent.isEmpty && item.title.contains("⌃F5"), item.title)

        // While the menu tracks, Carbon hotkeys are silent; matching is local.
        if let event = keyEvent(kVK_ANSI_2, [.control, .shift]) {
            check("open-menu monitor matches the region combo", Preferences.defaultRegion.matches(event))
            check("open-menu monitor ignores other combos", !Preferences.defaultFullScreen.matches(event))
        } else {
            check("open-menu monitor event construction", false)
        }
        if let plain = keyEvent(kVK_ANSI_2, []) {
            check("shortcut without modifiers never matches", !Preferences.defaultRegion.matches(plain))
        }

        // Settings window: opening it must not suspend hotkeys; only recording does.
        let model = SettingsModel()
        var transitions: [Bool] = []
        model.onRecordingChange = { transitions.append($0) }
        check("settings model starts idle", model.isRecording == false)
        model.recordingChanged(true)
        check("recording suspends hotkeys", model.isRecording && transitions == [true])
        model.recordingChanged(false)
        check("leaving the recorder restores hotkeys", !model.isRecording && transitions == [true, false])
        let controller = SettingsWindowController()
        check("settings window opens without recording", controller.isRecording == false)
    }

    // MARK: - Helpers

    private static func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }

    private static func describe(_ shape: AnnotationShape?) -> String {
        guard let shape else { return "none" }
        switch shape {
        case .rectangle(let a, let b):
            return "rect(\(Int(a.x)),\(Int(a.y))->\(Int(b.x)),\(Int(b.y)))"
        case .arrow(let a, let b):
            return "arrow(\(Int(a.x)),\(Int(a.y))->\(Int(b.x)),\(Int(b.y)))"
        case .pen(let points): return "pen(\(points.count))"
        case .text: return "text"
        }
    }

    @discardableResult
    private static func gesture(_ tool: AnnotationTool,
                                _ events: [AnnotationGestureEvent]) -> [String] {
        var state = AnnotationGesture(tool: tool)
        return events.compactMap { state.handle($0) }.map { describe($0) }
    }

    private static func gestureChecks() {
        // -- shared contract
        check("window background drag disabled",
              !AnnotationWindowController.backgroundDragEnabled)
        check("stray move/up without down produce no shape",
              gesture(.arrow, [.move(p(10, 10)), .up(p(20, 20))]).isEmpty)
        check("text tool never starts a drag",
              gesture(.text, [.down(p(50, 50)), .move(p(90, 90)), .up(p(120, 120))]).isEmpty)

        // -- arrow: down = start, drag = direction/length, up = commit
        let arrowEvents: [AnnotationGestureEvent] = [
            .down(p(100, 100)), .move(p(140, 120)), .move(p(200, 180)), .up(p(240, 200))
        ]
        check("arrow drag commits start -> end",
              gesture(.arrow, arrowEvents) == ["arrow(100,100->240,200)"])
        check("arrow single click does not create a fixed arrow",
              gesture(.arrow, [.down(p(100, 100)), .up(p(102, 102))]).isEmpty)
        check("arrow direction/length follow the drag",
              gesture(.arrow, [.down(p(100, 100)), .move(p(300, 100)), .up(p(400, 100))])
                == ["arrow(100,100->400,100)"])

        var liveArrow = AnnotationGesture(tool: .arrow)
        _ = liveArrow.handle(.down(p(10, 10)))
        _ = liveArrow.handle(.move(p(60, 60)))
        let arrowPreview1 = describe(liveArrow.preview)
        _ = liveArrow.handle(.move(p(130, 40)))
        let arrowPreview2 = describe(liveArrow.preview)
        check("arrow live preview follows pointer",
              arrowPreview1 == "arrow(10,10->60,60)" && arrowPreview2 == "arrow(10,10->130,40)",
              "\(arrowPreview1) → \(arrowPreview2)")
        check("arrow ends stroke on up",
              liveArrow.handle(.up(p(130, 40))) != nil && !liveArrow.isDrawing && liveArrow.preview == nil)

        // -- rectangle: start/end, real-time resize, reverse drag allowed
        check("rectangle drag commits start -> end",
              gesture(.rectangle, [.down(p(300, 200)), .move(p(220, 150)), .up(p(150, 80))])
                == ["rect(300,200->150,80)"])
        check("rectangle tiny drag ignored",
              gesture(.rectangle, [.down(p(100, 100)), .up(p(103, 103))]).isEmpty)
        var liveRect = AnnotationGesture(tool: .rectangle)
        _ = liveRect.handle(.down(p(50, 50)))
        _ = liveRect.handle(.move(p(150, 120)))
        let rectPreview1 = describe(liveRect.preview)
        _ = liveRect.handle(.move(p(90, 200)))
        let rectPreview2 = describe(liveRect.preview)
        check("rectangle preview updates in real time",
              rectPreview1 == "rect(50,50->150,120)" && rectPreview2 == "rect(50,50->90,200)",
              "\(rectPreview1) → \(rectPreview2)")

        // -- pen: continuous path, one stroke per down/up, many strokes allowed
        let penEvents: [AnnotationGestureEvent] = [
            .down(p(20, 20)), .move(p(40, 30)), .move(p(60, 25)),
            .move(p(80, 45)), .move(p(100, 40)), .up(p(120, 50))
        ]
        let penResult = gesture(.pen, penEvents)
        check("pen follows trajectory and ends on up",
              penResult.count == 1 && penResult[0] == "pen(6)", penResult.description)
        check("pen supports consecutive strokes",
              gesture(.pen, penEvents + penEvents).count == 2)
        check("pen single click ignored",
              gesture(.pen, [.down(p(20, 20)), .up(p(21, 21))]).isEmpty)

        // -- tool switch / event conflict
        var switching = AnnotationGesture(tool: .rectangle)
        _ = switching.handle(.down(p(100, 100)))
        _ = switching.handle(.move(p(200, 200)))
        switching.setTool(.pen)
        check("tool switch discards in-flight stroke",
              !switching.isDrawing && switching.preview == nil
                && switching.handle(.up(p(200, 200))) == nil)
        var switched = AnnotationGesture(tool: .arrow)
        switched.setTool(.pen)
        let switchedResult: [String] = [
            .down(p(10, 10)), .move(p(30, 30)), .up(p(50, 50))
        ].compactMap { switched.handle($0) }.map { describe($0) }
        check("switching tools only activates the new tool",
              switchedResult == ["pen(3)"], switchedResult.description)

        // -- canvas-level: multiple annotations accumulate, tool pinned at down
        if let image = NSImage(data: makeSyntheticPNG() ?? Data()) {
            let canvas = AnnotationCanvas(image: image)
            canvas.frame = NSRect(origin: .zero, size: NSSize(width: 480, height: 300))
            canvas.tool = .arrow
            // Feed real down/move/up through the same state machine the canvas uses.
            var g2 = AnnotationGesture(tool: canvas.tool)
            _ = g2.handle(.down(p(20, 20)))
            _ = g2.handle(.move(p(120, 80)))
            if let s = g2.handle(.up(p(160, 100))) { canvas.addShape(s) }
            canvas.tool = .rectangle
            var g3 = AnnotationGesture(tool: canvas.tool)
            _ = g3.handle(.down(p(200, 60)))
            _ = g3.handle(.move(p(300, 140)))
            if let s = g3.handle(.up(p(330, 180))) { canvas.addShape(s) }
            canvas.tool = .pen
            var g4 = AnnotationGesture(tool: canvas.tool)
            _ = g4.handle(.down(p(50, 250)))
            _ = g4.handle(.move(p(90, 260)))
            _ = g4.handle(.move(p(130, 240)))
            if let s = g4.handle(.up(p(170, 250))) { canvas.addShape(s) }
            check("canvas accumulates multiple annotations across tools",
                  canvas.shapes.count == 3, "\(canvas.shapes.count) shapes")
        } else {
            check("canvas accumulates multiple annotations across tools", false, "no image")
        }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if !ok { failures += 1 }
        print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  —  \(detail)")")
    }

    private static func pngCount() -> Int {
        let items = try? FileManager.default.contentsOfDirectory(
            at: FileStore.shared.saveDirectory, includingPropertiesForKeys: nil
        )
        return items?.filter { $0.pathExtension == "png" }.count ?? 0
    }

    private static func makeSyntheticPNG() -> Data? {
        let size = NSSize(width: 480, height: 300)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(calibratedRed: 0.18, green: 0.55, blue: 0.62, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        let text = "QuickShot self-test"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(
            at: NSPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
            withAttributes: attributes
        )
        image.unlockFocus()

        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
