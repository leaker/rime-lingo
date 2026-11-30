import AppKit
import Carbon
import RimeLingoCore

/// Closes an open quick menu from outside the input method's key path.
///
/// Keys normally reach the menu through InputMethodKit. An application with no text
/// field in focus delivers none, so a menu left open there could not be closed with
/// Esc. While a menu is open this watch therefore holds Esc as a system hot key and
/// listens for clicks in other applications; both end when the menu closes.
@MainActor
final class MenuDismissWatch {
    static let shared = MenuDismissWatch()

    private var state = QuickMenuGuard.Watch()
    private weak var owner: RimeLingoInputController?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var mouseMonitor: Any?
    /// Esc went down through the hot key and has not come up yet.
    private var escapeDown = false
    /// The menu closed while Esc was still down: the hot key goes when the key comes up,
    /// or the key's repeats would reach the application.
    private var releasePending: Task<Void, Never>?
    /// 'RLqm': tells our hot key apart in the handler.
    private static let signature: OSType = 0x524C_716D

    private init() {}

    /// A controller's menu opened or closed.
    func menuChanged(isOpen: Bool, controller: RimeLingoInputController) {
        let change = state.menuChanged(isOpen: isOpen, context: ObjectIdentifier(controller).hashValue)
        if isOpen { owner = controller }
        switch change {
        case .start: start()
        case .stop: stop()
        case .none: break
        }
    }

    /// The watched controller is gone, or lost its menu without saying so (it was
    /// released while the menu was open): Esc is given back. Asked at every activation.
    func dropIfOrphaned() {
        guard state.isWatching else { return }
        _ = liveOwner()
    }

    private func start() {
        installHandlerIfNeeded()
        releasePending?.cancel()
        releasePending = nil
        if hotKey == nil {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: 1)
            // Fails when another process holds bare Esc: the key then arrives the usual way.
            let status = RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetApplicationEventTarget(), 0, &ref)
            hotKey = status == noErr ? ref : nil
        }
        DebugLog.write("menu watch start hotkey=\(hotKey != nil)")
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
            // AppKit calls global monitors on the main thread.
            MainActor.assumeIsolated { MenuDismissWatch.shared.clickedElsewhere() }
        }
    }

    private func stop() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        owner = nil
        DebugLog.write("menu watch stop escDown=\(escapeDown)")
        guard escapeDown, hotKey != nil else { return releaseHotKey() }
        // Esc closed the menu and is still held. Bounded: a lost key-up must not keep Esc.
        releasePending?.cancel()
        releasePending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.releaseHotKey()
        }
    }

    private func releaseHotKey() {
        releasePending?.cancel()
        releasePending = nil
        escapeDown = false
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    private func escapeReleased() {
        escapeDown = false
        if !state.isWatching { releaseHotKey() }
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        let specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x524C_716D else { return OSStatus(eventNotHandledErr) }
            let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
            // Carbon dispatches hot keys on the main thread's event loop.
            MainActor.assumeIsolated {
                if released { MenuDismissWatch.shared.escapeReleased() } else { MenuDismissWatch.shared.escapePressed() }
            }
            return noErr
        }, specs.count, specs, nil, &handler)
    }

    /// The controller to act on, or nil after stopping because its menu is gone.
    private func liveOwner() -> RimeLingoInputController? {
        let controller = owner
        switch state.event(ownerMenuOpen: controller?.quickMenu != nil) {
        case .deliver: return controller
        case .stop:
            stop()
            return nil
        }
    }

    private func escapePressed() {
        DebugLog.write("menu watch esc")
        escapeDown = true
        // Held only for the key to come up (the menu is already closed): nothing to do.
        guard state.isWatching else { return }
        liveOwner()?.menuEscapePressed()
    }

    private func clickedElsewhere() {
        DebugLog.write("menu watch click")
        liveOwner()?.closeMenu()
    }
}
