/// The actions with a configurable shortcut that RimeLingo handles itself: translating into
/// each target language, submitting the translation, and opening the quick menu or its AI
/// page. (Hotkeys that librime handles are catalog settings.)
public enum ShortcutAction: Sendable, Hashable {
    case language(TranslationTarget)
    case submit
    /// Opens the quick menu.
    case quickMenu
    /// Opens the quick menu at 「AI 处理」, for the selected or just typed text.
    case aiActions

    /// In the key recorder's notation (see `HotkeyFormatter`); empty for a language
    /// without a default. ⌃⌥⌘ with a letter is almost unused by applications; ⌃⌥ alone is
    /// VoiceOver's modifier, and JetBrains IDEs use ⌃⌥M.
    public var defaultShortcut: String {
        switch self {
        case let .language(target): target.defaultShortcut
        case .submit: "Alt+Return"
        case .quickMenu: "Control+Alt+Super+m"
        case .aiActions: "Control+Alt+Super+a"
        }
    }

    /// Taken when a language already holds the default, so that the menu always has a key:
    /// the one it had before its default moved.
    var alternativeShortcut: String {
        switch self {
        case .language, .submit: ""
        case .quickMenu: "Control+Alt+m"
        case .aiActions: "Control+Alt+p"
        }
    }

    public var title: String {
        switch self {
        case let .language(target): "翻译为\(target.displayName)"
        case .submit: "提交译文"
        case .quickMenu: "快捷菜单"
        case .aiActions: "AI 处理"
        }
    }

    public var target: TranslationTarget? {
        switch self {
        case let .language(target): target
        case .submit, .quickMenu, .aiActions: nil
        }
    }
}

extension RimeLingoFeatures {
    /// The stored value of a shortcut, as written by the settings application.
    /// A language that is not in `translationLanguages` reads as empty, and setting its
    /// shortcut changes nothing: the language has to be added to the list first.
    public subscript(shortcut action: ShortcutAction) -> String {
        get {
            switch action {
            case let .language(target): translationLanguages.first { $0.code == target.code }?.shortcut ?? ""
            case .submit: submitTranslationShortcut
            case .quickMenu: quickMenuShortcut
            case .aiActions: aiActionsShortcut
            }
        }
        set {
            switch action {
            case let .language(target):
                guard let index = translationLanguages.firstIndex(where: { $0.code == target.code }) else { return }
                translationLanguages[index].shortcut = newValue
            case .submit: submitTranslationShortcut = newValue
            case .quickMenu: quickMenuShortcut = newValue
            case .aiActions: aiActionsShortcut = newValue
            }
        }
    }

    // MARK: - The language list

    /// Appends `target` to the enabled languages; nothing changes when it is already
    /// there. It brings its default shortcut when it has one that passes every check a
    /// recording takes (`others` as in `ShortcutBindings.issue`), and no
    /// shortcut otherwise.
    public mutating func addTranslationLanguage(_ target: TranslationTarget, others: [(shortcut: String, title: String)] = []) {
        guard !translationLanguages.contains(where: { $0.code == target.code }) else { return }
        var shortcut = target.defaultShortcut
        if !shortcut.isEmpty,
           ShortcutBindings(features: self).issue(recording: shortcut, for: .language(target), others: others) != nil {
            shortcut = ""
        }
        translationLanguages.append(TranslationLanguage(code: target.code, shortcut: shortcut))
    }

    /// Moves a language `offset` places in the list (negative = towards the front);
    /// nothing changes when it is not in the list or would leave it.
    public mutating func moveTranslationLanguage(code: String, by offset: Int) {
        guard let index = translationLanguages.firstIndex(where: { $0.code == code }) else { return }
        let destination = index + offset
        guard offset != 0, translationLanguages.indices.contains(destination) else { return }
        translationLanguages.insert(translationLanguages.remove(at: index), at: destination)
    }

    public mutating func removeTranslationLanguage(code: String) {
        translationLanguages.removeAll { $0.code == code }
    }
}

extension HotkeyFormatter.Modifiers {
    /// From the raw value of an event's modifier flags. Control, Option, Command and Shift
    /// count; Caps Lock, Fn and the keypad flag do not.
    public init(eventFlags: UInt) {
        self = []
        if eventFlags & (1 << 17) != 0 { insert(.shift) }
        if eventFlags & (1 << 18) != 0 { insert(.control) }
        if eventFlags & (1 << 19) != 0 { insert(.alt) }
        if eventFlags & (1 << 20) != 0 { insert(.command) }
    }
}

/// Why a recorded combination is not taken as a shortcut.
public enum ShortcutIssue: Sendable, Equatable {
    /// Not a combination the recorder's notation can express.
    case unsupported
    /// No Control, Option or Command: the key would be taken away from typing.
    case needsModifier
    /// Option with a key that types a character on its own (every shortcut but submit).
    case producesCharacter
    /// A key typing needs, given to picking a character out of a word.
    case neededForTyping
    /// A key that moves the caret in a draft.
    case editsDraft
    case duplicate(ShortcutAction)
    /// Held by another hotkey setting of the input method, named by its title.
    case taken(by: String)

    public var message: String {
        switch self {
        case .unsupported: "不支持这个按键组合"
        case .needsModifier: "需要包含 ⌃、⌥ 或 ⌘：单独的按键会影响正常打字"
        case .producesCharacter: "⌥ 加字母、数字或符号会直接打出字符，请再加上 ⌃ 或 ⌘"
        case .editsDraft: "修改草稿时要用这个键移动光标，请换一个组合"
        case .neededForTyping: "打字时要用到这个键，请换一个符号键，或加上 ⌃ 或 ⌘"
        case let .duplicate(action): "与「\(action.title)」的快捷键重复"
        case let .taken(title): "与「\(title)」重复"
        }
    }
}

/// A transient notice of the live translation mode: shown once when the mode changes, and
/// gone after `duration` or at the next key press.
public struct TranslationHint: Sendable, Equatable {
    /// The target's display name; empty when the notice names no language.
    public var targetLabel: String
    public var title: String
    /// One line of keys with nothing typed; empty when there is nothing to explain.
    public var keys: String
    public var duration: Duration
    /// The keys below a draft whose translation is still on its way, and below one whose
    /// translation can be inserted.
    public var draftKeys: String
    public var readyKeys: String

    public init(targetLabel: String, title: String, keys: String, duration: Duration,
                draftKeys: String? = nil, readyKeys: String? = nil) {
        self.targetLabel = targetLabel
        self.title = title
        self.keys = keys
        self.duration = duration
        self.draftKeys = draftKeys ?? keys
        self.readyKeys = readyKeys ?? keys
    }
}

/// What the translation preview panel shows for the field that has the keyboard while no
/// selection preview is open (an open one owns the panel, and the host draws nothing else).
public enum TranslationPreviewContent: Sendable, Equatable {
    /// The live translation of the draft. `footnote` carries the key line of a hint
    /// that came up while a translation was already on screen; empty otherwise.
    case translation(footnote: String)
    /// A transient notice alone: the mode changed and there is no draft to translate.
    case hint(TranslationHint)
    case hidden

    /// `sessionShowsPanel`: this field has a live session whose draft has text
    /// (`LiveTranslationSnapshot.showsPanel`). A hint needs no session: the one shown
    /// when the mode is turned off comes after the session ended.
    /// `canSubmit`: the translation of the draft is ready to be inserted.
    public static func decide(sessionShowsPanel: Bool, hint: TranslationHint?, canSubmit: Bool = false) -> TranslationPreviewContent {
        if sessionShowsPanel { return .translation(footnote: (canSubmit ? hint?.readyKeys : hint?.draftKeys) ?? "") }
        if let hint { return .hint(hint) }
        return .hidden
    }
}

/// What a key press means to RimeLingo's own shortcuts.
public enum ShortcutMatch: Sendable, Equatable {
    case language(TranslationTarget)
    /// A language shortcut held down. It never acts a second time; it is reported so the
    /// host can swallow the repeat where it took the first press.
    case languageRepeat(TranslationTarget)
    case submit
    case quickMenu
    case aiActions
}

/// RimeLingo's own shortcuts in effect, resolved from the features file.
///
/// Actions are resolved in the order submit, the languages as the user listed them, the
/// quick menu, AI actions:
/// - Submit, the quick menu and AI actions cannot be cleared. A stored value that is empty,
///   cannot be parsed or is unsafe counts as the default.
/// - A language with an empty stored value has no shortcut. A value that cannot be parsed
///   or is unsafe counts as the language's default, which is empty for most languages.
/// - No two actions share a shortcut. Of stored duplicates the earlier action keeps the
///   key; the later one goes back to its default, or to nothing when it has no default or
///   an earlier action already holds it. The menu and AI actions come last, so a language
///   keeps the key it had before their defaults moved there, and they have an alternative.
public struct ShortcutBindings: Sendable, Equatable {
    /// The enabled target languages in the user's order.
    public let languages: [TranslationTarget]
    private var values: [ShortcutAction: String] = [:]

    public init(features: RimeLingoFeatures) {
        var seen = Set<String>()
        languages = features.translationLanguages.compactMap { TranslationTarget(code: $0.code) }
            .filter { seen.insert($0.code).inserted }
        var taken: Set<String> = []
        for action in actions {
            let stored = features[shortcut: action]
            var resolved: String
            if stored.isEmpty, action.target != nil {
                resolved = ""
            } else if let parsed = Self.parse(stored), Self.intrinsicIssue(parsed, for: action) == nil {
                resolved = parsed.notation
            } else {
                resolved = action.defaultShortcut
            }
            if !resolved.isEmpty, taken.contains(resolved) {
                resolved = [action.defaultShortcut, action.alternativeShortcut].first { !taken.contains($0) } ?? ""
            }
            values[action] = resolved
            if !resolved.isEmpty { taken.insert(resolved) }
        }
    }

    /// Every action that can hold a shortcut, in the order they are resolved.
    private var actions: [ShortcutAction] { [.submit] + languages.map(ShortcutAction.language) + [.quickMenu, .aiActions] }

    /// The shortcut in effect in normalised notation; empty when the action has none, as
    /// for a language that is not in the list.
    public subscript(action: ShortcutAction) -> String { values[action] ?? "" }

    // MARK: - Matching

    /// `characters` is the event's characters ignoring modifiers and `eventFlags` the raw
    /// value of its modifier flags, as the settings recorder reads them: letters and digits
    /// are compared by character, named keys by key code, and Control, Option, Command and
    /// Shift must be exactly those of the shortcut.
    public func match(keyCode: UInt16, characters: String?, eventFlags: UInt, isRepeat: Bool) -> ShortcutMatch? {
        // The keypad Enter stands for Return.
        guard let pressed = HotkeyFormatter.rimeName(
            keyCode: keyCode == 0x4c ? 0x24 : keyCode, character: characters,
            modifiers: HotkeyFormatter.Modifiers(eventFlags: eventFlags)) else { return nil }
        for action in actions where self[action] == pressed {
            switch action {
            case let .language(target): return isRepeat ? .languageRepeat(target) : .language(target)
            case .submit: return .submit
            case .quickMenu: return .quickMenu
            case .aiActions: return .aiActions
            }
        }
        return nil
    }

    /// The default submit shortcut, for callers that do not pass a configured match.
    static func isDefaultSubmit(keyCode: UInt16, option: Bool, command: Bool, control: Bool, shift: Bool) -> Bool {
        option && !command && !control && !shift && (keyCode == 36 || keyCode == 76)
    }

    // MARK: - Recording

    /// Why `candidate` (recorder notation) cannot become the shortcut of `action`, or nil
    /// when it can. The action may be a language that is not in the list yet. `others` are the input method's other hotkey settings with their titles,
    /// as stored. Conflicts with other applications are not known to the input method.
    public func issue(
        recording candidate: String, for action: ShortcutAction, others: [(shortcut: String, title: String)] = []
    ) -> ShortcutIssue? {
        guard let parsed = Self.parse(candidate) else { return .unsupported }
        if let issue = Self.intrinsicIssue(parsed, for: action) { return issue }
        if Self.movesDraftCaret(parsed) { return .editsDraft }
        for other in actions where other != action && self[other] == parsed.notation {
            return .duplicate(other)
        }
        if let other = others.first(where: { Self.parse($0.shortcut)?.notation == parsed.notation }) {
            return .taken(by: other.title)
        }
        return nil
    }

    /// The action whose shortcut is `hotkey` (any modifier order), for refusing
    /// that hotkey in another setting.
    public func action(holding hotkey: String) -> ShortcutAction? {
        guard let notation = Self.parse(hotkey)?.notation else { return nil }
        return actions.first { self[$0] == notation }
    }

    /// Which of several hotkey changes proposed at once cannot be taken, by setting id, each
    /// with the line saying why. A key is checked as recording it would be, against what the
    /// other settings hold once the accepted changes are made: two settings can swap keys,
    /// and two proposals for one key are both refused. Keys a setting already has stay.
    public func refusals(
        proposing proposed: [String: [String]], settings: [(id: String, title: String, keys: [String])]
    ) -> [String: String] {
        var refused: [String: String] = [:]
        while true {
            var found: [String: String] = [:]
            for setting in settings where refused[setting.id] == nil {
                guard let keys = proposed[setting.id] else { continue }
                let others = settings.filter { $0.id != setting.id }.flatMap { other in
                    let held = refused[other.id] == nil ? proposed[other.id] ?? other.keys : other.keys
                    return held.map { (shortcut: $0, title: other.title) }
                }
                for key in keys where !setting.keys.contains(key) {
                    guard let issue = issue(recordingHotkey: key, setting: setting.id, others: others) else { continue }
                    found[setting.id] = "未采用 \(HotkeyFormatter.display(key))：\(issue.message)"
                    break
                }
            }
            if found.isEmpty { return refused }
            refused.merge(found) { first, _ in first }
        }
    }

    /// Why `candidate` cannot become a hotkey of the setting `id`, one that librime handles, or
    /// nil when it can. `others` are the other hotkey settings with their titles, as stored.
    ///
    /// The two 以词定字 keys act only while there are candidates, so a symbol key alone is fine
    /// for them (`[` and `]` are the defaults). Any other hotkey acts at all times: alone, only a
    /// function key leaves typing intact.
    public func issue(
        recordingHotkey candidate: String, setting id: String, others: [(shortcut: String, title: String)]
    ) -> ShortcutIssue? {
        guard let parsed = Self.parse(candidate) else { return .unsupported }
        if parsed.modifiers.isDisjoint(with: [.control, .command]) {
            if id.hasPrefix("key_binder.select_") {
                let typing: Set<String> = ["space", "Return", "BackSpace", "Delete", "Escape", "Left", "Right", "Up", "Down"]
                if parsed.key.count == 1 || typing.contains(parsed.key) { return .neededForTyping }
            } else if !Self.isFunctionKey(parsed.key) {
                if !parsed.modifiers.contains(.alt) { return .needsModifier }
                if parsed.key.count == 1 || Self.characterKeys.contains(parsed.key) { return .producesCharacter }
            }
        }
        if let action = action(holding: candidate) { return .duplicate(action) }
        if let other = others.first(where: { Self.parse($0.shortcut)?.notation == parsed.notation }) {
            return .taken(by: other.title)
        }
        return nil
    }

    private static func isFunctionKey(_ key: String) -> Bool { key.hasPrefix("F") && Int(key.dropFirst()) != nil }

    /// Whether live translation may stay on with `target`: the language is in the list. It
    /// needs no shortcut: the input menu and the quick menu turn the mode on and off as well.
    public func sustainsLive(_ target: TranslationTarget) -> Bool { languages.contains(target) }

    // MARK: - Menus

    /// One line of the input menu that turns live translation on, off or to another language.
    public struct LiveMenuEntry: Sendable, Equatable {
        public var title: String
        /// The key that does the same, as shown; empty when the language has none.
        public var keys: String
        /// The language it turns translation on with or over to; nil turns it off.
        public var target: TranslationTarget?

        public init(title: String, keys: String, target: TranslationTarget?) {
            self.title = title
            self.keys = keys
            self.target = target
        }
    }

    /// The key of a language as a menu shows it; empty when it has none.
    public func shownKeys(for target: TranslationTarget) -> String {
        let shortcut = self[.language(target)]
        return shortcut.isEmpty ? "" : HotkeyFormatter.display(shortcut)
    }

    /// What the input menu offers for live translation: every language of the user while it
    /// is off; turning it off and then the other languages while it is on. A language needs
    /// no shortcut to be here, which makes the menus the way to it.
    public func liveMenuEntries(active: TranslationTarget?) -> [LiveMenuEntry] {
        guard let active else {
            return languages.map { .init(title: "开启实时翻译：\($0.displayName)", keys: shownKeys(for: $0), target: $0) }
        }
        return [LiveMenuEntry(title: "关闭实时翻译（\(active.displayName)）", keys: shownKeys(for: active), target: nil)]
            + languages.filter { $0 != active }.map {
                .init(title: "改为译成\($0.displayName)", keys: shownKeys(for: $0), target: $0)
            }
    }

    // MARK: - Hints

    private var submitKey: String { HotkeyFormatter.display(self[.submit]) }

    /// Shown once when live translation is turned on. With nothing typed, Return and Esc
    /// belong to the application: the line says the keys are for after typing, and without
    /// a language shortcut it points to the menus instead of Esc.
    public func liveStartedHint(for target: TranslationTarget) -> TranslationHint {
        let toggle = self[.language(target)]
        let off = toggle.isEmpty ? nil : "\(HotkeyFormatter.display(toggle)) 关闭"
        func line(_ keys: [String]) -> String { keys.joined(separator: Self.hintSeparator) }
        let source = "↩ 上屏原文", translation = "\(submitKey) 上屏译文"
        let offOverDraft = off ?? "esc 上屏原文并关闭"
        return TranslationHint(
            targetLabel: target.displayName, title: "实时翻译已开启",
            keys: line(["打字后 \(source)", translation, off ?? "菜单栏里可关闭"]),
            duration: .seconds(3),
            draftKeys: line([source, offOverDraft]), readyKeys: line([source, translation, offOverDraft]))
    }

    /// Shown instead of the started hint when it is known that nothing can be translated:
    /// why, and what to do. The mode is on all the same, so the keys that end it are named.
    public func liveUnavailableHint(for target: TranslationTarget, failure: TranslationFailure) -> TranslationHint {
        let toggle = self[.language(target)]
        let off = toggle.isEmpty ? "菜单栏里可关闭" : "\(HotkeyFormatter.display(toggle)) 关闭"
        let overDraft = ["↩ 上屏原文", toggle.isEmpty ? "esc 上屏原文并关闭" : off].joined(separator: Self.hintSeparator)
        return TranslationHint(
            targetLabel: target.displayName, title: failure.message, keys: off, duration: .seconds(6),
            draftKeys: overDraft, readyKeys: overDraft)
    }

    /// Shown once when live translation is turned off. `committedSource`: a draft was
    /// pending and its source text went into the app.
    public static func liveStoppedHint(committedSource: Bool) -> TranslationHint {
        TranslationHint(
            targetLabel: "", title: committedSource ? "翻译已关闭，原文已上屏" : "翻译已关闭", keys: "",
            duration: .milliseconds(1500))
    }

    /// Shown when the target changes while the draft is empty. With a draft the preview
    /// shows the new target itself.
    public static func liveSwitchedHint(to target: TranslationTarget) -> TranslationHint {
        TranslationHint(targetLabel: target.displayName, title: "已切换翻译语言", keys: "", duration: .milliseconds(1500))
    }

    /// The status line of the live preview: the snapshot's message, with the key that
    /// acts on a failure or on a draft above the automatic limit. While candidates are open
    /// (`composing`) that key only asks to finish choosing, so no key is named.
    public func liveMessage(_ snapshot: LiveTranslationSnapshot, composing: Bool = false) -> String {
        if composing { return snapshot.message }
        return switch snapshot.status {
        case .failed: snapshot.canRetry ? "\(snapshot.message) · \(submitKey) 重试" : snapshot.message
        case .overLimit: "\(snapshot.message) · \(submitKey) 翻译"
        case .waiting, .updating, .ready: snapshot.message
        }
    }

    /// The key hint at the right end of the live preview's header: how to insert the
    /// translation, once there is one to insert. Empty where the status line already names
    /// the key, and while candidates are open.
    public func liveTrailingHint(_ snapshot: LiveTranslationSnapshot, composing: Bool = false) -> String {
        if composing { return "" }
        return switch snapshot.status {
        case .failed, .overLimit, .waiting, .updating: ""
        case .ready: snapshot.canSubmit && !self[.submit].isEmpty ? "\(submitKey) 上屏译文" : ""
        }
    }

    /// The line of keys under a selection preview. A language without a shortcut cannot be
    /// asked for by key: the line then names the way to the list of all of them, 「AI 处理」.
    /// `target`: the language the preview shows. `hasPendingInput`: pinyin or a draft is
    /// unfinished in the field, so Esc and the submit shortcut belong to that.
    public func selectionFootnote(
        canReplace: Bool, canRetry: Bool, target: TranslationTarget? = nil, hasPendingInput: Bool = false
    ) -> String {
        if hasPendingInput { return SelectionPreviewKey.pendingInputMessage }
        var keys: [String] = []
        if canReplace {
            keys.append("\(submitKey) 替换选区")
        } else if canRetry {
            keys.append("\(submitKey) 重试")
        }
        if let target, languages.contains(where: { $0 != target && shownKeys(for: $0).isEmpty }) {
            keys.append("\(HotkeyFormatter.display(self[.aiActions])) 换其他语言")
        }
        keys.append("esc 关闭")
        return keys.joined(separator: Self.hintSeparator)
    }

    private static let hintSeparator = "   "

    // MARK: - Notation

    struct Parsed: Equatable {
        var modifiers: HotkeyFormatter.Modifiers
        var key: String

        /// Modifiers in the order the recorder writes them.
        var notation: String {
            var parts: [String] = []
            if modifiers.contains(.control) { parts.append("Control") }
            if modifiers.contains(.alt) { parts.append("Alt") }
            if modifiers.contains(.shift) { parts.append("Shift") }
            if modifiers.contains(.command) { parts.append("Super") }
            parts.append(key)
            return parts.joined(separator: "+")
        }
    }

    private static let namedKeys = Set(HotkeyFormatter.namedKeys.values)
    /// Named keys that type a character, like letters and digits do.
    private static let characterKeys: Set<String> = [
        "grave", "minus", "equal", "bracketleft", "bracketright", "backslash", "semicolon", "apostrophe",
        "comma", "period", "slash", "space"
    ]

    static func parse(_ stored: String) -> Parsed? {
        var parts = stored.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard let rawKey = parts.popLast() else { return nil }
        var modifiers: HotkeyFormatter.Modifiers = []
        for part in parts {
            let modifier: HotkeyFormatter.Modifiers
            switch part {
            case "Control": modifier = .control
            case "Alt": modifier = .alt
            case "Shift": modifier = .shift
            case "Super", "Command": modifier = .command
            default: return nil
            }
            guard !modifiers.contains(modifier) else { return nil }
            modifiers.insert(modifier)
        }
        if namedKeys.contains(rawKey) { return Parsed(modifiers: modifiers, key: rawKey) }
        let scalars = Array(rawKey.lowercased().unicodeScalars)
        guard scalars.count == 1, (0x61...0x7a).contains(scalars[0].value) || (0x30...0x39).contains(scalars[0].value) else {
            return nil
        }
        return Parsed(modifiers: modifiers, key: String(Character(scalars[0])))
    }

    /// The combinations `LiveDraftKey` takes: ⌃A, ⌃E, ⌘← and ⌘→. A shortcut is looked at
    /// first, so one of these would take the key away from the draft. Only new recordings
    /// are refused; a stored shortcut stays as it is.
    private static func movesDraftCaret(_ parsed: Parsed) -> Bool {
        (parsed.modifiers == [.control] && ["a", "e"].contains(parsed.key.lowercased()))
            || (parsed.modifiers == [.command] && ["Left", "Right"].contains(parsed.key))
    }

    /// Problems of a combination on its own, whatever the other shortcuts are.
    private static func intrinsicIssue(_ parsed: Parsed, for action: ShortcutAction) -> ShortcutIssue? {
        if parsed.modifiers.isDisjoint(with: [.control, .alt, .command]) { return .needsModifier }
        if action != .submit, parsed.modifiers.isDisjoint(with: [.control, .command]),
           parsed.key.count == 1 || characterKeys.contains(parsed.key) {
            return .producesCharacter
        }
        return nil
    }
}
