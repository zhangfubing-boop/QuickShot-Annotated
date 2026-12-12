import AppKit
import Carbon.HIToolbox

/// UserDefaults-backed settings. Small enough to keep in one place.
final class Preferences {
    static let shared = Preferences()

    private let defaults = UserDefaults.standard
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private enum Key {
        static let region = "hotkey.region"
        static let window = "hotkey.window"
        static let fullScreen = "hotkey.fullscreen"
        static let defaultTool = "annotation.defaultTool"
    }

    /// ⌃⇧2  — region capture
    static let defaultRegion = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_2),
        carbonModifiers: UInt32(controlKey) | UInt32(shiftKey)
    )
    /// ⌃⇧4  — window capture
    static let defaultWindow = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_4),
        carbonModifiers: UInt32(controlKey) | UInt32(shiftKey)
    )
    /// ⌃⇧3  — full screen capture
    static let defaultFullScreen = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_3),
        carbonModifiers: UInt32(controlKey) | UInt32(shiftKey)
    )

    var regionHotKey: HotKeyCombo {
        get { combo(Key.region, fallback: Preferences.defaultRegion) }
        set { store(newValue, Key.region) }
    }

    var windowHotKey: HotKeyCombo {
        get { combo(Key.window, fallback: Preferences.defaultWindow) }
        set { store(newValue, Key.window) }
    }

    var fullScreenHotKey: HotKeyCombo {
        get { combo(Key.fullScreen, fallback: Preferences.defaultFullScreen) }
        set { store(newValue, Key.fullScreen) }
    }

    /// Tool selected when the editor opens. iShot switches to the arrow after
    /// the selection is made, so the arrow is the default here too.
    var defaultAnnotationTool: AnnotationTool {
        get {
            guard let raw = defaults.string(forKey: Key.defaultTool),
                  let tool = AnnotationTool(rawValue: raw) else { return .arrow }
            return tool
        }
        set { defaults.set(newValue.rawValue, forKey: Key.defaultTool) }
    }

    func resetHotKeys() {
        regionHotKey = Preferences.defaultRegion
        windowHotKey = Preferences.defaultWindow
        fullScreenHotKey = Preferences.defaultFullScreen
    }

    private func combo(_ key: String, fallback: HotKeyCombo) -> HotKeyCombo {
        guard let data = defaults.data(forKey: key),
              let value = try? decoder.decode(HotKeyCombo.self, from: data) else {
            return fallback
        }
        return value
    }

    private func store(_ value: HotKeyCombo, _ key: String) {
        guard let data = try? encoder.encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
