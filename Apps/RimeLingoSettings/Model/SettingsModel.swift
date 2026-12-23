import AppKit
import Carbon
import Observation
import RimeLingoAI
import RimeLingoCore
import RimeLingoPanel

/// Single source of state for the settings window. Reads deployed values through
/// `SettingsStore`, writes into the generated layer, and asks the input method (or the
/// bundled CLI) to deploy.
@MainActor
@Observable
final class SettingsModel {
    enum DeployState: Equatable {
        case idle
        case deploying
        case succeeded
        case failed(String)
    }

    let paths: RimeLingoPaths
    let store: SettingsStore
    let catalog: SettingCatalog
    let registry = DictionaryRegistry.bundled
    let deployer: DeployService

    /// Bumped after every write so views re-read values.
    private(set) var revision = 0
    /// Bumped when the app becomes active again, for lists read from folders the user
    /// may have changed in Finder meanwhile.
    private(set) var activationRevision = 0
    /// Any write marks changes pending; they are applied automatically shortly after.
    private(set) var hasPendingChanges = false {
        didSet { if hasPendingChanges { changeCount += 1; scheduleAutoDeploy() } }
    }
    /// Applying, importing and syncing, each with its own result.
    private(set) var actions = ActionStatus()
    /// Where applying the settings stands.
    var deployState: DeployState {
        if actions.isRunning(.apply) { return .deploying }
        if let message = actions.failure(.apply) { return .failed(message) }
        return actions.hasSucceeded(.apply) ? .succeeded : .idle
    }
    /// The folder of the last import, for trying it again.
    @ObservationIgnored private var importSource = RimeLingoPaths.squirrelUserDir
    /// 0…1 while a deploy runs (estimated from the previous duration), nil otherwise.
    private(set) var deployProgress: Double?
    /// What the input method is doing right now, e.g. "正在编译 2 个方案…".
    private(set) var deployStage = ""
    private var changeCount = 0
    private var autoDeployTask: Task<Void, Never>?
    private(set) var lastError: String?
    /// The problem described in 发送诊断信息, kept until it is sent.
    var diagnosticsNote = ""
    let drafts = PageDrafts()

    private(set) var phrases = CustomPhrases()
    /// False while the table's file cannot be read: nothing is written over it then.
    private(set) var phrasesReadable = true
    /// The phrases deleted last, until the next edit.
    private(set) var deletedPhrases: [CustomPhrases.Removed]?
    /// The phrases copied from other tables or imported last, until the next edit.
    private(set) var addedPhrases: [CustomPhrases.Phrase]?
    /// Which phrase table the phrases page edits (全拼 custom_phrase / 双拼 custom_phrase_double…).
    private(set) var phraseTable = PhraseTable(name: "custom_phrase", schemas: [])
    private(set) var phraseNotice: PhraseNotice?

    struct PhraseNotice: Equatable {
        var text: String
        var isWarning = false
    }

    /// Package id → in-flight status text.
    private(set) var packageActivity: [String: String] = [:]
    /// Package id → what its last install needs to say, e.g. that the tested version was
    /// installed because GitHub could not be asked for the newest one.
    private(set) var packageNotices: [String: String] = [:]
    /// Package id → its newest upstream version (`PackageUpstream`), asked for when the library
    /// is shown; a package GitHub could not tell about is missing.
    private(set) var latestPackages: [String: DictionaryPackage] = [:]
    private var latestCheckedAt: Date?
    /// Progress text while a vocabulary subscription is being fetched.
    private(set) var subscriptionActivity: String?
    private(set) var subscriptionNotice: String?

    init() {
        var paths = RimeLingoPaths.standard
        paths.sharedDataDir = Locations.sharedSupport
        self.paths = paths
        self.store = SettingsStore(paths: paths)
        self.catalog = store.catalog
        self.deployer = DeployService(paths: paths)
        // Open the phrase table the enabled schemas actually use (双拼 uses custom_phrase_double).
        followPrimaryScheme()
        loadPhrases()
        hasPendingChanges = !ConfigLayers(paths: paths).dirtyTargets().isEmpty
        // Changes left from a previous session are applied right away.
        if hasPendingChanges { scheduleAutoDeploy() }
        // From the start, whichever pane is shown: an update installed by the input method
        // must not leave this app running old code unnoticed.
        observeUpdates()
        observeApplying()
        compareWithInstalledVersion()
        // The guide was left before its end last time.
        removeSamplePhrases()
    }

    // MARK: - Practice phrases of the first-run guide

    private static let practiceKey = "onboarding.practiceCodes"
    private static let practiceTableKey = "onboarding.practiceTable"

    /// Adds the phrases the guide practises with, and remembers which ones it added: a code
    /// the user has already keeps the user's phrase.
    func addSamplePhrases(_ samples: [(code: String, text: String, title: String)]) {
        // Coming back to choose another scheme: the ones in the table before it go first.
        removeSamplePhrases()
        let existing = Set(phrases.phrases.map(\.code))
        let missing = samples.filter { !existing.contains($0.code) }
        guard !missing.isEmpty,
              updatePhrases({ phrases in for sample in missing { _ = phrases.add(.init(text: sample.text, code: sample.code)) } })
        else { return }
        UserDefaults.standard.set(missing.map { [$0.code, $0.text] }, forKey: Self.practiceKey)
        UserDefaults.standard.set(phraseTable.name, forKey: Self.practiceTableKey)
    }

    /// Their short codes are also the initials of everyday words, which they would go on
    /// outranking. One the user has changed meanwhile stays.
    func removeSamplePhrases() {
        guard let added = UserDefaults.standard.array(forKey: Self.practiceKey) as? [[String]] else { return }
        // Another scheme may have been chosen since, with a table of its own.
        let current = phraseTable
        if let name = UserDefaults.standard.string(forKey: Self.practiceTableKey), name != current.name,
           let table = store.phraseTables().first(where: { $0.name == name }) { selectPhraseTable(table) }
        let removed = updatePhrases { phrases in
            for sample in added where sample.count == 2 { _ = phrases.remove(text: sample[1], code: sample[0]) }
        }
        if phraseTable.name != current.name { selectPhraseTable(current) }
        guard removed else { return }
        UserDefaults.standard.removeObject(forKey: Self.practiceKey)
        UserDefaults.standard.removeObject(forKey: Self.practiceTableKey)
    }

    /// The settings the guide writes, as they are now.
    func guideUndo() -> GuideUndo {
        func customized(_ id: String) -> ConfigValue? {
            guard let setting = setting(id), isCustomized(setting) else { return nil }
            return value(setting)
        }
        let features = features
        var pageSize: Int?, layout: String?
        if case let .int(size)? = customized("menu.page_size") { pageSize = size }
        if case let .string(name)? = customized("appearance.candidate_list_layout") { layout = name }
        return GuideUndo(schemas: enabledSchemas, pageSize: pageSize, layout: layout,
                         traditional: features.traditional, aiActions: features.aiPolish, stats: features.usageStats)
    }

    func undoGuide(_ undo: GuideUndo) {
        if enabledSchemas != undo.schemas { setEnabledSchemas(undo.schemas) }
        func putBack(_ id: String, _ before: ConfigValue?) {
            guard let setting = setting(id) else { return }
            if let before {
                if value(setting) != before { set(before, for: setting) }
            } else if isCustomized(setting) {
                reset(setting)
            }
        }
        putBack("menu.page_size", undo.pageSize.map { .int($0) })
        putBack("appearance.candidate_list_layout", undo.layout.map { .string($0) })
        updateFeatures {
            $0.traditional = undo.traditional
            $0.aiPolish = undo.aiActions
            $0.usageStats = undo.stats
        }
        for bundleID in undo.addedApps { removeAppOption(bundleID) }
    }

    // MARK: - Status

    var isInstalled: Bool { Locations.inputMethodApp != nil }

    enum InputSourceState {
        /// Not known to Text Input Sources at all.
        case missing
        /// Registered but not added in System Settings › Keyboard › Input Sources.
        case notAdded
        /// The mode reports enabled but its input method is not: right after a first install
        /// (or a move between /Library and ~/Library) macOS lists and selects RimeLingo only after
        /// the user logs out and back in (#8).
        case needsRelogin
        case ready
    }

    var inputSourceState: InputSourceState {
        _ = revision
        func enabled(_ id: String) -> Bool? {
            let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
            guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
                  let source = list.first else { return nil }
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled) else { return false }
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
        }
        guard let mode = enabled("com.leelib.inputmethod.rimelingo.hans") else { return .missing }
        guard mode else { return .notAdded }
        return enabled("com.leelib.inputmethod.rimelingo") == false ? .needsRelogin : .ready
    }

    static let inputSourceChanged = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)

    /// Whether RimeLingo is the input method in use.
    static var isTypingWithRimeLingo: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
        return (Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String).hasPrefix("com.leelib.inputmethod.rimelingo")
    }

    /// Whether RimeLingo can be switched to right now.
    var isInputSourceEnabled: Bool { inputSourceState == .ready }
    var isDeployed: Bool { FileManager.default.fileExists(atPath: paths.builtConfig("default").path) }
    var enabledSchemas: [String] { _ = revision; return store.pendingSchemas() }
    var availableSchemas: [SchemaInfo] { _ = revision; return SchemaDiscovery.available(paths: paths) }
    /// The scheme list is the one RimeLingo ships: nobody has set it on this install.
    var usesShippedSchemeList: Bool { _ = revision; return store.usesShippedSchemaList() }
    /// The scheme chosen last in the scheme menu, as librime remembers it.
    var schemeInUse: String? { store.schemaInUse() }
    var squirrelDirExists: Bool { FileManager.default.fileExists(atPath: RimeLingoPaths.squirrelUserDir.path) }
    /// The scheme an import from 鼠须管 would make the main one. Nil when it names none, or
    /// when a list chosen in Settings stays in front of the imported one.
    var schemeFromSquirrel: (id: String, name: String)? {
        _ = revision
        guard ConfigLayers(paths: paths).generatedValue(.default, keypath: "schema_list") == nil else { return nil }
        return SquirrelImporter(paths: paths).primaryScheme()
    }
    /// Candidates per page and layout an import from 鼠须管 would put into effect. Nil where
    /// it says nothing, or where a value chosen in Settings stays in front of it.
    var habitsFromSquirrel: (pageSize: Int?, layout: String?) {
        _ = revision
        let layers = ConfigLayers(paths: paths)
        let brought = SquirrelImporter(paths: paths).candidateHabits()
        return (layers.generatedValue(.default, keypath: "menu/page_size") == nil ? brought.pageSize : nil,
                layers.generatedValue(.frontend, keypath: "style/rimelingo/candidate_list_layout") == nil ? brought.layout : nil)
    }
    var importReport: URL { paths.rimelingoDir.appendingPathComponent("import-report.json") }
    var hasImported: Bool { FileManager.default.fileExists(atPath: importReport.path) }
    /// What the last import could not carry over (e.g. learned frequencies). A successful
    /// deploy says nothing about these, so the import card shows them (#23).
    var importWarnings: [String] { _ = revision; return SquirrelImporter.Report.load(paths)?.warnings ?? [] }
    /// The deploy status mentions import warnings only for the import that produced them;
    /// the import card keeps listing them.
    private(set) var justImported = false

    // MARK: - Settings

    func value(_ setting: SettingCatalog.Setting) -> ConfigValue? {
        _ = revision
        return store.value(for: setting)
    }

    func isCustomized(_ setting: SettingCatalog.Setting) -> Bool {
        _ = revision
        return store.isCustomized(setting)
    }

    func set(_ value: ConfigValue, for setting: SettingCatalog.Setting) {
        perform { try store.set(value, for: setting) }
    }

    func reset(_ setting: SettingCatalog.Setting) {
        perform { try store.reset(setting) }
    }

    func reset(_ settings: [SettingCatalog.Setting]) {
        perform { for setting in settings { try store.reset(setting) } }
    }

    // MARK: - RimeLingo's own shortcuts

    /// The key of `action` as it is in effect, for texts that name it.
    func keys(_ action: ShortcutAction) -> String {
        HotkeyFormatter.display(ShortcutBindings(features: features)[action])
    }

    /// A scheme by the name it gives itself.
    func schemaName(_ id: String) -> String { availableSchemas.first { $0.id == id }?.name ?? id }

    /// What the primary scheme types besides words.
    var typingExtras: [TypingExtras.Item] {
        _ = revision
        guard let schema = enabledSchemas.first, let built = store.built(.schema(schema)) else { return [] }
        return TypingExtras(schema: built).items
    }

    /// The Shift keys that switch between Chinese and English; either can be turned off.
    var modeKeyName: String {
        let works = ["ascii_composer.shift_l", "ascii_composer.shift_r"].map { id in
            setting(id).flatMap(value)?.stringValue != "noop"
        }
        return works == [true, false] ? "左 Shift" : works == [false, true] ? "右 Shift" : "Shift"
    }

    /// What the Shift key switches, by the scope in effect.
    var modeScopeDetail: String {
        let press = modeKeyName == "Shift" ? "单按 Shift" : "单按\(modeKeyName)"
        guard let setting = setting("ascii_state.scope"), case let .string(scope)? = value(setting), scope != "global"
        else { return "\(press)；所有应用共用同一个状态，默认英文的应用除外" }
        return scope == "app" ? "\(press)；每个应用记住自己的状态" : "\(press)；每个输入框记住自己的状态"
    }

    /// How the quick menu is opened from the keyboard, as the user set it up.
    var menuKeys: String { features.menuHoldKey.displayName ?? keys(.quickMenu) }

    /// The same with how to press them, for the middle of a sentence.
    var menuGesture: String { "\(features.menuHoldKey == .off ? "按" : "长按") \(menuKeys)" }

    /// The catalog's hotkey settings as stored, for duplicate detection.
    var catalogHotkeys: [(shortcut: String, title: String)] {
        catalog.settings.flatMap { setting in hotkeys(of: setting).map { (shortcut: $0, title: setting.title) } }
    }

    private func hotkeys(of setting: SettingCatalog.Setting) -> [String] {
        switch setting.type {
        case .hotkey: [value(setting)?.stringValue ?? ""].filter { !$0.isEmpty }
        case .hotkeyList: (value(setting)?.listValue ?? []).compactMap(\.stringValue)
        default: []
        }
    }

    /// Why `hotkey` cannot be given to `setting`; a refused one is not saved.
    func refusal(of hotkey: String, for setting: SettingCatalog.Setting) -> String? {
        let others = catalog.settings.filter { $0.id != setting.id }
            .flatMap { other in hotkeys(of: other).map { (shortcut: $0, title: other.title) } }
        guard let issue = ShortcutBindings(features: features).issue(recordingHotkey: hotkey, setting: setting.id, others: others)
        else { return nil }
        return "未采用 \(HotkeyFormatter.display(hotkey))：\(issue.message)"
    }

    /// Why some of the hotkeys the assistant proposes cannot be taken, by setting id.
    func hotkeyRefusals(_ proposals: [ConfigAssistant.Proposal]) -> [String: String] {
        var proposed: [String: [String]] = [:]
        for proposal in proposals {
            switch proposal.setting.type {
            case .hotkey: proposed[proposal.id] = [proposal.proposed.stringValue].compactMap { $0 }
            case .hotkeyList: proposed[proposal.id] = (proposal.proposed.listValue ?? []).compactMap(\.stringValue)
            default: continue
            }
        }
        guard !proposed.isEmpty else { return [:] }
        let settings = catalog.settings.map { (id: $0.id, title: $0.title, keys: hotkeys(of: $0)) }
        return ShortcutBindings(features: features).refusals(proposing: proposed, settings: settings)
    }

    /// Restores a hotkey setting, and says so when a key that came back is in use elsewhere.
    func resetHotkeys(_ setting: SettingCatalog.Setting) -> String? {
        reset(setting)
        let others = catalog.settings.filter { $0.id != setting.id }
            .flatMap { other in hotkeys(of: other).map { (shortcut: $0, title: other.title) } }
        for hotkey in hotkeys(of: setting) {
            let issue = ShortcutBindings(features: features).issue(recordingHotkey: hotkey, setting: setting.id, others: others)
            switch issue {
            case .duplicate, .taken:
                return "已恢复为 \(HotkeyFormatter.display(hotkey))，但它\(issue?.message ?? "")，请改掉其中一个"
            default: continue
            }
        }
        return nil
    }

    /// Recording and restoring take the same checks. A refused shortcut is not saved, and
    /// the reason is returned.
    func assign(_ shortcut: String, to action: ShortcutAction) -> String? {
        if let issue = ShortcutBindings(features: features).issue(recording: shortcut, for: action, others: catalogHotkeys) {
            return "未采用 \(HotkeyFormatter.display(shortcut))：\(issue.message)"
        }
        updateFeatures { $0[shortcut: action] = shortcut }
        return nil
    }

    func setting(_ id: String) -> SettingCatalog.Setting? { catalog.setting(id) }

    /// The primary schema's name when it sets `setting` itself, out of reach of the
    /// default.yaml value the setting writes.
    func schemaSettingItself(_ setting: SettingCatalog.Setting) -> String? {
        _ = revision
        guard let schema = enabledSchemas.first, store.schemaSetsItself(setting, schemaID: schema) else { return nil }
        return schemaName(schema)
    }

    func setEnabledSchemas(_ ids: [String]) {
        perform { try store.setEnabledSchemas(ids) }
        followPrimaryScheme()
    }

    /// Switch options of the primary schema, for multi-select controls.
    var availableSwitches: [(name: String, title: String)] {
        _ = revision
        guard let schema = enabledSchemas.first,
              let switches = store.built(.schema(schema))?.value(at: "switches")?.listValue else { return [] }
        let known = ["ascii_mode": "中英文", "full_shape": "全角", "ascii_punct": "英文标点", "traditionalization": "繁体",
                     "emoji": "Emoji", "search_single_char": "单字优先", "simplification": "简化字"]
        return switches.compactMap { item -> (String, String)? in
            guard let name = item["name"]?.stringValue else { return nil }
            let states = item["states"]?.listValue?.compactMap(\.stringValue) ?? []
            return (name, known[name] ?? (states.last ?? name))
        }
    }

    /// `.gram` language models available in the user and shared data directories.
    var gramModels: [String] {
        _ = revision
        _ = activationRevision
        let dirs = [paths.userDataDir, paths.sharedDataDir].compactMap { $0 }
        let files = dirs.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])) ?? [] }
        let names = files.filter {
            let values = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            return $0.pathExtension == "gram" && values?.isRegularFile == true && values?.isSymbolicLink != true && (values?.fileSize ?? 0) > 0
        }.map { $0.deletingPathExtension().lastPathComponent }
        return Array(Set(names)).sorted()
    }

    var hasLanguageModels: Bool {
        !gramModels.isEmpty || !unlistedModelPackages.isEmpty || registry.packages.contains { $0.kind == .model }
    }

    var appOptions: [SettingsStore.AppOption] { _ = revision; return store.appOptions() }

    func setAppOption(_ option: SettingsStore.AppOption) { perform { try store.setAppOption(option) } }
    func removeAppOption(_ bundleID: String) { perform { try store.removeAppOption(bundleID) } }

    // MARK: - 智能配置 (recommended per-app options)

    enum AppScanPhase: Equatable {
        case idle
        case scanning(fraction: Double, name: String, path: String?)
        case review
        case applied(Int)
    }

    private(set) var appScanPhase: AppScanPhase = .idle
    private(set) var appSuggestions: [AppRecommendations.Suggestion] = []

    /// Scans installed apps and proposes options from the recommendation rules; nothing
    /// is written until `applyAppSuggestions()`.
    func scanInstalledApps() async {
        guard appScanPhase == .idle || appScanPhase == .review || { if case .applied = appScanPhase { true } else { false } }() else { return }
        appSuggestions = []
        appScanPhase = .scanning(fraction: 0, name: "", path: nil)
        let apps = await AppScanner.scan { [weak self] fraction, app in
            self?.appScanPhase = .scanning(fraction: fraction, name: app.name, path: app.url?.path)
        }
        let existing = Set(store.appOptions().map(\.bundleID))
        appSuggestions = AppRecommendations.load(paths).suggestions(for: apps, existing: existing)
        appScanPhase = .review
    }

    /// Apps that already have options (shown as "kept" in onboarding).
    var configuredAppCount: Int { _ = revision; return store.appOptions().count }

    func toggleAppSuggestion(_ id: String) {
        guard let index = appSuggestions.firstIndex(where: { $0.id == id }) else { return }
        appSuggestions[index].selected.toggle()
    }

    /// Changing the mode of a row also ticks it: the user evidently wants it applied.
    func setAppSuggestionMode(_ id: String, _ mode: SettingsStore.AppOption.InitialMode) {
        guard let index = appSuggestions.firstIndex(where: { $0.id == id }) else { return }
        appSuggestions[index].initialMode = mode
        appSuggestions[index].selected = true
    }

    func applyAppSuggestions() {
        let chosen = appSuggestions.filter(\.selected)
        perform { for suggestion in chosen { try store.setAppOption(suggestion.option) } }
        appSuggestions = []
        appScanPhase = .applied(chosen.count)
    }

    func dismissAppScan() {
        appSuggestions = []
        appScanPhase = .idle
    }

    /// Runs a write, records pending state and refreshes views.
    func perform(_ body: () throws -> Void) {
        do {
            try body()
            hasPendingChanges = true
            lastError = nil
        } catch {
            lastError = userText(error)
        }
        revision += 1
    }

    // MARK: - Appearance

    var previewFrontend: ConfigValue { _ = revision; return store.previewFrontend() }

    func theme(dark: Bool, scheme: String? = nil) -> PanelTheme {
        PanelTheme(frontend: previewFrontend, dark: dark, schemeOverride: scheme)
    }

    var colorSchemes: [(id: String, name: String)] { PanelTheme.schemeNames(in: previewFrontend) }

    static let customSchemeID = "rimelingo_custom"

    /// The scheme in use in one appearance; dark follows light when it has none of its own.
    func selectedScheme(dark: Bool) -> String? {
        let light = previewFrontend.value(at: "style/color_scheme")?.stringValue
        return dark ? previewFrontend.value(at: "style/color_scheme_dark")?.stringValue ?? light : light
    }

    var hasCustomScheme: Bool { colorSchemes.contains { $0.id == Self.customSchemeID } }

    /// Uses 「我的配色」 in one appearance; the other one keeps what it has.
    func selectCustomScheme(dark: Bool) {
        let other = selectedScheme(dark: !dark)
        perform {
            try store.layers.updateGenerated(.frontend) { patch in
                patch.removeAll { $0.key == "style/color_scheme" || $0.key == "style/color_scheme_dark" }
                let light = dark ? other : Self.customSchemeID, night = dark ? Self.customSchemeID : other
                if let light { patch.append(.init("style/color_scheme", .string(light))) }
                if let night { patch.append(.init("style/color_scheme_dark", .string(night))) }
            }
        }
    }

    /// Copies a scheme into the editable `rimelingo_custom` scheme and uses it in one appearance.
    func customizeScheme(from base: PanelTheme, dark: Bool) {
        let colors: [(String, ThemeColor)] = [
            ("back_color", base.backColor), ("border_color", base.borderColor),
            ("preedit_back_color", base.preeditBackColor), ("text_color", base.textColor),
            ("hilited_text_color", base.hilitedTextColor), ("hilited_back_color", base.hilitedBackColor),
            ("candidate_text_color", base.candidateTextColor), ("comment_text_color", base.commentTextColor),
            ("label_color", base.labelColor), ("hilited_candidate_back_color", base.hilitedCandidateBackColor),
            ("hilited_candidate_text_color", base.hilitedCandidateTextColor),
            ("hilited_comment_text_color", base.hilitedCommentTextColor),
            ("hilited_candidate_label_color", base.hilitedCandidateLabelColor)
        ]
        let scheme = ConfigValue.map(
            [.init("name", "我的配色"), .init("author", "RimeLingo Settings"), .init("color_format", "argb")]
                + colors.map { .init($0.0, .string($0.1.argbString)) }
        )
        perform {
            try store.layers.updateGenerated(.frontend) { patch in
                patch.removeAll { $0.key.hasPrefix("preset_color_schemes/\(Self.customSchemeID)") }
                patch.append(.init("preset_color_schemes/\(Self.customSchemeID)", scheme))
            }
        }
        if lastError == nil { selectCustomScheme(dark: dark) }
    }

    // MARK: - Theme links (rimelingo-ime://theme, docs/themes.md)

    /// Links waiting for confirmation, shown one at a time.
    private(set) var themeImports: [ThemePackage.Decoded] = []
    private(set) var themeImportError: String?
    private(set) var themeNotice: String?

    /// Validates an `rimelingo-ime://theme` link and queues it; nothing is written until the
    /// user confirms in the import sheet.
    func receiveThemeLink(_ url: URL) {
        do {
            let decoded = try ThemePackage.decode(url: url)
            guard !themeImports.contains(where: { $0.package == decoded.package }) else { return }
            themeImports.append(decoded)
            themeImportError = nil
        } catch {
            themeImportError = error.localizedDescription
        }
    }

    func themeImportPlan(_ package: ThemePackage) -> ThemeImportPlan {
        ThemeImportPlan(package: package, frontend: previewFrontend,
                        generatedPatch: (try? store.layers.generatedPatch(.frontend)) ?? [])
    }

    /// How a package would render with the user's own layout and font.
    /// With `adoptLayout`, the theme's radii, padding and font sizes replace the user's
    /// own panel settings, as they would after importing.
    func theme(for package: ThemePackage, dark: Bool, adoptLayout: Bool = false) -> PanelTheme {
        var frontend = previewFrontend
        frontend.set(package.schemeValue, at: "preset_color_schemes/\(package.id)")
        if adoptLayout, let layout = package.layout {
            for (key, value) in layout { frontend.set(.double(value), at: "style/rimelingo/\(key)") }
        }
        return PanelTheme(frontend: frontend, dark: dark, schemeOverride: package.id)
    }

    func confirmThemeImport(activate: Bool, target: ThemeImportPlan.Target, adoptLayout: Bool = false) {
        guard let decoded = themeImports.first else { return }
        let plan = themeImportPlan(decoded.package)
        perform {
            try store.layers.updateGenerated(.frontend) { patch in
                plan.apply(to: &patch, activate: activate, target: target, adoptLayout: adoptLayout)
            }
        }
        themeNotice = plan.isBuiltIn ? "已切换到内置主题「\(decoded.package.name)」"
            : activate ? "已导入并启用「\(decoded.package.name)」" : "已导入「\(decoded.package.name)」，可在外观中选择"
        themeImports.removeFirst()
    }

    func cancelThemeImport() {
        if !themeImports.isEmpty { themeImports.removeFirst() }
    }

    func dismissThemeImportError() { themeImportError = nil }
    func dismissThemeNotice() { themeNotice = nil }

    // MARK: - Deploy

    /// Coalesces bursts of edits (slider drags, several toggles) into one deploy.
    private var autoDeployPauses = 0

    /// Takes back the change being validated.
    @ObservationIgnored private var takeBack: (() -> Void)?

    /// Quitting before the validation is over: the change must neither be applied nor stay in
    /// the files. The editor keeps its text.
    func abandonValidation() {
        guard let takeBack else { return }
        takeBack()
        self.takeBack = nil
        validationAbandoned = true
    }

    /// The validation still running is about a change that was taken back.
    @ObservationIgnored private(set) var validationAbandoned = false

    /// Holds automatic deploys while a change is still being validated (advanced YAML).
    /// `takeBack` puts back what was there before.
    func pauseAutoDeploy(takeBack: @escaping () -> Void) {
        self.takeBack = takeBack
        validationAbandoned = false
        autoDeployPauses += 1
        autoDeployTask?.cancel()
    }

    func resumeAutoDeploy() {
        autoDeployPauses = max(0, autoDeployPauses - 1)
        takeBack = nil
        if autoDeployPauses == 0, hasPendingChanges { scheduleAutoDeploy() }
    }

    private func scheduleAutoDeploy() {
        autoDeployTask?.cancel()
        guard autoDeployPauses == 0 else { return }
        autoDeployTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            await self.deploy(automatic: true)
        }
    }

    /// Where the latest change stands, for lines that report one.
    var applyOutcome: SetupOutcome {
        var failure: String?
        if case let .failed(message) = deployState { failure = message }
        return .resolve(failure: failure, importMissing: false, deploying: deployState == .deploying, pending: hasPendingChanges)
    }

    /// Settings applied from the input menu (or by anyone but this window) count too: a
    /// failure shown here is over then.
    private func observeApplying() {
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.leelib.rimelingo.deploy.result"), object: nil, queue: .main
        ) { [weak self] note in
            guard note.userInfo?["request"] == nil, note.userInfo?["ok"] as? Bool == true else { return }
            MainActor.assumeIsolated {
                guard let self, self.actions.failure(.apply) != nil else { return }
                self.actions.finish(.apply)
                self.hasPendingChanges = !ConfigLayers(paths: self.paths).dirtyTargets().isEmpty
                self.revision += 1
            }
        }
    }

    /// Does again what failed.
    func retry(_ action: ActionStatus.Action) async {
        switch action {
        case .apply: await deploy()
        case .importSetup: await importSquirrel(from: importSource)
        case .sync: await syncNow()
        }
    }

    /// Applies pending changes. Automatic deploys are incremental (appearance changes
    /// reload in milliseconds); the manual 重新部署 rebuilds everything.
    func deploy(automatic: Bool = false) async {
        // Deploys run one after another; a request made meanwhile waits for its turn.
        let previous = deployChain
        let task = Task { [weak self] in
            await previous?.value
            await self?.performDeploy(automatic: automatic)
        }
        deployChain = task
        await task.value
    }

    private var deployChain: Task<Void, Never>?
    /// Phrase tables are read when librime builds a session: after editing them, the
    /// appearance-only fast path is not enough and the sessions must be recreated.
    @ObservationIgnored private var needsEngineReload = false

    private func performDeploy(automatic: Bool) async {
        // An automatic pass queued behind another may find nothing left to apply.
        if automatic, !hasPendingChanges { return }
        let startedWith = changeCount
        justImported = false
        actions.begin(.apply)
        deployStage = "正在保存设置…"
        let started = Date()
        let expected = max(0.3, UserDefaults.standard.double(forKey: automatic ? "deploy.lastAutoDuration" : "deploy.lastDuration"))
        deployProgress = 0.05
        let ticker = Task { [weak self] in
            // Eases toward 90 % over the expected duration; the result jumps to 100 %.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, self.deployState == .deploying else { return }
                let t = Date().timeIntervalSince(started) / (expected == 0.3 ? 2.5 : expected)
                self.deployProgress = 0.05 + 0.85 * (1 - exp(-2.2 * t))
            }
        }
        let reload = needsEngineReload
        needsEngineReload = false
        let result = await deployer.deploy(automatic: automatic && !reload) { [weak self] stage, total in
            if stage == DeployService.slowStage { self?.actions.markSlow(.apply) }
            self?.deployStage = switch stage {
            case DeployService.slowStage: ""
            case "frontend": "正在应用外观…"
            case "schemas" where total > 0: "正在编译 \(total) 个配置…"
            default: "正在应用…"
            }
        }
        ticker.cancel()
        UserDefaults.standard.set(Date().timeIntervalSince(started), forKey: automatic ? "deploy.lastAutoDuration" : "deploy.lastDuration")
        switch result {
        case .success:
            actions.finish(.apply)
            deployProgress = 1
            if changeCount == startedWith { hasPendingChanges = false }
            followPrimaryScheme()
        case let .failure(message):
            actions.finish(.apply, failure: message)
            deployProgress = nil
            if reload { needsEngineReload = true }
        }
        deployStage = ""
        revision += 1
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            if self?.deployState != .deploying { self?.deployProgress = nil }
        }
        // Edits made while deploying get their own pass.
        if changeCount != startedWith, case .succeeded = deployState { scheduleAutoDeploy() }
    }

    var phraseTables: [PhraseTable] { _ = revision; return store.phraseTables() }

    /// The scheme whose phrase table was opened last by itself.
    @ObservationIgnored private var phraseTableScheme: String?

    /// Opens the phrase table the main scheme types with (双拼 uses custom_phrase_double) when
    /// another scheme has become the main one. A table picked by hand stays until then.
    private func followPrimaryScheme() {
        let primary = store.pendingSchemas().first
        if primary != phraseTableScheme {
            phraseTableScheme = primary
            let table = store.primaryPhraseTable()
            if table.name != phraseTable.name { return selectPhraseTable(table) }
        }
        // The same table, perhaps used by other schemes now: the picker compares all of it.
        if let table = store.phraseTables().first(where: { $0.name == phraseTable.name }) { phraseTable = table }
    }

    func selectPhraseTable(_ table: PhraseTable) {
        phraseTable = table
        phraseNotice = nil
        loadPhrases()
    }

    /// Merges phrases from a file into the current table (duplicates skipped).
    func importPhrases(from url: URL) {
        do {
            let before = CustomPhrases.load(from: store.phraseTableURL(phraseTable))
            let result = try store.importPhrases(from: url, into: phraseTable, code: phraseCode)
            loadPhrases()
            if result.added > 0 { addedPhrases = phrases.added(since: before) }
            let skipped = result.skippedDetail
            phraseNotice = if result.added > 0 {
                PhraseNotice(text: "已导入 \(result.added) 条" + (result.skipped > 0 ? "，跳过 \(result.skipped) 条（\(skipped)）" : ""))
            } else if result.skipped > 0 {
                PhraseNotice(text: "没有导入新词条：\(skipped)" + (noPinyinCodeReason == nil ? "" : "。这个方案要在文件里写上每个词的编码"), isWarning: true)
            } else {
                PhraseNotice(text: "文件里没有词条", isWarning: true)
            }
            if result.added > 0 { needsEngineReload = true; hasPendingChanges = true }
        } catch is PhraseImportError {
            phraseNotice = PhraseNotice(text: "读不了「\(url.lastPathComponent)」：请另存为 UTF-8 编码的文本文件再试", isWarning: true)
        } catch {
            phraseNotice = PhraseNotice(text: "没有导入，原来的短语没有变：\(userText(error))", isWarning: true)
        }
        revision += 1
    }

    /// Writes the current table to a file of the user's, in the format importing reads.
    func exportPhrases(to url: URL) {
        do {
            try phrases.save(to: url)
            phraseNotice = PhraseNotice(text: "已导出 \(phrases.phrases.count) 条到「\(url.lastPathComponent)」")
        } catch {
            phraseNotice = PhraseNotice(text: "没有导出：\(error.localizedDescription)", isWarning: true)
        }
    }

    /// Plan of a RIME directory import (dry run), shown before importing.
    func importPlan(from source: URL) -> Result<SquirrelImporter.Plan, any Error> {
        Result { try SquirrelImporter(paths: paths, source: source).plan() }
    }

    func importSquirrel(from source: URL = RimeLingoPaths.squirrelUserDir) async {
        importSource = source
        actions.begin(.importSetup)
        var failure: String?
        if deployer.usesInputMethod {
            // The running input method holds the user dictionaries: import here, then let it
            // deploy and merge the learned-frequency snapshots (#23).
            let result = await deployer.run(["import-squirrel", "--from", source.path, "--no-deploy"])
            if result.ok {
                let outcome = await deployer.deployImportedViaInputMethod { [weak self] stage, _ in
                    if stage == DeployService.slowStage { self?.actions.markSlow(.importSetup) }
                }
                if case let .failure(message) = outcome { failure = message }
            } else {
                failure = result.output.suffix(400).description
            }
        } else {
            let result = await deployer.run(["import-squirrel", "--from", source.path])
            if !result.ok { failure = result.output.suffix(400).description }
        }
        actions.finish(.importSetup, failure: failure)
        justImported = true
        followPrimaryScheme()
        loadPhrases()
        if failure == nil { hasPendingChanges = false }
        revision += 1
    }

    // MARK: - Phrases

    private func loadPhrases() {
        deletedPhrases = nil
        addedPhrases = nil
        do {
            phrases = try CustomPhrases.read(from: store.phraseTableURL(phraseTable))
            phrasesReadable = true
        } catch {
            phrases = CustomPhrases()
            phrasesReadable = false
        }
    }

    /// The current table as it is on disk now; nil, and the table locked, when it cannot be read.
    private func phrasesOnDisk() -> CustomPhrases? {
        do {
            return try CustomPhrases.read(from: store.phraseTableURL(phraseTable)).keepingIDs(of: phrases)
        } catch {
            phrases = CustomPhrases()
            phrasesReadable = false
            return nil
        }
    }

    /// Shows what other programs changed in the table meanwhile.
    private func refreshPhrases() {
        guard phrasesReadable else { return loadPhrases() }
        guard let current = phrasesOnDisk(), current != phrases else { return }
        phrases = current
    }

    /// Changes the current table and saves it. False when nothing could be written.
    @discardableResult
    func updatePhrases(_ body: (inout CustomPhrases) -> Void) -> Bool {
        guard phrasesReadable, let current = phrasesOnDisk() else { return false }
        var changed = current
        body(&changed)
        deletedPhrases = nil
        addedPhrases = nil
        // What the last action reported is over; an action sets its own after this.
        phraseNotice = nil
        guard changed != current else {
            phrases = current
            return true
        }
        do {
            try changed.save(to: store.phraseTableURL(phraseTable))
        } catch {
            lastError = "自定义短语没有保存：\(error.localizedDescription)"
            return false
        }
        phrases = changed
        needsEngineReload = true
        hasPendingChanges = true
        return true
    }

    /// Adds a phrase typed by the user and says what happened; nil when it was not added.
    func addPhrase(text: String, code: String) -> CustomPhrases.Phrase? {
        let phrase = CustomPhrases.Phrase(text: text, code: CustomPhrases.normalizedCode(code))
        var added = false
        guard updatePhrases({ added = $0.add(phrase) }) else { return nil }
        phraseNotice = added ? PhraseNotice(text: "已添加「\(phrase.text)」，打 \(phrase.code) 就能出来")
            : PhraseNotice(text: "已经有「\(phrase.text)」（\(phrase.code)）了", isWarning: true)
        return added ? phrase : nil
    }

    func deletePhrases(_ ids: Set<CustomPhrases.Phrase.ID>) {
        var removed: [CustomPhrases.Removed] = []
        guard updatePhrases({ removed = $0.remove(ids: ids) }), !removed.isEmpty else { return }
        deletedPhrases = removed
        phraseNotice = PhraseNotice(text: "已删除 \(removed.count) 条")
    }

    /// What the empty table of the scheme in use could take over from the other tables.
    var phrasesToCopy: [CustomPhrases.Phrase] {
        _ = revision
        guard phrasesReadable, phrases.phrases.isEmpty, phraseTable.name == store.primaryPhraseTable().name else { return [] }
        return store.phrasesElsewhere(for: phraseTable)
    }

    func copyPhrases() {
        let found = phrasesToCopy
        var added: [CustomPhrases.Phrase] = []
        guard updatePhrases({ phrases in added = found.filter { phrases.add($0) } }), !added.isEmpty else { return }
        addedPhrases = added
        phraseNotice = PhraseNotice(text: "已复制 \(added.count) 条")
    }

    /// Takes back the last deletion, copy or import.
    func undoPhraseChange() {
        if let removed = deletedPhrases {
            updatePhrases { $0.restore(removed) }
        } else if let added = addedPhrases {
            updatePhrases { phrases in for phrase in added { phrases.remove(text: phrase.text, code: phrase.code) } }
        }
        phraseNotice = nil
    }

    // MARK: - Packages

    func installed(_ id: String) -> InstalledPackage? { _ = revision; return PackageManager(paths: paths).installed(id) }

    /// Installs a scheme in place of the ones it cannot live beside (asked for in the UI).
    /// They stay until it is there: a failed download leaves everything as it was.
    func installReplacing(_ package: DictionaryPackage) async {
        await install(package, replacing: (package.conflicts ?? []).filter { installed($0) != nil })
    }

    /// Makes `schema` the primary (first) enabled schema — what new sessions type with.
    func makePrimary(_ schema: String) {
        setEnabledSchemas([schema] + enabledSchemas.filter { $0 != schema })
    }

    /// Installs (or updates) `package` at its newest upstream version, or at the version this
    /// release was tested with (`tested`). Installed packages change only through here.
    func install(_ package: DictionaryPackage, tested: Bool = false, replacing: [String] = []) async {
        packageActivity[package.id] = tested ? "准备下载…" : Self.describe(.checkingLatest)
        packageNotices[package.id] = nil
        let manager = PackageManager(paths: paths)
        let progress: @Sendable (PackageProgress) -> Void = { step in
            Task { @MainActor in self.packageActivity[package.id] = Self.describe(step) }
        }
        do {
            let before = ([package.id] + replacing).map { manager.installed($0) }
            if tested {
                try await manager.install(package.id, replacing: replacing, progress: progress)
            } else {
                let result = try await manager.installLatest(package.id, replacing: replacing, progress: progress)
                if result.fallback == nil { latestPackages[package.id] = result.package }
                packageNotices[package.id] = result.fallback.map { Self.notice($0, installed: result.record.version) }
            }
            // A schema renamed upstream (or listed wrongly before) stays enabled under its name now.
            // One it replaces hands its place to it.
            for record in before { try store.followSchemas(of: package, from: record) }
            packageActivity[package.id] = nil
            hasPendingChanges = true
        } catch {
            packageActivity[package.id] = nil
            lastError = "\(package.title)：\(userText(error))"
        }
        revision += 1
    }

    /// Asks GitHub for the newest version of every package, at most every 30 minutes (60
    /// unauthenticated requests an hour per address; this takes four or five).
    func refreshLatestPackages() async {
        if let checked = latestCheckedAt, Date().timeIntervalSince(checked) < 30 * 60 { return }
        let found = await PackageUpstream().latest(registry.packages)
        if !found.isEmpty { latestCheckedAt = Date() }
        latestPackages.merge(found) { _, newer in newer }
    }

    /// The newest version of an installed package when it is another than the installed one.
    func update(for package: DictionaryPackage) -> DictionaryPackage? {
        guard let installed = installed(package.id), let latest = latestPackages[package.id],
              installed.isOutdated(comparedTo: latest) else { return nil }
        return latest
    }

    private static func describe(_ step: PackageProgress) -> String {
        switch step {
        case .checkingLatest: "正在查询最新版本…"
        case .usingCached: "使用已下载的文件…"
        case .downloading: "正在下载…"
        case .extracting: "正在解压…"
        case let .installing(count): "正在安装 \(count) 个文件…"
        }
    }

    private static func notice(_ fallback: LatestFallback, installed version: String) -> String {
        switch fallback {
        case .unavailable:
            "暂时无法向 GitHub 查询最新版本，已安装灵译测试过的 \(version)。之后有新版本时可以在「管理」里更新。"
        case let .missingSchemas(latest, schemas):
            "最新版 \(latest) 里没有方案 \(schemas.joined(separator: "、"))，已安装灵译测试过的 \(version)。"
        }
    }

    func uninstall(_ package: DictionaryPackage) { uninstall(id: package.id) }

    /// Also clears the settings that point at a language model the package installed.
    func uninstall(id: String) {
        perform { try store.uninstallPackage(id) }
    }

    /// Installed packages the registry no longer lists which hold a language model file.
    var unlistedModelPackages: [InstalledPackage] {
        _ = revision
        return PackageManager(paths: paths).installedPackages().filter {
            registry.package($0.id) == nil && !$0.languageModelNames.isEmpty
        }
    }

    // MARK: - Subscribed vocabularies

    /// The input method updates these in the background: coming back to the window reads them again.
    var subscriptions: [VocabularySubscription] {
        _ = revision
        _ = activationRevision
        return SubscriptionManager(paths: paths).subscriptions()
    }

    func setSubscriptionInterval(_ id: String, _ interval: VocabularySubscription.UpdateInterval) {
        do { try SubscriptionManager(paths: paths).setInterval(id: id, interval) } catch { lastError = userText(error) }
        revision += 1
    }

    /// e.g. "rime-ice 2026.06.30" from SharedSupport/rimelingo/VERSION.
    var baseDictionaryVersion: String? {
        guard let url = paths.sharedDataDir?.appendingPathComponent("rimelingo/VERSION"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let name = text.split(separator: " ").last.map(String.init) ?? text
        return name.replacingOccurrences(of: "rime-ice-", with: "").replacingOccurrences(of: "-full.zip", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var baseDictionaryMetadata: DictionaryMetadata? { DictionaryMetadata.load(paths) }

    /// False while the list's file cannot be read: nothing is written over it then.
    var subscriptionsReadable: Bool {
        _ = revision
        _ = activationRevision
        return (try? SubscriptionManager(paths: paths).readSubscriptions()) != nil
    }

    var canAddSubscription: Bool {
        subscriptionsReadable && subscriptions.count < SubscriptionManager.maxSubscriptions && subscriptionActivity == nil
    }

    /// Adds a feed, downloads it and redeploys so the words are typable right away.
    /// Returns false (and removes the entry) when nothing usable was downloaded.
    @discardableResult
    func addSubscription(url: String, name: String?) async -> Bool {
        guard subscriptionActivity == nil else { return false }
        subscriptionActivity = "正在下载…"
        subscriptionNotice = nil
        defer { subscriptionActivity = nil; revision += 1 }
        let manager = SubscriptionManager(paths: paths)
        let addition: SubscriptionManager.Addition
        do {
            addition = try await manager.subscribe(url: url, name: name)
        } catch {
            lastError = "订阅失败：\(userText(error))"
            return false
        }
        let item = addition.item
        if addition.alreadySubscribed {
            subscriptionNotice = item.lastError.map { "已经订阅过这个地址。刚刚重新检查「\(item.name)」没有成功：\($0)" }
                ?? "已经订阅过这个地址，刚刚重新检查了「\(item.name)」。"
        } else if let error = item.lastError {
            try? manager.remove(id: item.id)
            lastError = "订阅失败：\(error)"
            return false
        }
        lastError = nil
        if !addition.alreadySubscribed || addition.contentChanged { await deploy() }
        return true
    }

    func refreshSubscriptions() async {
        guard subscriptionActivity == nil else { return }
        subscriptionActivity = "正在检查更新…"
        defer { subscriptionActivity = nil; revision += 1 }
        let manager = SubscriptionManager(paths: paths)
        let result = await manager.refresh(mode: .manual)
        lastError = nil
        subscriptionNotice = result.summary(of: manager.subscriptions())
        revision += 1
        if result.changed { await deploy() }
    }

    func removeSubscription(_ id: String) async {
        do { try SubscriptionManager(paths: paths).remove(id: id) } catch { lastError = userText(error) }
        revision += 1
        await deploy()
    }

    // MARK: - 常用语 (snippets)

    var snippets: Snippets { _ = revision; return Snippets.load(paths) }
    /// False while the file cannot be read: nothing is written over it then.
    var snippetsReadable: Bool { _ = revision; return (try? Snippets.read(paths)) != nil }

    /// Saves right away; the input method reads the file when the quick menu opens, so
    /// no deploy is needed.
    func updateSnippets(_ body: (inout Snippets) -> Void) {
        var value = Snippets.load(paths)
        body(&value)
        do { try value.save(paths) } catch { lastError = userText(error) }
        revision += 1
    }

    // MARK: - Usage statistics

    let statsStore = UsageStatsStore()
    var features: RimeLingoFeatures { _ = revision; return RimeLingoFeatures.load(paths) }

    func setUsageStats(_ enabled: Bool) { updateFeatures { $0.usageStats = enabled } }

    /// Writes rimelingo/features.json and tells the input method to reload it.
    func updateFeatures(_ body: (inout RimeLingoFeatures) -> Void) {
        var features = RimeLingoFeatures.load(paths)
        let before = features
        body(&features)
        // Consent to send text is given for one server; a new one needs it again.
        if !OpenAICompatibleProvider.isSameServer(features.aiBaseURL, before.aiBaseURL) { features.aiRemoteAllowed = false }
        guard features != before else { return }
        do {
            try features.save(paths)
            // Also when the input method is not running to remove it itself.
            if before.debugLog, !features.debugLog {
                let log = DebugLogFiles(directory: paths.logDir)
                log.removeAll()
            }
            DistributedNotificationCenter.default().postNotificationName(
                RimeLingoFeatures.changedNotification, object: nil, userInfo: nil, deliverImmediately: true)
        } catch {
            lastError = userText(error)
        }
        revision += 1
    }

    func usageSummary(days: Int) -> UsageSummary { _ = revision; _ = statsRevision; return statsStore.summary(days: days) }

    /// Bumped to re-read the statistics files (the input method writes them every few minutes).
    private(set) var statsRevision = 0
    @ObservationIgnored private var cachedReport: (revision: Int, report: ActivityReport)?

    func refreshStats() { statsRevision += 1 }

    /// 输入统计: totals, series and breakdowns, read once per refresh.
    func activityReport() -> ActivityReport {
        let key = revision &* 1_000_003 &+ statsRevision
        if let cachedReport, cachedReport.revision == key { return cachedReport.report }
        let report = statsStore.report()
        cachedReport = (key, report)
        return report
    }

    func clearUsageStats() {
        statsStore.clear()
        hiddenUsageWord = nil // its counts are cleared as well
        DistributedNotificationCenter.default().postNotificationName(
            UsageStatsStore.clearedNotification, object: nil, userInfo: nil, deliverImmediately: true)
        revision += 1
    }

    /// The word hidden last, with its counts, so that hiding it can be undone.
    private(set) var hiddenUsageWord: (word: String, counts: [String: Int])?
    var hiddenUsageWords: [String] { _ = revision; return statsStore.blockedWords().sorted() }

    func blockUsageWord(_ word: String) {
        do { hiddenUsageWord = (word, try statsStore.block(word)) } catch { lastError = userText(error) }
        revision += 1
    }

    /// Counts a hidden word again; the one hidden last gets its earlier counts back.
    func unblockUsageWord(_ word: String) {
        let counts = hiddenUsageWord?.word == word ? hiddenUsageWord?.counts : nil
        do {
            try statsStore.unblock(word, restoring: counts ?? [:])
            if counts != nil { hiddenUsageWord = nil }
        } catch { lastError = userText(error) }
        revision += 1
    }

    /// The code a word gets in the open phrase table: 双拼 tables use 双拼 codes.
    func phraseCode(_ word: String) -> String? { phraseTable.code(for: word) }

    /// Why words are not given a code in the open table; nil for the pinyin schemes.
    var noPinyinCodeReason: String? {
        guard !phraseTable.takesPinyinCodes, let schema = phraseTable.schemas.first else { return nil }
        return "「\(schemaName(schema))」不是拼音方案，拼音编码打不出词；请到「自定义短语」页按它的编码添加"
    }

    /// Opens the table the main scheme reads: the phrases page starts there, and pinned and
    /// AI-found words go there.
    func openPrimaryPhraseTable() {
        let table = store.primaryPhraseTable()
        if table.name == phraseTable.name { phraseTable = table } else { selectPhraseTable(table) }
    }

    func pinUsageWord(_ word: String) -> String? {
        openPrimaryPhraseTable()
        if let noPinyinCodeReason {
            lastError = "没有置顶：\(noPinyinCodeReason)"
            return nil
        }
        guard let code = phraseCode(word) else { return nil }
        guard updatePhrases({ _ = $0.add(.init(text: word, code: code)) }) else {
            if lastError == nil { lastError = "没有置顶：自定义短语表读不了，请到「自定义短语」页查看" }
            return nil
        }
        revision += 1
        return code
    }

    func isPinned(_ word: String) -> Bool { phrases.phrases.contains { $0.text == word } }

    /// Removes the entry pinning added. A phrase the user wrote by hand under another
    /// code is left alone (returns false so the view can point to 自定义短语).
    func unpinUsageWord(_ word: String) -> Bool {
        openPrimaryPhraseTable()
        let codes = phraseTable.pinCodes(for: word)
        guard phrases.phrases.contains(where: { $0.text == word && codes.contains($0.code) }) else { return false }
        guard updatePhrases({ phrases in for code in codes { _ = phrases.remove(text: word, code: code) } }) else { return false }
        revision += 1
        return true
    }

    // MARK: - Sync

    var syncDir: String? { _ = revision; return store.syncDir }
    var missingSyncDir: String? { _ = revision; return store.missingSyncDir }
    var installationID: String? { _ = revision; return store.installationInfo()["installation_id"]?.stringValue }

    /// When this Mac last wrote its frequency snapshots to the sync folder.
    var lastSync: Date? {
        guard let installationID else { return nil }
        let folder = (syncDir.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? paths.userDataDir.appendingPathComponent("sync"))
            .appendingPathComponent(installationID)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.lastPathComponent.hasSuffix(".userdb.txt") }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    func setSyncDir(_ path: String?) { perform { try store.setSyncDir(path) } }

    @discardableResult
    func syncNow() async -> Bool {
        justImported = false
        actions.begin(.sync)
        if let missing = store.missingSyncDir {
            actions.finish(.sync, failure: SettingsStore.missingSyncDirMessage(missing))
            revision += 1
            return false
        }
        let outcome = await deployer.sync { [weak self] stage, _ in
            if stage == DeployService.slowStage { self?.actions.markSlow(.sync) }
        }
        if case let .failure(message) = outcome {
            actions.finish(.sync, failure: message)
        } else {
            actions.finish(.sync)
        }
        revision += 1
        return outcome == .success
    }

    // MARK: - Backup (local only)

    private(set) var backupActivity: String?
    private(set) var backupNotice: String?
    /// The notice says something is missing: shown in amber.
    private(set) var backupNoticeIsWarning = false
    /// The copy saved before the last restore, for going back in one click.
    private(set) var backupBeforeRestore: URL?
    /// What that restore added, for the same.
    @ObservationIgnored private var addedByRestore: [String] = []
    var backupManager: BackupManager { BackupManager(paths: paths, statsDirectory: statsStore.directory) }

    /// Exports fresh frequency snapshots (RIME sync), then writes the backup file.
    func createBackup(to url: URL, includeStats: Bool) async {
        backupActivity = "正在导出词频快照…"
        let synced = await syncNow()
        backupActivity = "正在打包…"
        defer { backupActivity = nil }
        let manager = backupManager
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        do {
            let manifest = try await Task.detached { try manager.create(at: url, includeStats: includeStats, appVersion: version) }.value
            let line = BackupResultLine(fileName: url.lastPathComponent, manifest: manifest, refreshed: synced,
                                        lastSync: lastSync?.formatted(date: .abbreviated, time: .shortened))
            backupNotice = line.text
            backupNoticeIsWarning = line.isWarning
        } catch {
            lastError = "备份失败：\(userText(error))"
        }
    }

    /// Unpacks and verifies a backup; nothing changes until `restoreBackup`.
    func openBackup(_ url: URL) -> BackupManager.Opened? {
        do { return try backupManager.open(url) } catch {
            lastError = "无法读取备份：\(userText(error))"
            return nil
        }
    }

    /// Restores, then rebuilds everything: features reload in the input method, layers
    /// and phrase tables deploy, frequency snapshots merge through RIME sync.
    @discardableResult
    func restoreBackup(_ opened: BackupManager.Opened, removing: [String] = []) async -> Bool {
        backupActivity = "正在恢复…"
        defer { backupActivity = nil }
        do {
            let added = backupManager.additions(of: opened)
            let safety = try backupManager.restore(opened, removing: removing)
            addedByRestore = added
            backupNoticeIsWarning = false
            backupNotice = "已恢复。恢复前的配置已自动备份为「\(safety.lastPathComponent)」"
            backupBeforeRestore = safety
            // Models are gigabytes and stay out of the backup.
            let library = TranslationModelLibrary.shared
            library.refresh()
            if case let .model(id) = RimeLingoFeatures.load(paths).translationSource, let missing = LocalTranslationModel.all.first(where: { $0.id == id }),
               library.state(of: missing) != .ready {
                backupNotice? += "。翻译用的 Hy-MT3 不在备份里，请到「翻译」页下载"
            }
        } catch {
            lastError = "恢复失败：\(userText(error))"
            return false
        }
        DistributedNotificationCenter.default().postNotificationName(
            RimeLingoFeatures.changedNotification, object: nil, userInfo: nil, deliverImmediately: true)
        phraseTableScheme = nil
        followPrimaryScheme()
        phraseNotice = nil
        loadPhrases()
        needsEngineReload = true
        hasPendingChanges = true
        revision += 1
        await deploy()
        let applied = actions.failure(.apply) == nil
        let merged = await syncNow()
        if !applied {
            backupNotice = "备份里的内容已写回，但还没有应用成功：请点右上角「重试」。" + (backupNotice ?? "")
        }
        if !merged {
            backupNotice? += store.missingSyncDir == nil ? "。词频还没有合并：请到「同步与备份」点「同步」"
                : "。同步文件夹找不到，备份里的词频记录放在了配置文件夹里的 sync：到「同步与备份」点「恢复默认」，再点「同步」即可合并"
        }
        backupNoticeIsWarning = !applied || !merged
        return true
    }

    /// Puts back what was there before the last restore.
    func undoRestore() async {
        guard let url = backupBeforeRestore, let opened = openBackup(url) else { return }
        await restoreBackup(opened, removing: addedByRestore)
    }

    func closeBackup(_ opened: BackupManager.Opened) { backupManager.close(opened) }

    func dismissError() { lastError = nil }

    // MARK: - App updates

    let currentVersion = AppVersion.current()
    private(set) var updateState = UpdateState()
    /// Why this build does or does not update itself; nil until first evaluated.
    private(set) var updateEligibility: UpdateEligibility?
    private(set) var updateChecking = false
    private(set) var updateNotice: String?
    /// The answer to the user's "check for updates", shown as an alert until dismissed.
    private(set) var updatePrompt: UpdatePrompt?
    /// When the check whose answer is still awaited was asked for.
    @ObservationIgnored private var checkAsked: Date?
    /// Set when the user chose to install an update that is still downloading.
    @ObservationIgnored private var installWanted: Date?
    /// Set when the input method on disk is newer than this running settings app.
    private(set) var reopenForVersion: String?
    /// Reopening by itself did not work; the user has to quit and open the app.
    private(set) var reopenFailed = false
    /// Signed with the team's Developer ID certificate (a release), not a development build.
    let isDistributionBuild = SecCodeSignatureEvaluator().evaluateRunningProcess().satisfiesDeveloperID
    @ObservationIgnored private var observingUpdates = false

    /// The input method bundle this settings app is embedded in; only that one is updated.
    private static var embeddingBundle: URL? {
        guard let app = Locations.inputMethodApp, Bundle.main.bundleURL.path.hasPrefix(app.path + "/") else { return nil }
        return app
    }

    @ObservationIgnored private lazy var updater = UpdateCoordinator(
        paths: paths, bundle: Self.embeddingBundle ?? Bundle.main.bundleURL,
        bundleID: Locations.inputMethodBundleID, current: currentVersion)

    private var isManualOnly: Bool {
        if case .manualOnly = updateEligibility { return true }
        return false
    }

    /// A release build, or a development build that the user can replace with a release.
    private var updatesAvailable: Bool {
        switch updateEligibility {
        case .eligible, .manualOnly: true
        case nil, .notConfigured, .developmentBuild, .unsupportedLocation: false
        }
    }

    private var inputMethodRunning: Bool { SystemProcessControl().isRunning(bundleID: Locations.inputMethodBundleID) }

    /// Reads the shared state. The running input method does the checking, downloading and
    /// installing; this app only does it itself when the input method is not running.
    func refreshUpdates() async {
        if updateEligibility == nil {
            updateEligibility = Self.embeddingBundle == nil && UpdateConfiguration.isConfigured && isDistributionBuild
                ? .unsupportedLocation(Bundle.main.bundleURL.path) : await updater.eligibility()
        }
        updateState = UpdateState.load(paths)
        guard updatesAvailable, !inputMethodRunning, !updateChecking else { return }
        updateChecking = true
        defer { updateChecking = false }
        await updater.check(force: false)
        updateState = await updater.downloadIfNeeded()
    }

    private func observeUpdates() {
        guard !observingUpdates else { return }
        observingUpdates = true
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init(UpdateNotifications.changed), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateState = UpdateState.load(self.paths)
                // The state (a failure included) says more than an earlier notice.
                self.updateNotice = nil
                if let asked = self.checkAsked {
                    if let result = UpdateCheckResult(self.updateState, asked: asked) { self.finishCheck(.result(result)) }
                } else {
                    self.updateChecking = false
                }
                self.installIfWanted()
            }
        }
        center.addObserver(forName: .init(UpdateNotifications.installed), object: nil, queue: .main) { [weak self] note in
            let version = note.userInfo?["version"] as? String
            MainActor.assumeIsolated { self?.inputMethodUpdated(to: version) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.compareWithInstalledVersion()
                self?.refreshPhrases()
                self?.activationRevision += 1
            }
        }
    }

    /// The files this app runs from were replaced: reopen at once when nothing is being
    /// edited or deployed, otherwise say so and let the user choose the moment.
    private func inputMethodUpdated(to version: String?) {
        updateState = UpdateState.load(paths)
        // A development build was replaced by a release, possibly of the same version.
        guard let version, version != currentVersion.string || isManualOnly else { return }
        Task {
            // The answer to the check is out of date, and an open sheet keeps the app from quitting.
            if updatePrompt != nil {
                updatePrompt = nil
                try? await Task.sleep(for: .milliseconds(600))
            }
            let editing = NSApp.windows.contains { $0.attachedSheet != nil }
            if !hasPendingChanges, !actions.isBusy, !editing, !isTransferring {
                await reopenSettings()
            } else {
                reopenForVersion = version
            }
        }
    }

    /// Files are being fetched or written by this app; quitting would cut that short.
    var isTransferring: Bool {
        TranslationModelLibrary.shared.isDownloading || !packageActivity.isEmpty
            || subscriptionActivity != nil || backupActivity != nil
    }

    /// Covers an update installed while this app was not listening.
    private func compareWithInstalledVersion() {
        guard let app = Self.embeddingBundle,
              let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = info["CFBundleShortVersionString"] as? String else { return }
        let build = (info["CFBundleVersion"] as? String).flatMap { Int($0) }
        if currentVersion < AppVersion(version, build: build) { reopenForVersion = version }
        // The same version, but this development build's files are a release now.
        else if isManualOnly, SecCodeSignatureEvaluator.isDeveloperIDSigned(app) { reopenForVersion = version }
    }

    /// Quits and comes back as the version now on disk.
    func reopenSettings() async {
        guard await updater.relaunch(pid: getpid(), target: Bundle.main.bundleURL, background: false) else {
            updateNotice = "无法自动重新打开，请手动退出后再打开设置"
            reopenFailed = true
            return
        }
        NSApp.terminate(nil)
    }

    /// The user's "check for updates". Whatever comes of it is said in an alert.
    func checkForUpdates() async {
        guard updatesAvailable, !updateChecking else { return }
        updateNotice = nil
        updateChecking = true
        let asked = Date()
        checkAsked = asked
        if inputMethodRunning {
            DistributedNotificationCenter.default().postNotificationName(
                .init(UpdateNotifications.check), object: nil, userInfo: nil, deliverImmediately: true)
            // The input method answers through the shared state; stop waiting after a while.
            try? await Task.sleep(for: .seconds(20))
            guard checkAsked == asked else { return }
            updateState = UpdateState.load(paths)
            finishCheck(UpdateCheckResult(updateState, asked: asked).map(UpdatePrompt.result) ?? .noAnswer)
            return
        }
        updateState = await updater.check(force: true)
        finishCheck(UpdateCheckResult(updateState, asked: asked).map(UpdatePrompt.result) ?? .noAnswer)
        updateState = await updater.downloadIfNeeded(userRequested: true)
        installIfWanted()
    }

    private func finishCheck(_ prompt: UpdatePrompt) {
        checkAsked = nil
        updateChecking = false
        updatePrompt = prompt
    }

    func dismissUpdatePrompt() { updatePrompt = nil }

    /// "Update now" in the alert; the download may still be running.
    func installWhenReady() {
        installWanted = Date()
        updateState = UpdateState.load(paths)
        installIfWanted()
    }

    private func installIfWanted() {
        guard let wanted = installWanted else { return }
        if let failure = UpdateCheckResult.failure(in: updateState, since: wanted) {
            installWanted = nil
            updatePrompt = .result(.failed(failure))
        } else if updateState.phase == .ready {
            installWanted = nil
            Task { await installUpdate() }
        } else if updateState.phase != .downloading {
            installWanted = nil
        }
    }

    func setAutoUpdate(_ on: Bool) {
        Task { updateState = await updater.setAutomaticUpdates(on) }
    }

    /// Installs the staged update now. While the input method runs it is the one that
    /// installs, as soon as nothing typed would be lost.
    func installUpdate() async {
        guard updatesAvailable, updateState.phase == .ready else { return }
        if inputMethodRunning {
            DistributedNotificationCenter.default().postNotificationName(
                .init(UpdateNotifications.install), object: nil, userInfo: nil, deliverImmediately: true)
            updateNotice = "已请求安装；若正在输入，稍后自动安装"
            return
        }
        updateNotice = "正在安装…"
        let outcome = await updater.installIfReady(idle: .notAnInputMethod, userRequested: true)
        updateState = UpdateState.load(paths)
        switch outcome {
        case .installed:
            updateNotice = nil
            await reopenSettings()
        case let .failed(failure): updateNotice = failure.statusLine
        case .deferred, .notReady: updateNotice = nil
        }
    }
}
