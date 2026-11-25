import AppKit
import Carbon.HIToolbox

/// Registers system-wide hotkeys with Carbon's RegisterEventHotKey.
/// This API needs no Accessibility / Input Monitoring permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    enum RegistrationError: LocalizedError {
        case invalidCombo
        case alreadyTaken
        case failed(OSStatus)
        var errorDescription: String? {
            switch self {
            case .invalidCombo: "Global hotkeys must include ⌘, ⌥, or ⌃ (or use F1–F20)."
            case .alreadyTaken: "Another app has already registered this hotkey."
            case .failed(let status): "macOS refused to register this hotkey (error \(status))."
            }
        }
    }

    private static let signature: OSType = 0x534D_484B // 'SMHK'
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    private init() {}

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            guard hotKeyID.signature == HotKeyCenter.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let id = hotKeyID.id
            // Carbon delivers application events on the main thread.
            MainActor.assumeIsolated { HotKeyCenter.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, &eventHandler)
    }

    /// Registers `combo` and returns a token used to unregister it.
    func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32 {
        var normalized = combo
        normalized.modifiers.remove(.function)
        guard normalized.isValidHotkey else {
            throw RegistrationError.invalidCombo
        }
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(normalized.keyCode), normalized.modifiers.carbonFlags,
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            throw status == OSStatus(eventHotKeyExistsErr) ? RegistrationError.alreadyTaken : RegistrationError.failed(status)
        }
        refs[id] = ref
        handlers[id] = handler
        return id
    }

    func unregister(_ token: UInt32) {
        if let ref = refs.removeValue(forKey: token) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: token)
    }

    func unregisterAll() {
        for token in Array(refs.keys) { unregister(token) }
    }

    private func fire(_ id: UInt32) { handlers[id]?() }
}
