import Foundation
@testable import RimeLingoCore
import Testing

struct ShortcutSettingsTests {
    // NSEvent.ModifierFlags raw values.
    private static let capsLock: UInt = 1 << 16, shift: UInt = 1 << 17, control: UInt = 1 << 18
    private static let option: UInt = 1 << 19, command: UInt = 1 << 20, function: UInt = 1 << 23
    private static let hyper = control | option | command

    private func features(_ json: String) throws -> RimeLingoFeatures {
        try JSONDecoder().decode(RimeLingoFeatures.self, from: Data(json.utf8))
    }

    private func bindings(_ body: (inout RimeLingoFeatures) -> Void = { _ in }) -> ShortcutBindings {
        var features = RimeLingoFeatures()
        body(&features)
        return ShortcutBindings(features: features)
    }

    private static let french = TranslationTarget(code: "fr")!, german = TranslationTarget(code: "de")!
    private static let korean = TranslationTarget(code: "ko")!

    /// Every action of the defaults, plus a language that is not in the list.
    private static let sampleActions: [ShortcutAction] = [.english, .japanese, .submit, .language(french)]

    private func language(_ target: TranslationTarget, _ shortcut: String = "") -> RimeLingoFeatures.TranslationLanguage {
        .init(code: target.code, shortcut: shortcut)
    }

    // MARK: - Storage

    @Test func defaultsAreTheOriginalShortcuts() {
        let defaults = bindings()
        #expect(defaults[.english] == "Control+Alt+Super+e")
        #expect(defaults[.japanese] == "Control+Alt+Super+j")
        #expect(defaults[.submit] == "Alt+Return")
        #expect(defaults.languages == [.english, .japanese])
        #expect(RimeLingoFeatures().translationLanguages == [
            language(.english, "Control+Alt+Super+e"), language(.japanese, "Control+Alt+Super+j")
        ])
    }

    @Test func storedShortcutsRoundTripThroughFeatures() throws {
        var features = RimeLingoFeatures()
        features[shortcut: .english] = "Control+Alt+t"
        features[shortcut: .japanese] = ""
        features.translationLanguages.append(language(Self.french, "Control+Alt+f"))
        let decoded = try JSONDecoder().decode(RimeLingoFeatures.self, from: JSONEncoder().encode(features))
        #expect(decoded == features)
        let restored = ShortcutBindings(features: decoded)
        #expect(restored[.english] == "Control+Alt+t")
        #expect(restored[.japanese] == "")
        #expect(restored[.language(Self.french)] == "Control+Alt+f")
        #expect(restored[.submit] == "Alt+Return")
        #expect(restored.languages == [.english, .japanese, Self.french])
    }

    /// The submit shortcut is the only way to insert a translation: it cannot be turned off.
    @Test func anEmptySubmitShortcutCountsAsTheDefault() {
        let cleared = bindings { $0[shortcut: .submit] = "" }
        #expect(cleared[.submit] == "Alt+Return")
        #expect(match(cleared, 36, "\r", Self.option) == .submit)
    }

    /// A language outside the list has no stored shortcut, and giving it one adds nothing.
    @Test func theShortcutOfAnUnlistedLanguageIsNotStored() {
        var features = RimeLingoFeatures()
        features[shortcut: .language(Self.french)] = "Control+Alt+f"
        #expect(features == RimeLingoFeatures())
        #expect(features[shortcut: .language(Self.french)] == "")
        let resolved = ShortcutBindings(features: features)
        #expect(resolved[.language(Self.french)] == "")
        #expect(match(resolved, 3, "f", Self.control | Self.option) == nil)
    }

    // MARK: - Migration

    /// A file written before the language list: the custom English shortcut and the cleared
    /// Japanese one are both kept.
    @Test func legacyShortcutsBecomeTheLanguageList() throws {
        let old = try features(
            #"{"liveTranslation":true,"submitTranslationShortcut":"Alt+Return","translateEnglishShortcut":"Control+Alt+Super+t","translateJapaneseShortcut":""}"#)
        #expect(old.translationLanguages == [language(.english, "Control+Alt+Super+t"), language(.japanese)])
        let resolved = ShortcutBindings(features: old)
        #expect(resolved.languages == [.english, .japanese])
        #expect(resolved[.english] == "Control+Alt+Super+t")
        #expect(resolved[.japanese] == "")
        #expect(match(resolved, 17, "t", Self.hyper) == .language(.english))
        #expect(match(resolved, 38, "j", Self.hyper) == nil)
        #expect(match(resolved, 14, "e", Self.hyper) == nil)
    }

    @Test func aMissingLegacyKeyIsThatLanguagesDefault() throws {
        let old = try features(#"{"translateJapaneseShortcut":"Control+Alt+k"}"#)
        #expect(old.translationLanguages == [language(.english, "Control+Alt+Super+e"), language(.japanese, "Control+Alt+k")])
    }

    @Test func theLanguageListWinsOverLegacyKeys() throws {
        let both = try features(
            #"{"translationLanguages":[{"code":"fr","shortcut":"Control+Alt+f"}],"translateEnglishShortcut":"Control+Alt+Super+t"}"#)
        #expect(both.translationLanguages == [language(Self.french, "Control+Alt+f")])
        #expect(ShortcutBindings(features: both)[.english] == "")
    }

    /// Damaged elements, unknown codes and repeated languages are dropped one by one; codes
    /// take the catalog's spelling.
    @Test func unusableListElementsAreDropped() throws {
        let messy = try features(#"""
            {"usageStats":true,"translationLanguages":[
              {"code":"FR","shortcut":"Control+Alt+f"}, 7, {"code":"de"}, {"code":"xx","shortcut":""},
              {"code":"fr","shortcut":"Control+Alt+g"}, {"code":"zh-hant","shortcut":""}, {"code":3,"shortcut":""}, null]}
            """#)
        #expect(messy.usageStats)
        #expect(messy.translationLanguages == [
            language(Self.french, "Control+Alt+f"), language(TranslationTarget(code: "zh-Hant")!)
        ])
    }

    @Test func anEmptyListStaysEmpty() throws {
        let none = try features(#"{"translationLanguages":[],"translateEnglishShortcut":"Control+Alt+Super+t"}"#)
        #expect(none.translationLanguages.isEmpty)
        let resolved = ShortcutBindings(features: none)
        #expect(resolved.languages.isEmpty)
        #expect(match(resolved, 14, "e", Self.hyper) == nil)
        #expect(match(resolved, 36, "\r", Self.option) == .submit)
    }

    /// A list that is not one, or has nothing usable in it, is damage and not the user
    /// removing every language: the legacy keys or the defaults apply, and the rest of the
    /// file is kept.
    @Test func aDamagedListFallsBackToLegacyKeysOrDefaults() throws {
        for damaged in [#""x""#, "7", #"{"code":"en"}"#, #"[{"code":"xx","shortcut":""}, 7]"#, "null"] {
            let withLegacy = try features(
                #"{"usageStats":true,"translationLanguages":\#(damaged),"translateEnglishShortcut":"Control+Alt+Super+t","translateJapaneseShortcut":""}"#)
            #expect(withLegacy.usageStats, "\(damaged)")
            #expect(withLegacy.translationLanguages == [language(.english, "Control+Alt+Super+t"), language(.japanese)], "\(damaged)")
            let alone = try features(#"{"usageStats":true,"translationLanguages":\#(damaged)}"#)
            #expect(alone.usageStats, "\(damaged)")
            #expect(alone.translationLanguages == RimeLingoFeatures().translationLanguages, "\(damaged)")
        }
    }

    @Test func savingWritesTheListAndDropsLegacyKeys() throws {
        let old = try features(#"{"translateEnglishShortcut":"Control+Alt+Super+t","translateJapaneseShortcut":""}"#)
        let data = try JSONEncoder().encode(old)
        let keys = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(keys["translateEnglishShortcut"] == nil && keys["translateJapaneseShortcut"] == nil)
        let list = try #require(keys["translationLanguages"] as? [[String: String]])
        #expect(list == [["code": "en", "shortcut": "Control+Alt+Super+t"], ["code": "ja", "shortcut": ""]])
        // Reading the file back gives the migrated value: opening Settings alone writes nothing.
        #expect(try JSONDecoder().decode(RimeLingoFeatures.self, from: data) == old)
    }

    @Test func missingValuesFallBackToTheDefaults() throws {
        let old = try features(#"{"liveTranslation":true}"#)
        #expect(ShortcutBindings(features: old) == bindings())
    }

    /// A value of the wrong type costs that shortcut only, never the rest of the file.
    @Test func corruptValuesFallBackWithoutLosingOtherSettings() throws {
        let corrupt = try features(
            #"{"usageStats":true,"translateEnglishShortcut":7,"translateJapaneseShortcut":["x"],"submitTranslationShortcut":null}"#)
        #expect(corrupt.usageStats)
        #expect(ShortcutBindings(features: corrupt) == bindings())
    }

    @Test func unparsableOrUnsafeValuesFallBackToTheDefault() {
        for junk in ["Hyper+e", "Control+", "+", "Control+Alt+nosuchkey", "e", "Shift+j", "Alt+e", "Control+Control+e", "  "] {
            let stored = bindings { $0[shortcut: .english] = junk }
            #expect(stored[.english] == "Control+Alt+Super+e", "\(junk)")
        }
        #expect(bindings { $0[shortcut: .submit] = "Return" }[.submit] == "Alt+Return")
    }

    /// A file written by hand or by another build may hold the same key twice. Submit comes
    /// first, then the languages in list order: the earlier action keeps the key; the later one goes back to its default, or to nothing when an
    /// earlier action already holds that default.
    @Test func storedDuplicatesAreResolvedOnLoad() throws {
        let same = try features(
            #"{"translateEnglishShortcut":"Control+Alt+Super+j","translateJapaneseShortcut":"Super+Alt+Control+J"}"#)
        let resolved = ShortcutBindings(features: same)
        #expect(resolved[.english] == "Control+Alt+Super+j")
        #expect(resolved[.japanese] == "")
        #expect(resolved[.submit] == "Alt+Return")
        #expect(match(resolved, 38, "j", Self.hyper) == .language(.english))

        let custom = bindings {
            $0[shortcut: .english] = "Control+Alt+t"
            $0[shortcut: .japanese] = "Control+Alt+t"
            $0[shortcut: .submit] = "Control+Alt+t"
        }
        // Submit keeps the key over both languages, which go back to their defaults.
        #expect(custom[.submit] == "Control+Alt+t")
        #expect(custom[.english] == "Control+Alt+Super+e")
        #expect(custom[.japanese] == "Control+Alt+Super+j")
        #expect(match(custom, 38, "j", Self.hyper) == .language(.japanese))
        #expect(match(custom, 17, "t", Self.control | Self.option) == .submit)

        // A language on the key of a damaged submit shortcut: submit takes its default back.
        let fallback = bindings {
            $0[shortcut: .english] = "Alt+Return"
            $0[shortcut: .submit] = "Hyper+x"
        }
        #expect(fallback[.submit] == "Alt+Return")
        #expect(fallback[.english] == "Control+Alt+Super+e")
        // A language whose default an earlier action holds ends with nothing.
        let taken = bindings {
            $0[shortcut: .submit] = "Control+Alt+Super+j"
            $0[shortcut: .japanese] = "Control+Alt+Super+j"
        }
        #expect(taken[.submit] == "Control+Alt+Super+j")
        #expect(taken[.japanese] == "")
        // Cleared shortcuts never count as duplicates of each other.
        let cleared = bindings { $0[shortcut: .english] = ""; $0[shortcut: .japanese] = "" }
        #expect(cleared[.english] == "" && cleared[.japanese] == "" && cleared[.submit] == "Alt+Return")
    }

    /// With more languages the rule is the same: list order decides, and a language without
    /// a default ends with no shortcut.
    @Test func duplicatesAmongManyLanguagesFollowTheListOrder() {
        let many = bindings {
            $0.translationLanguages = [
                language(Self.french, "Control+Alt+t"), language(.english, "Control+Alt+t"),
                language(Self.german, "Control+Alt+t"), language(.japanese, "Control+Alt+Super+e"),
                language(Self.korean, "Hyper+k"), language(Self.french, "Control+Alt+x")
            ]
        }
        #expect(many.languages == [Self.french, .english, Self.german, .japanese, Self.korean])
        #expect(many[.language(Self.french)] == "Control+Alt+t")
        #expect(many[.english] == "Control+Alt+Super+e")
        #expect(many[.language(Self.german)] == "")
        // Its stored value went to English as a default; its own default is still free.
        #expect(many[.japanese] == "Control+Alt+Super+j")
        // Damaged, and no default to go back to.
        #expect(many[.language(Self.korean)] == "")
        #expect(match(many, 17, "t", Self.control | Self.option) == .language(Self.french))
        #expect(match(many, 14, "e", Self.hyper) == .language(.english))
        #expect(match(many, 14, "e", Self.hyper, isRepeat: true) == .languageRepeat(.english))
    }

    @Test func storedValuesAreNormalised() {
        let stored = bindings { $0[shortcut: .english] = "Super+Shift+Control+T" }
        #expect(stored[.english] == "Control+Shift+Super+t")
    }

    // MARK: - Matching

    private func match(
        _ bindings: ShortcutBindings, _ keyCode: UInt16, _ characters: String?, _ flags: UInt, isRepeat: Bool = false
    ) -> ShortcutMatch? {
        bindings.match(keyCode: keyCode, characters: characters, eventFlags: flags, isRepeat: isRepeat)
    }

    @Test func defaultsMatchTheirKeys() {
        let defaults = bindings()
        #expect(match(defaults, 14, "e", Self.hyper) == .language(.english))
        #expect(match(defaults, 38, "j", Self.hyper) == .language(.japanese))
        #expect(match(defaults, 36, "\r", Self.option) == .submit)
        // The keypad Enter submits like Return.
        #expect(match(defaults, 76, "\u{3}", Self.option) == .submit)
        #expect(match(defaults, 40, "k", Self.hyper) == nil)
    }

    /// Letters and digits are matched by character like the recorder stores them, so the
    /// key code plays no part; named keys are matched by key code.
    @Test func lettersMatchByCharacterAndNamedKeysByKeyCode() {
        let custom = bindings {
            $0[shortcut: .english] = "Control+Alt+2"
            $0[shortcut: .japanese] = "Control+Alt+grave"
            $0[shortcut: .submit] = "Super+F5"
        }
        #expect(match(custom, 19, "2", Self.control | Self.option) == .language(.english))
        #expect(match(custom, 84, "2", Self.control | Self.option) == .language(.english)) // keypad 2
        #expect(match(custom, 0x32, "`", Self.control | Self.option) == .language(.japanese))
        #expect(match(custom, 0x32, nil, Self.control | Self.option) == .language(.japanese))
        #expect(match(custom, 0x60, nil, Self.command) == .submit)
        // The old defaults no longer match.
        #expect(match(custom, 14, "e", Self.hyper) == nil)
        #expect(match(custom, 36, "\r", Self.option) == nil)
    }

    @Test func modifiersMustBeExact() {
        let defaults = bindings()
        for bits in 0..<16 {
            var flags: UInt = 0
            if bits & 1 != 0 { flags |= Self.control }
            if bits & 2 != 0 { flags |= Self.option }
            if bits & 4 != 0 { flags |= Self.command }
            if bits & 8 != 0 { flags |= Self.shift }
            #expect((match(defaults, 14, "e", flags) != nil) == (flags == Self.hyper))
            #expect((match(defaults, 36, "\r", flags) != nil) == (flags == Self.option))
        }
    }

    @Test func capsLockAndFnAreIgnored() {
        let defaults = bindings()
        #expect(match(defaults, 14, "E", Self.hyper | Self.capsLock) == .language(.english))
        #expect(match(defaults, 38, "j", Self.hyper | Self.function) == .language(.japanese))
        #expect(match(defaults, 36, "\r", Self.option | Self.capsLock | Self.function) == .submit)
    }

    /// A held language shortcut is reported apart, so the host can swallow it without acting.
    @Test func languageRepeatsNeverMatchAsAPress() {
        let defaults = bindings()
        #expect(match(defaults, 14, "e", Self.hyper, isRepeat: true) == .languageRepeat(.english))
        #expect(match(defaults, 38, "j", Self.hyper, isRepeat: true) == .languageRepeat(.japanese))
        #expect(match(defaults, 36, "\r", Self.option, isRepeat: true) == .submit)
    }

    @Test func aClearedShortcutMatchesNothing() {
        let cleared = bindings { $0[shortcut: .english] = "" }
        #expect(cleared[.english] == "")
        #expect(match(cleared, 14, "e", Self.hyper) == nil)
        #expect(match(cleared, 38, "j", Self.hyper) == .language(.japanese))
        // No modifiers and an unbindable key: an empty binding must not match it.
        #expect(match(cleared, 10, "§", 0) == nil)
    }

    // MARK: - Recording

    @Test func acceptsAFreeCombination() {
        let defaults = bindings()
        #expect(defaults.issue(recording: "Control+Alt+t", for: .english) == nil)
        #expect(defaults.issue(recording: "Control+Return", for: .submit) == nil)
        // Recording the value an action already has is not a conflict with itself.
        #expect(defaults.issue(recording: "Control+Alt+Super+e", for: .english) == nil)
    }

    @Test func rejectsDuplicatesAmongTheActions() {
        let defaults = bindings()
        #expect(defaults.issue(recording: "Control+Alt+Super+j", for: .english) == .duplicate(.japanese))
        #expect(defaults.issue(recording: "Control+Alt+Super+e", for: .japanese) == .duplicate(.english))
        #expect(defaults.issue(recording: "Alt+Return", for: .english) == .duplicate(.submit))
        #expect(defaults.issue(recording: "Control+Alt+Super+e", for: .submit) == .duplicate(.english))
        // A cleared shortcut holds nothing.
        let cleared = bindings { $0[shortcut: .japanese] = "" }
        #expect(cleared.issue(recording: "Control+Alt+Super+j", for: .english) == nil)
    }

    @Test func rejectsDuplicatesOfAnyListedLanguage() {
        let three = bindings { $0.translationLanguages.append(language(Self.french, "Control+Alt+f")) }
        #expect(three.issue(recording: "Control+Alt+f", for: .english) == .duplicate(.language(Self.french)))
        #expect(three.issue(recording: "Alt+Control+F", for: .submit) == .duplicate(.language(Self.french)))
        #expect(three.issue(recording: "Control+Alt+f", for: .language(Self.french)) == nil)
        #expect(ShortcutIssue.duplicate(.language(Self.french)).message.contains("翻译为法语"))
        // A language about to be added is checked like a listed one.
        #expect(three.issue(recording: "Control+Alt+f", for: .language(Self.german)) == .duplicate(.language(Self.french)))
        #expect(three.issue(recording: "Alt+Return", for: .language(Self.german)) == .duplicate(.submit))
        #expect(three.issue(recording: "Alt+g", for: .language(Self.german)) == .producesCharacter)
        #expect(three.issue(recording: "Control+Alt+g", for: .language(Self.german)) == nil)
    }

    /// The input method's other recordable hotkeys, as stored for librime: any order of
    /// modifiers, and strings the recorder would never write.
    @Test func rejectsHotkeysHeldByOtherSettings() {
        let defaults = bindings()
        let others = [
            (shortcut: "Control+grave", title: "方案选单快捷键"), (shortcut: "Shift+Control+grave", title: "方案选单快捷键"),
            (shortcut: "F4", title: "方案选单快捷键"), (shortcut: "Control+Shift+Alt+nosuchkey", title: "损坏"),
            (shortcut: "", title: "未设置"), (shortcut: "Super+Control+K", title: "以词定字")
        ]
        for action in Self.sampleActions {
            #expect(defaults.issue(recording: "Control+grave", for: action, others: others) == .taken(by: "方案选单快捷键"))
            #expect(defaults.issue(recording: "Control+Shift+grave", for: action, others: others) == .taken(by: "方案选单快捷键"))
            #expect(defaults.issue(recording: "Control+Super+k", for: action, others: others) == .taken(by: "以词定字"))
            #expect(defaults.issue(recording: "Control+Alt+grave", for: action, others: others) == nil)
        }
        // Without the list nothing changes.
        #expect(defaults.issue(recording: "Control+grave", for: .english) == nil)
        #expect(ShortcutIssue.taken(by: "方案选单快捷键").message.contains("方案选单快捷键"))
    }

    /// The scheme menu's hotkey acts at all times: alone, only a function key is fine.
    @Test func refusesKeysThatWouldStopTypingForTheSchemeMenu() {
        let defaults = bindings()
        func issue(_ key: String) -> ShortcutIssue? {
            defaults.issue(recordingHotkey: key, setting: "switcher.hotkeys", others: [])
        }
        for bare in ["a", "1", "Shift+a", "grave", "space", "Return", "Tab"] { #expect(issue(bare) == .needsModifier, "\(bare)") }
        #expect(issue("Alt+a") == .producesCharacter)
        for fine in ["F4", "Shift+F4", "Control+grave", "Control+a", "Super+Alt+Control+s", "Alt+Tab"] {
            #expect(issue(fine) == nil, "\(fine)")
        }
    }

    /// 以词定字 acts only among candidates: a symbol alone is fine, a key typing needs is not.
    @Test func keepsTypingKeysOutOfPickingACharacter() {
        let defaults = bindings()
        func issue(_ key: String) -> ShortcutIssue? {
            defaults.issue(recordingHotkey: key, setting: "key_binder.select_first_character", others: [])
        }
        for typed in ["a", "2", "Shift+a", "space", "Return", "BackSpace", "Left"] { #expect(issue(typed) == .neededForTyping, "\(typed)") }
        for fine in ["bracketleft", "bracketright", "minus", "Tab", "F2", "Control+a"] { #expect(issue(fine) == nil, "\(fine)") }
    }

    @Test func namesWhoHoldsAHotkeyOfASetting() {
        let defaults = bindings()
        let others = [(shortcut: "bracketright", title: "以词定字：取尾字键")]
        #expect(defaults.issue(recordingHotkey: "bracketright", setting: "key_binder.select_first_character", others: others)
                == .taken(by: "以词定字：取尾字键"))
        #expect(defaults.issue(recordingHotkey: "Control+Alt+Super+m", setting: "switcher.hotkeys", others: others)
                == .duplicate(.quickMenu))
    }

    @Test func proposedHotkeysPassTheSameCheckAsRecordedOnes() {
        let defaults = bindings()
        let first = "key_binder.select_first_character", last = "key_binder.select_last_character"
        let settings = [(id: first, title: "首字键", keys: ["bracketleft"]), (id: last, title: "尾字键", keys: ["bracketright"]),
                        (id: "switcher.hotkeys", title: "方案选单", keys: ["F4"])]
        #expect(defaults.refusals(proposing: [first: ["a"]], settings: settings).keys.sorted() == [first])
        #expect(defaults.refusals(proposing: [first: ["bracketright"], last: ["bracketleft"]], settings: settings).isEmpty)
        #expect(defaults.refusals(proposing: [first: ["minus"], last: ["minus"]], settings: settings).count == 2)
        // The refused one keeps its key, so another proposal cannot take it.
        #expect(defaults.refusals(proposing: [first: ["a"], last: ["bracketleft"]], settings: settings).count == 2)
        // A key already held is not judged again when the list changes.
        #expect(defaults.refusals(proposing: ["switcher.hotkeys": ["F4", "Control+grave"]], settings: settings).isEmpty)
    }

    /// The other direction: a hotkey about to be given to another setting.
    @Test func reportsTheActionHoldingAHotkey() {
        let defaults = bindings()
        #expect(defaults.action(holding: "Control+Alt+Super+e") == .english)
        #expect(defaults.action(holding: "Super+Alt+Control+J") == .japanese)
        #expect(defaults.action(holding: "Alt+Return") == .submit)
        #expect(defaults.action(holding: "Control+grave") == nil)
        #expect(defaults.action(holding: "") == nil)
        #expect(defaults.action(holding: "Hyper+e") == nil)
        let cleared = bindings { $0[shortcut: .english] = "" }
        #expect(cleared.action(holding: "Control+Alt+Super+e") == nil)
        #expect(cleared.action(holding: "") == nil)
        let three = bindings { $0.translationLanguages.append(language(Self.french, "Control+Alt+f")) }
        #expect(three.action(holding: "Alt+Control+f") == .language(Self.french))
        #expect(three.action(holding: "Alt+Control+f")?.title == "翻译为法语")
        #expect(defaults.action(holding: "Alt+Control+f") == nil)
    }

    // MARK: - The quick menu and AI actions

    @Test func theMenuShortcutsMatchAndCanBeChanged() {
        let defaults = bindings()
        #expect(match(defaults, 46, "m", Self.hyper) == .quickMenu)
        #expect(match(defaults, 0, "a", Self.hyper) == .aiActions)
        // The keys they had before belong to the application now, until the user takes them back.
        #expect(match(defaults, 46, "m", Self.control | Self.option) == nil)
        #expect(match(defaults, 35, "p", Self.control | Self.option) == nil)
        for action in Self.sampleActions {
            #expect(defaults.issue(recording: "Control+Alt+Super+m", for: action) == .duplicate(.quickMenu))
            #expect(defaults.issue(recording: "Control+Alt+Super+a", for: action) == .duplicate(.aiActions))
        }
        #expect(defaults.issue(recording: "Control+Alt+m", for: .quickMenu) == nil)
        #expect(defaults.issue(recording: "Alt+m", for: .quickMenu) == .producesCharacter)
        #expect(defaults.issue(recording: "Control+Alt+Super+e", for: .aiActions) == .duplicate(.english))
        #expect(defaults.action(holding: "Super+Alt+Control+M") == .quickMenu)
        let old = bindings { $0[shortcut: .quickMenu] = "Control+Alt+m"; $0[shortcut: .aiActions] = "Control+Alt+p" }
        #expect(match(old, 46, "m", Self.control | Self.option) == .quickMenu)
        #expect(match(old, 35, "p", Self.control | Self.option) == .aiActions)
        #expect(match(old, 46, "m", Self.hyper) == nil)
    }

    /// Both always have a key: an empty or unusable value is the default.
    @Test func theMenuShortcutsCannotBeCleared() throws {
        let damaged = ShortcutBindings(features: try features(#"{"quickMenuShortcut":"","aiActionsShortcut":7}"#))
        #expect(damaged[.quickMenu] == "Control+Alt+Super+m")
        #expect(damaged[.aiActions] == "Control+Alt+Super+a")
        #expect(bindings { $0[shortcut: .aiActions] = "m" }[.aiActions] == "Control+Alt+Super+a")
    }

    /// A features file from before they were configurable: a language that uses the new
    /// default keeps it, and the menu stays at its old key.
    @Test func aLanguageKeepsTheKeyTheMenuMovedTo() throws {
        let stored = ShortcutBindings(features: try features(
            #"{"translationLanguages":[{"code":"fr","shortcut":"Control+Alt+Super+m"},{"code":"de","shortcut":"Control+Alt+Super+a"}]}"#))
        #expect(stored[.language(Self.french)] == "Control+Alt+Super+m")
        #expect(stored[.language(Self.german)] == "Control+Alt+Super+a")
        #expect(stored[.quickMenu] == "Control+Alt+m")
        #expect(stored[.aiActions] == "Control+Alt+p")
    }

    @Test func rejectsBareKeys() {
        let defaults = bindings()
        for bare in ["e", "Shift+e", "F5", "Return", "Shift+Return", "space"] {
            for action in Self.sampleActions {
                #expect(defaults.issue(recording: bare, for: action) == .needsModifier, "\(bare)")
            }
        }
    }

    /// Option with a letter, digit or punctuation key types a character on its own.
    @Test func rejectsOptionCharactersForLanguageShortcuts() {
        let defaults = bindings()
        for typing in ["Alt+e", "Alt+Shift+k", "Alt+3", "Alt+comma", "Alt+space"] {
            #expect(defaults.issue(recording: typing, for: .english) == .producesCharacter, "\(typing)")
            #expect(defaults.issue(recording: typing, for: .japanese) == .producesCharacter, "\(typing)")
        }
        #expect(defaults.issue(recording: "Alt+F5", for: .english) == nil)
        #expect(defaults.issue(recording: "Control+Alt+k", for: .english) == nil)
        #expect(defaults.issue(recording: "Alt+Super+k", for: .japanese) == nil)
    }

    @Test func rejectsWhatCannotBeParsed() {
        #expect(bindings().issue(recording: "Hyper+e", for: .english) == .unsupported)
        #expect(bindings().issue(recording: "", for: .english) == .unsupported)
    }

    @Test func everyIssueNamesItsCauseInChinese() {
        #expect(ShortcutIssue.duplicate(.japanese).message.contains(ShortcutAction.japanese.title))
        #expect(ShortcutIssue.duplicate(.submit).message.contains(ShortcutAction.submit.title))
        #expect(ShortcutIssue.duplicate(.aiActions).message.contains("AI"))
        #expect(ShortcutIssue.duplicate(.quickMenu).message.contains("快捷菜单"))
        for issue: ShortcutIssue in [.unsupported, .needsModifier, .producesCharacter] {
            #expect(!issue.message.isEmpty)
        }
    }

    // MARK: - Hints

    /// Bindings with the submit shortcut moved to ⌃↩, English to ⌃⌥⌘T and Japanese cleared.
    private var customised: ShortcutBindings {
        bindings {
            $0[shortcut: .submit] = "Control+Return"
            $0[shortcut: .english] = "Control+Alt+Super+t"
            $0[shortcut: .japanese] = ""
        }
    }

    private func snapshot(_ status: LiveTranslationSnapshot.Status, _ message: String) -> LiveTranslationSnapshot {
        LiveTranslationSnapshot(
            targetLabel: "英语", status: status, text: "", isStale: false, message: message,
            canSubmit: false, canRetry: status == .failed || status == .overLimit, showsPanel: true)
    }

    /// The input menu has a line for every language, shortcut or not, and while translation
    /// is on, off first and then the other languages.
    @Test func theInputMenuOffersEveryLanguage() {
        typealias Entry = ShortcutBindings.LiveMenuEntry
        let three = bindings { $0.addTranslationLanguage(Self.french) }
        #expect(three.liveMenuEntries(active: nil) == [
            Entry(title: "开启实时翻译：英语", keys: "⌃⌥⌘E", target: .english),
            Entry(title: "开启实时翻译：日语", keys: "⌃⌥⌘J", target: .japanese),
            Entry(title: "开启实时翻译：法语", keys: "", target: Self.french)
        ])
        #expect(three.liveMenuEntries(active: .japanese) == [
            Entry(title: "关闭实时翻译（日语）", keys: "⌃⌥⌘J", target: nil),
            Entry(title: "改为译成英语", keys: "⌃⌥⌘E", target: .english),
            Entry(title: "改为译成法语", keys: "", target: Self.french)
        ])
        let none = bindings { $0.translationLanguages = [] }
        #expect(none.liveMenuEntries(active: nil).isEmpty)
        #expect(customised.liveMenuEntries(active: nil).map(\.keys) == ["⌃⌥⌘T", ""])
    }

    @Test func theStartedHintNamesTheKeysInEffect() {
        let english = bindings().liveStartedHint(for: .english)
        #expect(english.targetLabel == "英语" && english.title == "实时翻译已开启" && english.duration == .seconds(3))
        #expect(english.keys == "打字后 ↩ 上屏原文   ⌥↩ 上屏译文   ⌃⌥⌘E 关闭")
        // Below a draft the submit key is named once there is a translation to insert.
        #expect(english.draftKeys == "↩ 上屏原文   ⌃⌥⌘E 关闭")
        #expect(english.readyKeys == "↩ 上屏原文   ⌥↩ 上屏译文   ⌃⌥⌘E 关闭")
        #expect(bindings().liveStartedHint(for: .japanese).keys == "打字后 ↩ 上屏原文   ⌥↩ 上屏译文   ⌃⌥⌘J 关闭")
        #expect(customised.liveStartedHint(for: .english).keys == "打字后 ↩ 上屏原文   ⌃↩ 上屏译文   ⌃⌥⌘T 关闭")
        // An empty stored submit shortcut is the default one.
        #expect(bindings { $0[shortcut: .submit] = "" }.liveStartedHint(for: .english).keys
            == "打字后 ↩ 上屏原文   ⌥↩ 上屏译文   ⌃⌥⌘E 关闭")
    }

    /// With an empty draft Esc goes to the app, so it is offered only below a draft, and
    /// only for a language without a shortcut.
    @Test func theStartedHintOffersEscOnlyOverADraft() {
        #expect(!bindings().liveStartedHint(for: .english).readyKeys.contains("esc"))
        // A language that is not in the list has no shortcut either.
        for hint in [customised.liveStartedHint(for: .japanese), bindings().liveStartedHint(for: Self.french)] {
            #expect(!hint.keys.contains("esc") && hint.keys.hasSuffix("菜单栏里可关闭"))
            #expect(hint.draftKeys.hasSuffix("esc 上屏原文并关闭") && hint.readyKeys.hasSuffix("esc 上屏原文并关闭"))
        }
    }

    @Test func theStoppedHintSaysWhetherTheSourceWasCommitted() {
        #expect(ShortcutBindings.liveStoppedHint(committedSource: false) == TranslationHint(
            targetLabel: "", title: "翻译已关闭", keys: "", duration: .milliseconds(1500)))
        #expect(ShortcutBindings.liveStoppedHint(committedSource: true) == TranslationHint(
            targetLabel: "", title: "翻译已关闭，原文已上屏", keys: "", duration: .milliseconds(1500)))
    }

    @Test func theSwitchedHintNamesTheNewTarget() {
        #expect(ShortcutBindings.liveSwitchedHint(to: .japanese) == TranslationHint(
            targetLabel: "日语", title: "已切换翻译语言", keys: "", duration: .milliseconds(1500)))
        #expect(ShortcutBindings.liveSwitchedHint(to: Self.french).targetLabel == "法语")
    }

    // MARK: - The language list

    @Test func anAddedLanguageBringsItsDefaultShortcutWhenItIsFree() {
        var features = RimeLingoFeatures()
        features.translationLanguages = []
        features.addTranslationLanguage(.english)
        features.addTranslationLanguage(Self.french)
        // Only English and Japanese have a default.
        #expect(features.translationLanguages == [language(.english, "Control+Alt+Super+e"), language(Self.french)])
    }

    @Test func anAddedLanguageHasNoShortcutWhenItsDefaultIsTaken() {
        // By another language.
        var features = RimeLingoFeatures()
        features.translationLanguages = [language(Self.french, "Control+Alt+Super+e")]
        features.addTranslationLanguage(.english)
        #expect(features.translationLanguages == [language(Self.french, "Control+Alt+Super+e"), language(.english)])
        // By the submit shortcut.
        features = RimeLingoFeatures()
        features.translationLanguages = []
        features.submitTranslationShortcut = "Control+Alt+Super+j"
        features.addTranslationLanguage(.japanese)
        #expect(features.translationLanguages == [language(.japanese)])
        // By another hotkey setting of the input method, in any modifier order.
        features = RimeLingoFeatures()
        features.translationLanguages = []
        features.addTranslationLanguage(.english, others: [("Super+Alt+Control+e", "方案选单")])
        #expect(features.translationLanguages == [language(.english)])
    }

    @Test func addingAListedLanguageChangesNothing() {
        var features = RimeLingoFeatures()
        features[shortcut: .english] = "Control+Alt+t"
        let before = features
        features.addTranslationLanguage(.english)
        features.addTranslationLanguage(.japanese)
        #expect(features == before)
    }

    @Test func languagesMoveWithinTheListOnly() {
        var features = RimeLingoFeatures()
        features.addTranslationLanguage(Self.french)
        let codes = { features.translationLanguages.map(\.code) }
        #expect(codes() == ["en", "ja", "fr"])
        features.moveTranslationLanguage(code: "fr", by: -1)
        #expect(codes() == ["en", "fr", "ja"])
        features.moveTranslationLanguage(code: "en", by: 2)
        #expect(codes() == ["fr", "ja", "en"])
        // Past either end, not in the list, or no distance: nothing moves.
        features.moveTranslationLanguage(code: "fr", by: -1)
        features.moveTranslationLanguage(code: "en", by: 1)
        features.moveTranslationLanguage(code: "ja", by: 5)
        features.moveTranslationLanguage(code: "de", by: -1)
        features.moveTranslationLanguage(code: "ja", by: 0)
        #expect(codes() == ["fr", "ja", "en"])
        // Shortcuts travel with their language.
        #expect(features[shortcut: .english] == "Control+Alt+Super+e")
    }

    @Test func aRemovedLanguageNoLongerMatchesItsShortcut() {
        var features = RimeLingoFeatures()
        #expect(match(ShortcutBindings(features: features), 14, "e", Self.hyper) == .language(.english))
        features.removeTranslationLanguage(code: "en")
        features.removeTranslationLanguage(code: "de")
        #expect(features.translationLanguages == [language(.japanese, "Control+Alt+Super+j")])
        let bindings = ShortcutBindings(features: features)
        #expect(match(bindings, 14, "e", Self.hyper) == nil)
        #expect(match(bindings, 38, "j", Self.hyper) == .language(.japanese))
        #expect(bindings[.english] == "")
    }

    // MARK: - Mode and panel content

    @Test func theModeNeedsItsLanguageInTheList() {
        #expect(bindings().sustainsLive(.english) && bindings().sustainsLive(.japanese))
        // Not in the list.
        #expect(!bindings().sustainsLive(Self.french))
        #expect(!bindings { $0.translationLanguages.removeAll { $0.code == "ja" } }.sustainsLive(.japanese))
        // In the list, the shortcut cleared: the menus still turn it off.
        #expect(bindings { $0[shortcut: .english] = "" }.sustainsLive(.english))
        #expect(bindings { $0[shortcut: .english] = "" }.sustainsLive(.japanese))
        #expect(!bindings { $0.translationLanguages = [] }.sustainsLive(.english))
    }

    @Test func thePanelShowsOneThingAtATime() {
        let started = bindings().liveStartedHint(for: .english)
        let stopped = ShortcutBindings.liveStoppedHint(committedSource: true)
        func content(draft: Bool = false, _ hint: TranslationHint? = nil) -> TranslationPreviewContent {
            .decide(sessionShowsPanel: draft, hint: hint)
        }
        // The mode is on and nothing is typed: no panel at all.
        #expect(content() == .hidden)
        #expect(content(draft: true) == .translation(footnote: ""))
        // Turned on over an empty draft: the hint alone. Over a draft: its keys under the translation.
        #expect(content(started) == .hint(started))
        #expect(content(draft: true, started) == .translation(footnote: started.draftKeys))
        #expect(TranslationPreviewContent.decide(sessionShowsPanel: true, hint: started, canSubmit: true)
            == .translation(footnote: started.readyKeys))
        // Turned off: the session is gone and the notice still shows.
        #expect(content(stopped) == .hint(stopped))
    }

    @Test func theLiveHeaderNamesTheSubmitKeyUnlessTheStatusLineAlreadyDoes() {
        var ready = snapshot(.ready, "")
        ready.canSubmit = true
        #expect(bindings().liveTrailingHint(ready) == "⌥↩ 上屏译文")
        #expect(bindings().liveTrailingHint(snapshot(.updating, "翻译中…")).isEmpty)
        #expect(customised.liveTrailingHint(ready) == "⌃↩ 上屏译文")
        #expect(bindings().liveTrailingHint(snapshot(.failed, "请求失败")).isEmpty)
        #expect(bindings().liveTrailingHint(snapshot(.overLimit, "超过 200 字")).isEmpty)
    }

    @Test func noKeyIsNamedWhileItWouldGoToUnfinishedInput() {
        #expect(bindings().liveMessage(snapshot(.failed, "请求失败"), composing: true) == "请求失败")
        #expect(bindings().liveTrailingHint(snapshot(.ready, ""), composing: true).isEmpty)
        #expect(bindings().selectionFootnote(canReplace: true, canRetry: false, hasPendingInput: true) == "请先完成输入")
    }

    @Test func theLiveMessageNamesTheKeyThatActsOnIt() {
        #expect(bindings().liveMessage(snapshot(.failed, "请求失败")) == "请求失败 · ⌥↩ 重试")
        #expect(bindings().liveMessage(snapshot(.overLimit, "超过 200 字")) == "超过 200 字 · ⌥↩ 翻译")
        #expect(customised.liveMessage(snapshot(.failed, "请求失败")) == "请求失败 · ⌃↩ 重试")
        #expect(customised.liveMessage(snapshot(.overLimit, "超过 200 字")) == "超过 200 字 · ⌃↩ 翻译")
        // Everything else is shown as it is.
        #expect(bindings().liveMessage(snapshot(.updating, "翻译中…")) == "翻译中…")
        #expect(bindings().liveMessage(snapshot(.ready, "")) == "")
        #expect(bindings().liveMessage(snapshot(.waiting, "")) == "")
    }

    /// The message of a real session above the limit, end to end.
    @Test func theLiveMessageOfASessionAboveTheLimit() {
        var session = LiveTranslationSession(id: 1, target: .english)
        _ = session.handle(.sourceChanged(String(repeating: "字", count: LiveTranslationSession.autoTranslateLimit + 1)))
        #expect(bindings().liveMessage(session.snapshot) == "超过 200 字 · ⌥↩ 翻译")
    }

    @Test func theSelectionFootnoteNamesTheKeysInEffect() {
        #expect(bindings().selectionFootnote(canReplace: true, canRetry: false) == "⌥↩ 替换选区   esc 关闭")
        #expect(bindings().selectionFootnote(canReplace: false, canRetry: true) == "⌥↩ 重试   esc 关闭")
        #expect(bindings().selectionFootnote(canReplace: false, canRetry: false) == "esc 关闭")
        #expect(customised.selectionFootnote(canReplace: true, canRetry: false) == "⌃↩ 替换选区   esc 关闭")
        #expect(customised.selectionFootnote(canReplace: false, canRetry: true) == "⌃↩ 重试   esc 关闭")
        #expect(customised.selectionFootnote(canReplace: false, canRetry: false) == "esc 关闭")
    }

    @Test func theSelectionFootnotePointsToLanguagesWithoutAShortcut() {
        let korean = bindings { $0.translationLanguages = [.init(code: "en", shortcut: "Control+Alt+Super+e"), .init(code: "ko", shortcut: "")] }
        #expect(korean.selectionFootnote(canReplace: true, canRetry: false, target: .english)
            == "⌥↩ 替换选区   ⌃⌥⌘A 换其他语言   esc 关闭")
        // Every other language has its key.
        #expect(bindings().selectionFootnote(canReplace: true, canRetry: false, target: .english) == "⌥↩ 替换选区   esc 关闭")
    }

    // MARK: - Session keys

    @Test func sessionKeysFollowTheConfiguredSubmitShortcut() {
        // Matched by the configured shortcut: submits whatever the key is.
        #expect(LiveSessionKey.decision(
            keyCode: 36, option: false, command: false, control: true, shift: false,
            isComposing: false, hasValidTranslation: true, submitMatched: true) == .submit)
        #expect(LiveSessionKey.decision(
            keyCode: 36, option: false, command: false, control: true, shift: false,
            isComposing: true, hasValidTranslation: true, submitMatched: true) == .submitBlocked(.composing))
        // Option+Return is an ordinary key once the shortcut moved.
        #expect(LiveSessionKey.decision(
            keyCode: 36, option: true, command: false, control: false, shift: false,
            isComposing: false, hasValidTranslation: true, submitMatched: false) == .none)
        // Esc keeps exiting.
        #expect(LiveSessionKey.decision(
            keyCode: 53, option: false, command: false, control: false, shift: false,
            isComposing: false, hasValidTranslation: true, submitMatched: false) == .exit)
        // With an empty draft the configured shortcut goes to the app; after a failure it retries.
        #expect(LiveSessionKey.decision(
            keyCode: 36, option: false, command: false, control: true, shift: false,
            isComposing: false, hasValidTranslation: false, submitMatched: true, draftIsEmpty: true) == .none)
        #expect(LiveSessionKey.decision(
            keyCode: 36, option: false, command: false, control: true, shift: false,
            isComposing: false, hasValidTranslation: false, submitMatched: true, canRetry: true) == .retry)
    }

    @Test func selectionPreviewKeysFollowTheConfiguredSubmitShortcut() {
        #expect(SelectionPreviewKey.decision(
            keyCode: 36, option: false, command: false, control: true, shift: false,
            hasMarkedText: false, submitMatched: true) == .replace)
        #expect(SelectionPreviewKey.decision(
            keyCode: 36, option: false, command: false, control: true, shift: false,
            hasMarkedText: true, submitMatched: true) == .replaceBlocked)
        #expect(SelectionPreviewKey.decision(
            keyCode: 36, option: true, command: false, control: false, shift: false,
            hasMarkedText: false, submitMatched: false) == .none)
        #expect(SelectionPreviewKey.decision(
            keyCode: 53, option: false, command: false, control: false, shift: false,
            hasMarkedText: false, submitMatched: false) == .close)
        #expect(SelectionPreviewKey.decision(
            keyCode: 36, option: false, command: false, control: true, shift: false,
            hasMarkedText: false, submitMatched: true, canRetry: true) == .retry)
    }
}

/// Shorthand for the two default languages, for tests only.
extension ShortcutAction {
    static var english: Self { .language(.english) }
    static var japanese: Self { .language(.japanese) }
}

struct DraftCaretShortcutTests {
    @Test func theKeysThatMoveTheCaretInADraftCannotBeRecorded() {
        let bindings = ShortcutBindings(features: RimeLingoFeatures())
        for key in ["Control+a", "Control+e", "Command+Left", "Command+Right"] {
            #expect(bindings.issue(recording: key, for: .quickMenu) == .editsDraft, "\(key)")
        }
        #expect(bindings.issue(recording: "Control+Shift+a", for: .quickMenu) == nil)
    }
}
