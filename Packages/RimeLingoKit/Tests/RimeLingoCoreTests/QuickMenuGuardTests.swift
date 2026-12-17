@testable import RimeLingoCore
import Testing

struct QuickMenuGuardTests {
    typealias Probe = QuickMenuGuard.ClientProbe

    @Test func holdDoesNotOpenWithoutATextClient() {
        // A web page's body: the client locates neither a selection nor a caret.
        let nothing = Probe(locatesSelection: false, locatesCaret: false)
        #expect(!QuickMenuGuard.holdMayOpen(nothing, hasPendingInput: false))
    }

    @Test func holdOpensInATextField() {
        #expect(QuickMenuGuard.holdMayOpen(Probe(locatesSelection: true, locatesCaret: true), hasPendingInput: false))
        // One answer is enough: some clients place the caret but report no selection, or the reverse.
        #expect(QuickMenuGuard.holdMayOpen(Probe(locatesSelection: true, locatesCaret: false), hasPendingInput: false))
        #expect(QuickMenuGuard.holdMayOpen(Probe(locatesSelection: false, locatesCaret: true), hasPendingInput: false))
    }

    @Test func pendingInputAlwaysAllowsTheHold() {
        // A composition or a draft exists only in a text field, whatever the client answers.
        let nothing = Probe(locatesSelection: false, locatesCaret: false)
        #expect(QuickMenuGuard.holdMayOpen(nothing, hasPendingInput: true))
    }

    @Test func holdYieldsToASubmitShortcutOnTheSameModifier() {
        func yields(_ key: ModifierHold.Key, _ submit: String, pending: Bool = true) -> Bool {
            QuickMenuGuard.holdYieldsToSubmit(key: key, submitShortcut: submit, submitPending: pending)
        }
        #expect(yields(.option, "Alt+Return"))                 // the defaults
        #expect(yields(.command, "Super+Return"))
        #expect(yields(.control, "Control+Alt+Return"))        // any one of several modifiers
        #expect(yields(.option, "Control+Alt+Return"))
        // Nothing to submit: the hold opens the menu as everywhere else.
        #expect(!yields(.option, "Alt+Return", pending: false))
        // Another modifier, or no hold key at all.
        #expect(!yields(.control, "Alt+Return"))
        #expect(!yields(.option, "Super+Return"))
        #expect(!yields(.off, "Alt+Return"))
        // A key bound to one side was set apart from the submit shortcut on purpose.
        #expect(!yields(.optionRight, "Alt+Return"))
        #expect(!yields(.optionLeft, "Alt+Return"))
    }

    @Test func watchFollowsTheMenu() {
        var watch = QuickMenuGuard.Watch()
        #expect(!watch.isWatching)
        #expect(watch.menuChanged(isOpen: true, context: 1) == .start)
        #expect(watch.isWatching)
        #expect(watch.event(ownerMenuOpen: true) == .deliver)
        #expect(watch.menuChanged(isOpen: false, context: 1) == .stop)
        #expect(!watch.isWatching)
    }

    @Test func watchMovesToTheLatestMenuWithoutRestarting() {
        var watch = QuickMenuGuard.Watch()
        #expect(watch.menuChanged(isOpen: true, context: 1) == .start)
        // Another field opens its menu before the first one closed.
        #expect(watch.menuChanged(isOpen: true, context: 2) == .none)
        // The first field closing late must not stop the watch of the second.
        #expect(watch.menuChanged(isOpen: false, context: 1) == .none)
        #expect(watch.isWatching)
        #expect(watch.menuChanged(isOpen: false, context: 2) == .stop)
    }

    @Test func watchStopsWhenItsMenuIsGone() {
        var watch = QuickMenuGuard.Watch()
        _ = watch.menuChanged(isOpen: true, context: 1)
        // The context went away or lost its menu without saying so: Esc is released.
        #expect(watch.event(ownerMenuOpen: false) == .stop)
        #expect(!watch.isWatching)
        // Nothing watched: an event is never delivered.
        #expect(watch.event(ownerMenuOpen: true) == .stop)
    }

    @Test func closingTwiceStopsOnce() {
        var watch = QuickMenuGuard.Watch()
        _ = watch.menuChanged(isOpen: true, context: 1)
        #expect(watch.menuChanged(isOpen: false, context: 1) == .stop)
        #expect(watch.menuChanged(isOpen: false, context: 1) == .none)
    }
}
