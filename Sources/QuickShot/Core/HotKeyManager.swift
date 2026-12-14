import AppKit
import Carbon.HIToolbox

/// Registers system-wide hotkeys through Carbon's RegisterEventHotKey.
/// This is the system-level path: no Accessibility permission required,
/// no event taps, and it keeps working while another app is frontmost.
final class HotKeyManager {
    static let shared = HotKeyManager()

    struct Failure {
        let combo: HotKeyCombo
        let status: OSStatus
    }

    private struct Registration {
        let ref: EventHotKeyRef
        let action: () -> Void
    }

    private var registrations: [UInt32: Registration] = [:]
    private var nextID: UInt32 = 1
    private var handlerInstalled = false
    private var isPaused = false

    private init() {}

    // MARK: - Public API

    /// Registers a combo. Returns nil on success, or the OSStatus failure.
    /// While paused the registration is skipped (the recorder UI needs the keys).
    @discardableResult
    func register(_ combo: HotKeyCombo, action: @escaping () -> Void) -> OSStatus? {
        installHandlerIfNeeded()
        guard !isPaused else { return nil }
        let id = nextID
        nextID += 1

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x5153_4854), id: id) // 'QSHT'
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        guard status == noErr, let ref else {
            return status == noErr ? OSStatus(-1) : status
        }
        registrations[id] = Registration(ref: ref, action: action)
        return nil
    }

    /// Registers and immediately releases a combo, purely to test availability.
    func probe(_ combo: HotKeyCombo) -> OSStatus? {
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            EventHotKeyID(signature: OSType(0x5153_5052), id: 1), // 'QSPR'
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if let ref { UnregisterEventHotKey(ref) }
        return status == noErr ? nil : status
    }

    func unregisterAll() {
        for (_, reg) in registrations {
            UnregisterEventHotKey(reg.ref)
        }
        registrations.removeAll()
    }

    /// Suspends hotkeys (used while the recorder UI is open so the global combo
    /// does not swallow the keys the user is trying to type in).
    func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused { unregisterAll() }
    }


    /// Diagnostic snapshot: proves whether global hotkeys are actually
    /// registered while a window / menu is open.
    var statusDescription: String {
        "paused=\(isPaused) registered=\(registrations.count)"
    }

    // MARK: - Carbon glue

    fileprivate func dispatch(id: UInt32) {
        guard !isPaused, let reg = registrations[id] else { return }
        reg.action()
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                guard let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                HotKeyManager.shared.dispatch(id: hotKeyID.id)
                return noErr
            },
            1,
            &spec,
            nil,
            nil
        )
        handlerInstalled = true
    }

    static func describe(_ status: OSStatus) -> String {
        switch status {
        case OSStatus(eventHotKeyExistsErr):
            return "该快捷键已被其他应用注册"
        default:
            return "系统拒绝注册（错误码 \(status)）"
        }
    }
}
