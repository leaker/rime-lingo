public import Foundation

/// Opt-in features shared between the settings app and the input method
/// (`rimelingo/features.json`). Read on launch and whenever `changedNotification` arrives.
public struct RimeLingoFeatures: Sendable, Codable, Equatable {
    /// Count committed words locally for the 高频词 dashboard. Off by default.
    public var usageStats = false
    /// AI actions rewrite the selected or just typed text on request. Off by default.
    public var aiPolish = false
    /// "apple" (on-device) or "openai" (OpenAI-compatible endpoint, user key).
    public var aiProvider = "apple"
    public var aiBaseURL = "https://api.openai.com/v1"
    public var aiModel = "gpt-5-mini"
    /// Extra JSON object merged into every request body (`model`, `messages`
    /// and `stream` stay under program control). Empty means no extra fields.
    public var aiExtraJSON = ""
    /// Explicit consent to send the selected text to `aiBaseURL` when polishing.
    public var aiRemoteAllowed = false
    /// Small RimeLingo button at the end of the candidate window (opens the quick menu).
    public var panelMenuButton = true
    /// Holding this modifier on its own opens the quick menu from the keyboard.
    public var menuHoldKey = ModifierHold.Key.option
    /// The combinations that open the quick menu and its AI page, in the key recorder's
    /// notation. Always in effect, like `submitTranslationShortcut`.
    public var quickMenuShortcut = ShortcutAction.quickMenu.defaultShortcut
    public var aiActionsShortcut = ShortcutAction.aiActions.defaultShortcut
    /// The user's own AI actions (name + prompt), listed in the quick menu after
    /// 润色 and 翻译.
    public var aiActions: [AIAction] = []
    /// 输入图层: committed text waits at the cursor (underlined) until Return, the
    /// auto-commit delay, or an action. Off by default.
    public var draftLayer = false
    /// Seconds of inactivity before a draft is committed automatically (0 = never).
    public var draftAutoCommit = 0
    /// The delays Settings offers, plus the saved one when it is another number of seconds,
    /// so the picker always shows what is in effect.
    public var draftAutoCommitChoices: [Int] {
        Set([2, 3, 5, 10] + (draftAutoCommit > 0 ? [draftAutoCommit] : [])).sorted()
    }
    /// Output Traditional Chinese by default (librime's `traditionalization` switch,
    /// applied to every new session; ⌃⇧4 still toggles it for the moment).
    public var traditional = false
    /// English punctuation by default (librime's `ascii_punct` switch). The state is
    /// shared by all apps: ⌃⇧3 in one app switches the others too (#10).
    public var asciiPunct = false
    /// Live translation shortcuts; on by default in this build.
    public var liveTranslation = true
    /// Live and selected-text translation ask for a polished, natural translation in the
    /// same request (one call, no second pass). Off gives a plain, faithful translation.
    /// On by default, also for files written before the setting existed.
    public var polishTranslation = true
    /// What translates: a downloaded model (`LocalTranslationModel.id`), `builtInTranslation` or
    /// `endpointTranslation`. Empty until the user chose: the model of the AI assistant
    /// (`aiProvider`) translates as well then. Read through `translationSource`.
    public var translationModel = ""
    /// Keep a local translation model in memory only while translation is used, so that whoever
    /// does not translate has a Chinese input method and nothing else there. Off: it is loaded
    /// when the input method starts, and stays. Applied by `TranslationModelUpkeep`.
    public var startsTranslationModelOnDemand = true
    /// The debug log of the input method (`DebugLogFiles`): kinds of events, never characters.
    public var debugLog = true
    public static let builtInTranslation = "apple"
    public static let endpointTranslation = "openai"
    /// The target languages the user enabled, in the user's order. Being in the list is
    /// being enabled; the list may be empty. Each language has its own optional shortcut in
    /// the key recorder's notation (empty = none). Read through `ShortcutBindings`,
    /// which replaces unusable values and settles duplicates.
    public var translationLanguages = TranslationLanguage.defaults
    /// The shortcut that inserts the translation, in the key recorder's notation. It is
    /// always in effect: `ShortcutBindings` reads an empty or unusable value as
    /// the default.
    public var submitTranslationShortcut = ShortcutAction.submit.defaultShortcut

    public enum TranslationSource: Sendable, Equatable {
        /// Apple's on-device model.
        case builtIn
        /// The user's own OpenAI-compatible endpoint.
        case endpoint
        /// A downloaded model, by its identifier.
        case model(String)
    }

    public var translationSource: TranslationSource {
        switch translationModel.isEmpty ? aiProvider : translationModel {
        case Self.endpointTranslation: .endpoint
        case Self.builtInTranslation: .builtIn
        case let id: translationModel.isEmpty ? .builtIn : .model(id)
        }
    }

    /// Whether translations are edited as well. Hy-MT3 takes no instructions about style,
    /// so with it the switch does nothing.
    public var polishesTranslation: Bool {
        if case .model = translationSource { return false }
        return polishTranslation
    }

    /// Chooses the model of the AI assistant. Translation that had no choice of its own yet
    /// keeps what it was using: changing one must not change the other unnoticed.
    public mutating func chooseAIProvider(_ provider: String) {
        guard provider != aiProvider else { return }
        if translationModel.isEmpty {
            translationModel = translationSource == .endpoint ? Self.endpointTranslation : Self.builtInTranslation
        }
        aiProvider = provider
    }

    /// One enabled target language and its shortcut.
    public struct TranslationLanguage: Sendable, Codable, Equatable, Identifiable {
        /// A code of the `TranslationTarget` catalog.
        public var code: String
        /// In the key recorder's notation; empty when the language has no shortcut.
        public var shortcut: String
        public var id: String { code }

        public init(code: String, shortcut: String) {
            self.code = code
            self.shortcut = shortcut
        }

        /// English and Japanese with their original shortcuts: a fresh install, and a
        /// features file written before the list existed.
        static let defaults = [TranslationTarget.english, .japanese].map {
            TranslationLanguage(code: $0.code, shortcut: $0.defaultShortcut)
        }
    }

    public struct AIAction: Sendable, Codable, Equatable, Identifiable {
        public var id: UUID
        public var name: String
        public var prompt: String

        public init(id: UUID = UUID(), name: String, prompt: String) {
            self.id = id
            self.name = name
            self.prompt = prompt
        }

        /// It has a name to be listed under and a prompt to send.
        public var isComplete: Bool {
            [name, prompt].allSatisfy { !$0.allSatisfy(\.isWhitespace) }
        }
    }

    /// The actions the quick menu lists and the input method runs. The menu names one by its
    /// position here, so both sides read this list.
    public var runnableAIActions: [AIAction] { aiActions.filter(\.isComplete) }

    /// What Settings says under an action that needs attention; nil when nothing is wrong.
    public func note(for action: AIAction) -> String? {
        guard action.isComplete else { return "还没写完：名称和提示词都填好后，才会出现在快捷菜单里。" }
        let sameName = runnableAIActions.contains { $0.id != action.id && $0.name == action.name }
        return sameName ? "有另一个动作也叫这个名字，在快捷菜单里分不清，建议改名。" : nil
    }

    public init(usageStats: Bool = false) { self.usageStats = usageStats }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RimeLingoFeatures()
        usageStats = try container.decodeIfPresent(Bool.self, forKey: .usageStats) ?? defaults.usageStats
        aiPolish = try container.decodeIfPresent(Bool.self, forKey: .aiPolish) ?? defaults.aiPolish
        aiProvider = try container.decodeIfPresent(String.self, forKey: .aiProvider) ?? defaults.aiProvider
        aiBaseURL = try container.decodeIfPresent(String.self, forKey: .aiBaseURL) ?? defaults.aiBaseURL
        aiModel = try container.decodeIfPresent(String.self, forKey: .aiModel) ?? defaults.aiModel
        aiExtraJSON = try container.decodeIfPresent(String.self, forKey: .aiExtraJSON) ?? defaults.aiExtraJSON
        aiRemoteAllowed = try container.decodeIfPresent(Bool.self, forKey: .aiRemoteAllowed) ?? defaults.aiRemoteAllowed
        panelMenuButton = try container.decodeIfPresent(Bool.self, forKey: .panelMenuButton) ?? defaults.panelMenuButton
        menuHoldKey = try container.decodeIfPresent(ModifierHold.Key.self, forKey: .menuHoldKey) ?? defaults.menuHoldKey
        aiActions = try container.decodeIfPresent([AIAction].self, forKey: .aiActions) ?? defaults.aiActions
        draftLayer = try container.decodeIfPresent(Bool.self, forKey: .draftLayer) ?? defaults.draftLayer
        draftAutoCommit = try container.decodeIfPresent(Int.self, forKey: .draftAutoCommit) ?? defaults.draftAutoCommit
        traditional = try container.decodeIfPresent(Bool.self, forKey: .traditional) ?? defaults.traditional
        asciiPunct = try container.decodeIfPresent(Bool.self, forKey: .asciiPunct) ?? defaults.asciiPunct
        liveTranslation = try container.decodeIfPresent(Bool.self, forKey: .liveTranslation) ?? defaults.liveTranslation
        startsTranslationModelOnDemand = (try? container.decodeIfPresent(Bool.self, forKey: .startsTranslationModelOnDemand))
            ?? defaults.startsTranslationModelOnDemand
        polishTranslation = (try? container.decodeIfPresent(Bool.self, forKey: .polishTranslation)) ?? defaults.polishTranslation
        translationModel = (try? container.decodeIfPresent(String.self, forKey: .translationModel)) ?? defaults.translationModel
        debugLog = (try? container.decodeIfPresent(Bool.self, forKey: .debugLog)) ?? defaults.debugLog
        // A value of the wrong type costs that shortcut only, not the whole file.
        submitTranslationShortcut = (try? container.decodeIfPresent(String.self, forKey: .submitTranslationShortcut)) ?? defaults.submitTranslationShortcut
        quickMenuShortcut = (try? container.decodeIfPresent(String.self, forKey: .quickMenuShortcut)) ?? defaults.quickMenuShortcut
        aiActionsShortcut = (try? container.decodeIfPresent(String.self, forKey: .aiActionsShortcut)) ?? defaults.aiActionsShortcut
        let stored = (try? container.decodeIfPresent([Lossy<TranslationLanguage>].self, forKey: .translationLanguages)) ?? nil
        translationLanguages = stored.flatMap(Self.usableLanguages) ?? Self.legacyLanguages(decoder)
    }

    /// An array element that failed to decode becomes nil instead of failing the array.
    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: any Decoder) { value = try? Value(from: decoder) }
    }

    /// The stored list with catalog spelling, without unknown codes and repeated languages.
    /// An empty array stays empty: the user removed every language. Nil when it holds
    /// elements none of which is usable (a damaged list is not taken for an emptied one).
    private static func usableLanguages(_ stored: [Lossy<TranslationLanguage>]) -> [TranslationLanguage]? {
        var seen = Set<String>()
        let languages = stored.compactMap { element -> TranslationLanguage? in
            guard let language = element.value, let target = TranslationTarget(code: language.code),
                  seen.insert(target.code).inserted else { return nil }
            return TranslationLanguage(code: target.code, shortcut: language.shortcut)
        }
        return languages.isEmpty && !stored.isEmpty ? nil : languages
    }

    /// Keys of files written before `translationLanguages` existed.
    private enum LegacyKeys: String, CodingKey {
        case translateEnglishShortcut, translateJapaneseShortcut
    }

    /// English and Japanese with the shortcuts of the old per-language keys. A string is
    /// kept as it is, the empty one included (the user had cleared that shortcut); a missing
    /// value or one of the wrong type is the language's default.
    private static func legacyLanguages(_ decoder: any Decoder) -> [TranslationLanguage] {
        let legacy = try? decoder.container(keyedBy: LegacyKeys.self)
        func language(_ target: TranslationTarget, _ key: LegacyKeys) -> TranslationLanguage {
            let stored: String? = legacy.flatMap { try? $0.decodeIfPresent(String.self, forKey: key) } ?? nil
            return TranslationLanguage(code: target.code, shortcut: stored ?? target.defaultShortcut)
        }
        return [language(.english, .translateEnglishShortcut), language(.japanese, .translateJapaneseShortcut)]
    }

    public static let changedNotification = Notification.Name("com.leelib.rimelingo.features")

    static func url(_ paths: RimeLingoPaths) -> URL { paths.rimelingoDir.appendingPathComponent("features.json") }

    public static func load(_ paths: RimeLingoPaths) -> RimeLingoFeatures {
        guard let data = try? Data(contentsOf: url(paths)) else { return RimeLingoFeatures() }
        return (try? JSONDecoder().decode(RimeLingoFeatures.self, from: data)) ?? RimeLingoFeatures()
    }

    public func save(_ paths: RimeLingoPaths) throws {
        try FileManager.default.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url(paths), options: .atomic)
    }
}

/// Local word-frequency statistics. One small JSON file per day under
/// `~/Library/Application Support/RimeLingo/Stats` (0700 directory, 0600 files, excluded
/// from backups), kept for `retentionDays`. Nothing here ever leaves the Mac.
public struct UsageStatsStore: Sendable {
    public static let retentionDays = 92
    /// Words that are never counted (password managers commit through other paths,
    /// but their windows are skipped anyway).
    public static let excludedApps: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords", "org.keepassxc.keepassxc"
    ]
    public static let clearedNotification = Notification.Name("com.leelib.rimelingo.stats.cleared")

    public let directory: URL

    public init(directory: URL = Self.defaultDirectory) { self.directory = directory }

    public static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["RIMELINGO_STATS_DIR"] { return URL(fileURLWithPath: override) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RimeLingo/Stats", isDirectory: true)
    }

    /// Only short Chinese words are worth counting: 2–8 Han characters, nothing else.
    public static func isCountable(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard (2...8).contains(scalars.count) else { return false }
        return scalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }

    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func fileURL(_ day: String) -> URL { directory.appendingPathComponent("\(day).json") }
    var blockedURL: URL { directory.appendingPathComponent("blocked.json") }

    public func counts(day: String) -> [String: Int] {
        guard let data = try? Data(contentsOf: fileURL(day)) else { return [:] }
        return (try? JSONDecoder().decode([String: Int].self, from: data)) ?? [:]
    }

    /// Adds `delta` to the day's file. Called off the main thread by the recorder.
    public func merge(_ delta: [String: Int], into day: String) throws {
        guard !delta.isEmpty else { return }
        try prepareDirectory()
        let blocked = blockedWords()
        var counts = counts(day: day)
        for (word, count) in delta where !blocked.contains(word) { counts[word, default: 0] += count }
        try write(counts, to: fileURL(day))
    }

    public func days() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".json") && $0 != "blocked.json" }.map { String($0.dropLast(5)) }.sorted()
    }

    /// Word totals and per-day totals for the last `days` days ending `now`.
    public func summary(days count: Int, now: Date = Date(), calendar: Calendar = .current) -> UsageSummary {
        var words: [String: Int] = [:]
        var daily: [UsageSummary.Day] = []
        let today = calendar.startOfDay(for: now)
        for offset in stride(from: count - 1, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let dayCounts = counts(day: Self.dayKey(date, calendar: calendar))
            for (word, value) in dayCounts { words[word, default: 0] += value }
            daily.append(.init(date: date, total: dayCounts.values.reduce(0, +)))
        }
        let blocked = blockedWords()
        let top = words.filter { !blocked.contains($0.key) }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { UsageSummary.Word(text: $0.key, count: $0.value) }
        return UsageSummary(words: top, daily: daily)
    }

    public func blockedWords() -> Set<String> {
        guard let data = try? Data(contentsOf: blockedURL) else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    }

    /// Hides a word from the dashboard and removes its existing counts, which are returned
    /// by day so that hiding can be undone.
    @discardableResult
    public func block(_ word: String) throws -> [String: Int] {
        try prepareDirectory()
        var blocked = blockedWords()
        blocked.insert(word)
        try write(blocked.sorted(), to: blockedURL)
        var removed: [String: Int] = [:]
        for day in days() {
            var counts = counts(day: day)
            if let count = counts.removeValue(forKey: word) {
                removed[day] = count
                try write(counts, to: fileURL(day))
            }
        }
        return removed
    }

    /// Counts the word again, adding back what `block` removed.
    public func unblock(_ word: String, restoring removed: [String: Int] = [:]) throws {
        var blocked = blockedWords()
        guard blocked.remove(word) != nil else { return }
        // The counts first: while the word is still hidden, a failure can be tried again. What
        // `block` removed is all there was of it, so it is set, not added a second time.
        for (day, count) in removed {
            var counts = counts(day: day)
            counts[word] = max(count, counts[word] ?? 0)
            try write(counts, to: fileURL(day))
        }
        try write(blocked.sorted(), to: blockedURL)
    }

    /// Deletes files older than the retention window.
    public func prune(now: Date = Date(), calendar: Calendar = .current) {
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.retentionDays, to: calendar.startOfDay(for: now)) else { return }
        let oldest = Self.dayKey(cutoff, calendar: calendar)
        for day in days() where day < oldest { try? FileManager.default.removeItem(at: fileURL(day)) }
    }

    /// Removes every count, word and activity alike (the block list is kept).
    public func clear() {
        for day in days() { try? FileManager.default.removeItem(at: fileURL(day)) }
        try? FileManager.default.removeItem(at: activityDirectory)
    }

    func prepareDirectory() throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: directory.path) else { return }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    func write(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public struct UsageSummary: Sendable, Equatable {
    public struct Word: Sendable, Equatable, Identifiable {
        public var text: String
        public var count: Int
        public var id: String { text }
    }

    public struct Day: Sendable, Equatable, Identifiable {
        public var date: Date
        public var total: Int
        public var id: Date { date }
    }

    public var words: [Word]
    public var daily: [Day]
    public var total: Int { daily.reduce(0) { $0 + $1.total } }
}

/// Main-thread side of the statistics: O(1) per commit into a bounded in-memory
/// buffer; `flush` hands the buffer to a background task that merges it into the
/// day's file.
@MainActor
public final class UsageRecorder {
    public static let maxPendingWords = 4096

    public var isEnabled = false {
        didSet { if !isEnabled { pending.removeAll(); pendingActivity = DayActivity(); generation += 1 } }
    }
    public private(set) var pending: [String: Int] = [:]
    /// Characters, commits, hours and apps since the last flush.
    public private(set) var pendingActivity = DayActivity()
    private var pendingDay: String?
    /// Bumped by `discard()`; queued flushes from an older generation are dropped.
    private var generation = 0
    private let store: UsageStatsStore
    private var writeChain: Task<Void, Never>?
    private var prunedDay: String?

    public init(store: UsageStatsStore = UsageStatsStore()) { self.store = store }

    /// Records one committed text. Cheap enough to call on every commit.
    public func record(_ text: String, app: String?, now: Date = Date()) {
        guard isEnabled else { return }
        if let app, UsageStatsStore.excludedApps.contains(app) { return }
        let counted = DayActivity.count(text)
        let countable = UsageStatsStore.isCountable(text)
        guard counted.han + counted.words > 0 || countable else { return }
        let day = UsageStatsStore.dayKey(now)
        if let pendingDay, pendingDay != day { flush() }
        pendingDay = day
        pendingActivity.add(han: counted.han, words: counted.words, hour: Calendar.current.component(.hour, from: now), app: app)
        guard countable else { return }
        if pending[text] == nil, pending.count >= Self.maxPendingWords { return }
        pending[text, default: 0] += 1
    }

    /// Removes what has outlived its retention, once per local day. The process runs for
    /// weeks, so this is asked again from the periodic flush, not only at launch. `also`
    /// runs with it, off the main thread, for other files that age the same way.
    @discardableResult
    public func pruneIfNewDay(now: Date = Date(), calendar: Calendar = .current,
                              also: @escaping @Sendable () -> Void = {}) -> Task<Void, Never>? {
        let day = UsageStatsStore.dayKey(now, calendar: calendar)
        guard day != prunedDay else { return nil }
        prunedDay = day
        let store = store
        return enqueueWrite {
            store.prune(now: now, calendar: calendar)
            also()
        }
    }

    /// Drops everything not yet written (after the user clears statistics).
    public func discard() {
        pending.removeAll()
        pendingActivity = DayActivity()
        generation += 1
    }

    /// Clears after any in-flight write and before any subsequent flush. No disk
    /// work runs on the caller, and old queued deltas cannot restore cleared data.
    @discardableResult
    public func clear() -> Task<Void, Never> {
        discard()
        let store = store
        return enqueueWrite { store.clear() }
    }

    /// All recorder disk mutations share this sequence, including both counters
    /// and clear. The generation check belongs after the predecessor completes.
    @discardableResult
    func enqueueWrite(generation expected: Int? = nil, _ write: @escaping @Sendable () -> Void) -> Task<Void, Never> {
        let previous = writeChain
        let task = Task.detached(priority: .utility) { [weak self] in
            await previous?.value
            if let expected {
                let current = await MainActor.run { self?.generation }
                guard current == expected else { return }
            }
            write()
        }
        writeChain = task
        return task
    }

    /// Writes the buffer in the background. Returns the task for tests.
    @discardableResult
    public func flush() -> Task<Void, Never>? {
        guard !pending.isEmpty || !pendingActivity.isEmpty, let day = pendingDay else { return nil }
        let delta = pending
        let activity = pendingActivity
        let started = generation
        pending.removeAll(keepingCapacity: true)
        pendingActivity = DayActivity()
        let store = store
        return enqueueWrite(generation: started) {
            try? store.merge(delta, into: day)
            try? store.mergeActivity(activity, into: day)
        }
    }
}
