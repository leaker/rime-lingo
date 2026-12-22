import AppKit
import Carbon
import RimeLingoCore

/// Fetches the shortcuts an application keeps from the input method (`WithheldKeys`).
///
/// While a field of such an application has the keyboard, the shortcuts that can act there
/// are held as system hot keys; each press is handed to the field's controller as the key
/// event it never got. Everything else stays with the application, and in every other
/// application nothing is held.
@MainActor
final class WithheldKeyWatch {
    static let shared = WithheldKeyWatch()

    private var held: [UInt32: (key: WithheldKeys.Key, ref: EventHotKeyRef)] = [:]
    private var lastID: UInt32 = 0
    private var handler: EventHandlerRef?
    private var activationObserver: (any NSObjectProtocol)?
    /// The characters of the layout in use, read once per layout.
    private var layout: (id: String, keyCodes: [Character: UInt16]) = ("", [:])
    /// 'RLwk': tells our hot keys apart in the handler.
    private static let signature: OSType = 0x524C_776B

    private init() {}

    /// Brings the held keys in line with the field that has the keyboard and with what is
    /// open there. Never asks the client anything: it may be blocked by an activation.
    func refresh() {
        let engine = InputEngine.shared
        guard let controller = engine.activeController, WithheldKeys.applies(to: controller.applicationID) else {
            return hold([])
        }
        hold(WithheldKeys.needed(
            bindings: engine.translationBindings, translationEnabled: engine.features.liveTranslation,
            schemeMenu: engine.schemeMenuHotkeys, menuOrActionOpen: controller.quickMenu != nil || controller.polish != nil,
            selectionPreviewOpen: engine.selection.isActive, keyCode: keyCode(for:)))
    }

    /// Gives every key back, e.g. in a secure context.
    func release() { hold([]) }

    private func hold(_ keys: Set<WithheldKeys.Key>) {
        let current = Set(held.values.map(\.key))
        guard keys != current else { return }
        for (id, entry) in held where !keys.contains(entry.key) {
            UnregisterEventHotKey(entry.ref)
            held[id] = nil
        }
        if !keys.isEmpty { installHandlersIfNeeded() }
        for key in keys.subtracting(current) {
            var ref: EventHotKeyRef?
            lastID &+= 1
            let status = RegisterEventHotKey(
                UInt32(key.keyCode), Self.carbonModifiers(key.modifiers), EventHotKeyID(signature: Self.signature, id: lastID),
                GetApplicationEventTarget(), 0, &ref)
            // Fails when another process holds the combination: it stays with that process.
            if status == noErr, let ref { held[lastID] = (key, ref) }
        }
        DebugLog.write("withheld keys held=\(held.count) wanted=\(keys.count)")
    }

    private func pressed(_ id: UInt32) {
        guard let key = held[id]?.key else { return }
        guard let controller = InputEngine.shared.activeController, WithheldKeys.applies(to: controller.applicationID) else {
            return release()
        }
        controller.withheldKeyPressed(key)
    }

    private func installHandlersIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x524C_776B else { return OSStatus(eventNotHandledErr) }
            let pressed = id.id
            // Carbon dispatches hot keys on the main thread's event loop.
            MainActor.assumeIsolated { WithheldKeyWatch.shared.pressed(pressed) }
            return noErr
        }, 1, &spec, nil, &handler)
        // A deactivation can come late or not at all when the user switches applications;
        // the keys must not stay held in the next one.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isWithholding = WithheldKeys.applies(to: app?.bundleIdentifier)
            MainActor.assumeIsolated { if !isWithholding { WithheldKeyWatch.shared.release() } }
        }
    }

    private static func carbonModifiers(_ modifiers: HotkeyFormatter.Modifiers) -> UInt32 {
        var result = 0
        if modifiers.contains(.control) { result |= controlKey }
        if modifiers.contains(.alt) { result |= optionKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        if modifiers.contains(.command) { result |= cmdKey }
        return UInt32(result)
    }

    /// The key that types `character` in the layout the input method is using.
    private func keyCode(for character: Character) -> UInt16? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let idPointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        let id = Unmanaged<CFString>.fromOpaque(idPointer).takeUnretainedValue() as String
        if layout.id != id { layout = (id, Self.keyCodes(of: source)) }
        return layout.keyCodes[character]
    }

    private static func keyCodes(of source: TISInputSource) -> [Character: UInt16] {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let keyboard = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return [:] }
            var result: [Character: UInt16] = [:]
            // The keys of the main block; the keypad types digits too and comes after them.
            for code in UInt16(0)..<51 {
                var deadKeys: UInt32 = 0, length = 0
                var units = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(
                    keyboard, code, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, units.count, &length, &units)
                guard status == noErr, length == 1, let scalar = Unicode.Scalar(units[0]) else { continue }
                if result[Character(scalar)] == nil { result[Character(scalar)] = code }
            }
            return result
        }
    }
}
