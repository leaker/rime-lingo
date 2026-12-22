/// Key presses an application keeps to itself instead of offering them to the input
/// method, and which of them the input method has to fetch another way.
///
/// Zed looks at a key before the input method does. Unless marked text is showing, it
/// never passes on a combination with ⌃ or ⌘ (`handle_key_event` in gpui's macOS window),
/// and Return and Tab only when it has no use for them. Modifier changes do arrive. The
/// input method therefore holds these keys as system hot keys while a field of such an
/// application has the keyboard.
public enum WithheldKeys {
    /// Zed and its Preview, Nightly and Dev builds.
    public static func applies(to bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return bundleID == "dev.zed.Zed" || bundleID.hasPrefix("dev.zed.Zed-")
    }

    public struct Key: Sendable, Hashable {
        public let keyCode: UInt16
        public let modifiers: HotkeyFormatter.Modifiers
        /// What the key types without modifiers, for building the key event.
        public let character: String

        public init(keyCode: UInt16, modifiers: HotkeyFormatter.Modifiers, character: String) {
            self.keyCode = keyCode
            self.modifiers = modifiers
            self.character = character
        }
    }

    private static let returnKey: UInt16 = 0x24, enterKey: UInt16 = 0x4c, tabKey: UInt16 = 0x30

    /// The keys to hold right now, and no others: a held key never reaches the application.
    /// - Parameters:
    ///   - schemeMenu: librime's hotkeys for the scheme menu. The shipped one is free in Zed; a
    ///     key the user chose works there as everywhere else, whatever Zed does with it.
    ///   - menuOrActionOpen: the quick menu or an AI action owns the keyboard (Return, Tab).
    ///   - selectionPreviewOpen: the submit shortcut replaces the selected text.
    ///   - keyCode: the key that types a letter or digit in the current layout.
    public static func needed(
        bindings: TranslationShortcutBindings, translationEnabled: Bool, schemeMenu: [String],
        menuOrActionOpen: Bool, selectionPreviewOpen: Bool, keyCode: (Character) -> UInt16?
    ) -> Set<Key> {
        // ⌃⌥M (quick menu) and ⌃⌥P (AI actions) are matched by key position.
        var keys: Set<Key> = [
            Key(keyCode: 46, modifiers: [.control, .alt], character: "m"),
            Key(keyCode: 35, modifiers: [.control, .alt], character: "p")
        ]
        for shortcut in schemeMenu { keys.formUnion(held(for: shortcut, keyCode: keyCode)) }
        if menuOrActionOpen {
            keys.insert(Key(keyCode: returnKey, modifiers: [], character: "\r"))
            keys.insert(Key(keyCode: enterKey, modifiers: [], character: "\u{3}"))
            keys.insert(Key(keyCode: tabKey, modifiers: [], character: "\t"))
            keys.insert(Key(keyCode: tabKey, modifiers: .shift, character: "\t"))
        }
        guard translationEnabled else { return keys }
        for language in bindings.languages {
            keys.formUnion(held(for: bindings[.language(language)], keyCode: keyCode))
        }
        // With a draft the field shows marked text and the shortcut arrives by itself; a
        // selection preview leaves the field as it is.
        if selectionPreviewOpen { keys.formUnion(held(for: bindings[.submit], keyCode: keyCode)) }
        return keys
    }

    /// The hot keys for a shortcut, none when the application passes it on.
    private static func held(for shortcut: String, keyCode: (Character) -> UInt16?) -> [Key] {
        guard let parsed = TranslationShortcutBindings.parse(shortcut) else { return [] }
        let code: UInt16?, character: String
        if let named = HotkeyFormatter.namedKeys.first(where: { $0.value == parsed.key }) {
            code = named.key
            // librime tells punctuation keys apart by what they type.
            let typed = HotkeyFormatter.displayKeys[parsed.key].flatMap { $0.count == 1 && $0.first?.isASCII == true ? $0 : nil }
            character = named.key == returnKey ? "\r" : named.key == tabKey ? "\t" : typed ?? ""
        } else {
            code = parsed.key.first.flatMap(keyCode)
            character = parsed.key
        }
        guard let code, code == returnKey || code == tabKey || !parsed.modifiers.isDisjoint(with: [.control, .command])
        else { return [] }
        let key = Key(keyCode: code, modifiers: parsed.modifiers, character: character)
        // The keypad Enter stands for Return.
        return code == returnKey ? [key, Key(keyCode: enterKey, modifiers: parsed.modifiers, character: "\u{3}")] : [key]
    }
}
