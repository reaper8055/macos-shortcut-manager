import AppKit
import Carbon.HIToolbox

/// Abstraction over global hotkey registration so tests can inject a mock or no-op registry.
@MainActor
protocol HotKeyRegistering: AnyObject, Sendable {
    func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32
    func unregister(_ token: UInt32)
}

@MainActor
final class NoOpHotKeyRegistry: HotKeyRegistering {
    func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32 { 0 }
    func unregister(_ token: UInt32) {}
}

/// Registers system-wide hotkeys with Carbon's RegisterEventHotKey.
/// This API needs no Accessibility / Input Monitoring permission.
@MainActor
final class HotKeyCenter: HotKeyRegistering {
    static let shared = HotKeyCenter()

    enum RegistrationError: LocalizedError {
        case invalidCombo
        case unsupportedModifier
        case alreadyRegisteredInApp
        case alreadyTaken
        case failed(OSStatus)
        var errorDescription: String? {
            switch self {
            case .invalidCombo: "Global hotkeys must include ⌘, ⌥, or ⌃ (or use F1–F20)."
            case .unsupportedModifier: "The fn modifier cannot be used in global hotkeys."
            case .alreadyRegisteredInApp: "This shortcut is already used by another enabled custom hotkey."
            case .alreadyTaken: "Another app has already registered this hotkey."
            case .failed(let status): "macOS refused to register this hotkey (error \(status))."
            }
        }
    }

    private static let signature: OSType = 0x534D_484B // 'SMHK'
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var registeredCombos: [UInt32: KeyCombo] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    private init() {}

    private func installHandlerIfNeeded() throws {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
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
        guard status == noErr else {
            eventHandler = nil
            throw RegistrationError.failed(status)
        }
    }

    private func allocateID() -> UInt32 {
        var candidate = nextID
        while candidate == 0 || refs[candidate] != nil {
            candidate &+= 1
        }
        var next = candidate &+ 1
        if next == 0 { next = 1 }
        nextID = next
        return candidate
    }

    /// Registers `combo` and returns a token used to unregister it.
    func register(_ combo: KeyCombo, handler: @escaping () -> Void) throws -> UInt32 {
        guard combo.isValidHotkey else {
            throw RegistrationError.invalidCombo
        }
        guard !combo.modifiers.contains(.function) else {
            throw RegistrationError.unsupportedModifier
        }
        var normalized = combo
        normalized.modifiers.remove(.numericPad)
        if registeredCombos.values.contains(normalized) {
            throw RegistrationError.alreadyRegisteredInApp
        }
        try installHandlerIfNeeded()
        let id = allocateID()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(normalized.keyCode), normalized.modifiers.carbonFlags,
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            throw status == OSStatus(eventHotKeyExistsErr) ? RegistrationError.alreadyTaken : RegistrationError.failed(status)
        }
        refs[id] = ref
        handlers[id] = handler
        registeredCombos[id] = normalized
        return id
    }

    func unregister(_ token: UInt32) {
        if let ref = refs.removeValue(forKey: token) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: token)
        registeredCombos.removeValue(forKey: token)
    }

    func unregisterAll() {
        for token in Array(refs.keys) { unregister(token) }
    }

    private func fire(_ id: UInt32) { handlers[id]?() }
}
