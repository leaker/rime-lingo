@testable import RimeLingoCore
import Testing

struct WithheldKeysTests {
    private let layout: [Character: UInt16] = ["e": 14, "j": 38, "k": 40, "s": 1, "m": 46, "a": 0, "p": 35]

    private func needed(
        _ features: RimeLingoFeatures = RimeLingoFeatures(), translation: Bool = true, schemeMenu: [String] = [],
        menu: Bool = false, preview: Bool = false
    ) -> Set<WithheldKeys.Key> {
        WithheldKeys.needed(
            bindings: ShortcutBindings(features: features), translationEnabled: translation,
            schemeMenu: schemeMenu, menuOrActionOpen: menu, selectionPreviewOpen: preview) { layout[$0] }
    }

    private let always: Set<WithheldKeys.Key> = [
        .init(keyCode: 46, modifiers: [.control, .alt, .command], character: "m"),
        .init(keyCode: 0, modifiers: [.control, .alt, .command], character: "a")
    ]

    @Test func onlyZedWithholdsKeys() {
        for id in ["dev.zed.Zed", "dev.zed.Zed-Preview", "dev.zed.Zed-Nightly", "dev.zed.Zed-Dev"] {
            #expect(WithheldKeys.applies(to: id))
        }
        for id in ["com.apple.TextEdit", "dev.zed.Zedless", "", nil] { #expect(!WithheldKeys.applies(to: id)) }
    }

    @Test func holdsTheShortcutsThatCanActNow() {
        #expect(needed(translation: false) == always)
        let translation: Set<WithheldKeys.Key> = [
            .init(keyCode: 14, modifiers: [.control, .alt, .command], character: "e"),
            .init(keyCode: 38, modifiers: [.control, .alt, .command], character: "j")
        ]
        #expect(needed() == always.union(translation))
        // ⌥↩ belongs to the application unless a selection preview waits for it.
        #expect(needed(preview: true) == always.union(translation).union([
            .init(keyCode: 36, modifiers: .alt, character: "\r"),
            .init(keyCode: 76, modifiers: .alt, character: "\u{3}")
        ]))
    }

    @Test func holdsTheSchemeMenuKeys() {
        #expect(needed(translation: false, schemeMenu: ["Control+Alt+Super+s"])
            == always.union([.init(keyCode: 1, modifiers: [.control, .alt, .command], character: "s")]))
        // A key the user went back to is held too; keys without ⌃ or ⌘ arrive by themselves.
        #expect(needed(translation: false, schemeMenu: ["Control+grave", "F4", "Alt+Shift+F4"])
            == always.union([.init(keyCode: 50, modifiers: .control, character: "`")]))
    }

    @Test func returnAndTabAreHeldOnlyWhileAMenuOrActionIsOpen() {
        let extra = needed(translation: false, menu: true).subtracting(always)
        #expect(Set(extra.map(\.keyCode)) == [36, 76, 48])
        #expect(extra.allSatisfy { $0.modifiers.subtracting(.shift).isEmpty })
    }

    @Test func shortcutsTheApplicationPassesOnAreLeftAlone() {
        var features = RimeLingoFeatures()
        features[shortcut: .language(.english)] = "Alt+F5"       // no ⌃ or ⌘: arrives by itself
        features[shortcut: .submit] = "Alt+F6"
        #expect(needed(features, preview: true).map(\.keyCode).sorted() == [0, 38, 46])
        // Moved back to the keys they had before.
        var old = RimeLingoFeatures()
        old[shortcut: .quickMenu] = "Control+Alt+m"
        old[shortcut: .aiActions] = "Control+Alt+p"
        #expect(needed(old, translation: false) == [
            .init(keyCode: 46, modifiers: [.control, .alt], character: "m"), .init(keyCode: 35, modifiers: [.control, .alt], character: "p")
        ])
        // A letter the current layout does not have cannot be held.
        features[shortcut: .language(.english)] = "Control+Alt+Super+q"
        #expect(needed(features).map(\.keyCode).sorted() == [0, 38, 46])
    }
}
