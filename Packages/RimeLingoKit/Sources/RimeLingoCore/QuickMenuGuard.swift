/// Keeps the quick menu from opening where it cannot be used, and from staying open
/// where no key can reach it. Pure logic; the input method feeds it what it observed.
///
/// Modifier changes reach the input method even when the application has no text field
/// in focus (a web page's body, a canvas), but key presses do not: a menu opened by a
/// hold there could not be closed with Esc or walked with digits.
public enum QuickMenuGuard {
    /// What the client answers about its text when a hold starts and again when it
    /// fires. Positions only, never content.
    public struct ClientProbe: Sendable, Equatable {
        /// The client reports where its selection (or caret) is.
        public var locatesSelection: Bool
        /// The client reports a rectangle for the caret.
        public var locatesCaret: Bool

        public init(locatesSelection: Bool, locatesCaret: Bool) {
            self.locatesSelection = locatesSelection
            self.locatesCaret = locatesCaret
        }
    }

    /// Whether holding the modifier may open the menu here. With a composition or a
    /// draft pending there is a text field by definition. Otherwise one answer about
    /// the text is enough: a client with no text input in focus gives none.
    public static func holdMayOpen(_ probe: ClientProbe, hasPendingInput: Bool) -> Bool {
        hasPendingInput || probe.locatesSelection || probe.locatesCaret
    }

    /// Whether a hold is left to the submit shortcut while a translation waits for it.
    /// The default keys share ⌥ (hold it, or ⌥↩ to submit): Return coming a little late
    /// after ⌥ would open the menu instead of submitting. A key bound to one side keeps
    /// opening the menu: choosing a side sets that key apart, and the other one submits.
    /// `submitShortcut` is in the recorder's notation (see `TranslationShortcutBindings`).
    public static func holdYieldsToSubmit(
        key: ModifierHold.Key, submitShortcut: String, submitPending: Bool
    ) -> Bool {
        guard submitPending, key.sideMask == nil, let flag = key.cocoaFlag,
              let submit = TranslationShortcutBindings.parse(submitShortcut) else { return false }
        return !submit.modifiers.isDisjoint(with: HotkeyFormatter.Modifiers(eventFlags: flag))
    }

    /// Which input context the outside watch (Esc hot key, clicks elsewhere) serves.
    /// The watch must never outlive the menu: a hot key left registered would swallow
    /// Esc everywhere.
    public struct Watch: Sendable, Equatable {
        public enum Change: Sendable, Equatable { case start, stop, none }
        public enum Delivery: Sendable, Equatable {
            /// The menu of the watched context is open: it takes the event.
            case deliver
            /// Nothing to serve any more: stop watching, the event is not ours.
            case stop
        }

        public private(set) var owner: Int?

        public init() {}

        public var isWatching: Bool { owner != nil }

        /// A context's menu opened or closed. The latest open menu owns the watch; a
        /// close from a context that does not own it changes nothing.
        public mutating func menuChanged(isOpen: Bool, context: Int) -> Change {
            if isOpen {
                let wasWatching = owner != nil
                owner = context
                return wasWatching ? .none : .start
            }
            guard owner == context else { return .none }
            owner = nil
            return .stop
        }

        /// An Esc or an outside click arrived. `ownerMenuOpen` is whether the watched
        /// context still exists and still has its menu open.
        public mutating func event(ownerMenuOpen: Bool) -> Delivery {
            guard owner != nil, ownerMenuOpen else {
                owner = nil
                return .stop
            }
            return .deliver
        }
    }
}
