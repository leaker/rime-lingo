public import Foundation

/// What the first-run guide will write.
public struct SetupChoices: Codable, Equatable, Sendable {
    public var schema = "rime_ice"
    public var pageSize = 7
    public var layout = "linear"
    public var traditional = false
    public var aiActions = false
    public var stats = false
    public var samplePhrases = true
    public var importSquirrel = false
    /// The user clicked a scheme card: then it wins over the scheme an import brings.
    public var pickedSchema = false
    /// The same for the pickers of 「候选词怎么显示」.
    public var pickedPageSize = false
    public var pickedLayout = false
    /// A backup was restored in this run: the scheme list is that install's and stays whole.
    public var restoredBackup = false
    /// This run put its choice in place of the shipped scheme list. Going back and choosing
    /// another scheme replaces it again.
    public var replacedShippedList = false

    public init() {}

    /// The scheme to make the main one, nil to leave what is (or what the import brings).
    public func schemaToWrite(initial: SetupChoices) -> String? {
        if importSquirrel { return pickedSchema ? schema : nil }
        return schema != initial.schema ? schema : nil
    }

    /// The scheme list to write when the guide applies, nil to leave it as it is.
    ///
    /// `shippedList`: this is the guide's first run and the list is still the one RimeLingo
    /// ships, which nobody chose. Only the scheme of the guide stays enabled then; the others
    /// are enabled on 输入方案. In every other case the pick moves to the front and all that
    /// is enabled stays.
    /// `inUse`: the scheme librime remembers as chosen last.
    /// `importPending`: an import from Squirrel was wanted and has not come through.
    public func schemesToWrite(initial: SetupChoices, enabled: [String], shippedList: Bool,
                               inUse: String? = nil, importPending: Bool = false) -> [String]? {
        let picked = schemaToWrite(initial: initial)
        guard shippedList, !restoredBackup else {
            return picked.map { main in [main] + enabled.filter { $0 != main } }
        }
        // The scheme was to come with the import: a list written here would stay in front
        // of the one a later try brings.
        guard let main = picked ?? (importPending ? nil : schema) else { return nil }
        var list = [main]
        // Switched to by hand in the scheme menu since the install: it is typed with.
        if let inUse, inUse != main, inUse != enabled.first, enabled.contains(inUse) { list.append(inUse) }
        return list == enabled ? nil : list
    }

    /// The page size to set, nil to leave it. With an import on, what was picked in the
    /// guide is written even when it equals what was in effect before the import.
    public func pageSizeToWrite(initial: SetupChoices) -> Int? {
        if importSquirrel { return pickedPageSize ? pageSize : nil }
        return pageSize != initial.pageSize ? pageSize : nil
    }

    public func layoutToWrite(initial: SetupChoices) -> String? {
        if importSquirrel { return pickedLayout ? layout : nil }
        return layout != initial.layout ? layout : nil
    }

    /// The choices of a guide left earlier, on top of the configuration as it is now:
    /// what the user had picked stays, everything left alone follows the current settings.
    public static func resumed(saved: SetupChoices, savedInitial: SetupChoices, current: SetupChoices) -> SetupChoices {
        var result = current
        func keep<Value: Equatable>(_ key: WritableKeyPath<SetupChoices, Value>) {
            if saved[keyPath: key] != savedInitial[keyPath: key] { result[keyPath: key] = saved[keyPath: key] }
        }
        keep(\.schema)
        keep(\.pageSize)
        keep(\.layout)
        keep(\.traditional)
        keep(\.aiActions)
        keep(\.stats)
        keep(\.samplePhrases)
        keep(\.importSquirrel)
        keep(\.pickedSchema)
        keep(\.pickedPageSize)
        keep(\.pickedLayout)
        keep(\.restoredBackup)
        keep(\.replacedShippedList)
        return result
    }
}

/// How things were before the guide was run again, so leaving it changes nothing.
public struct GuideUndo: Codable, Equatable, Sendable {
    public var schemas: [String]
    /// Nil: the user had not set it, the default applied.
    public var pageSize: Int?
    public var layout: String?
    public var traditional: Bool
    public var aiActions: Bool
    public var stats: Bool
    /// Apps the guide gave options to; they had none before.
    public var addedApps: [String] = []
    /// What this run brought in that leaving does not take back.
    public var importedSquirrel = false
    public var restoredBackup = false

    /// What the guide's way out does not undo; nil when it undoes everything it changed.
    public var kept: String? {
        var parts: [String] = []
        if restoredBackup { parts.append("刚才从备份恢复的内容不会撤销。") }
        if importedSquirrel { parts.append("从鼠须管导入的内容不会撤销，其中可能包括方案和候选词显示方式。") }
        return parts.isEmpty ? nil : parts.joined()
    }

    public var explanation: String {
        "引导里改过的方案、候选词显示、简繁、智能功能和应用中英文设置会改回原样。" + (kept ?? "")
    }

    public init(schemas: [String], pageSize: Int?, layout: String?, traditional: Bool, aiActions: Bool, stats: Bool) {
        self.schemas = schemas
        self.pageSize = pageSize
        self.layout = layout
        self.traditional = traditional
        self.aiActions = aiActions
        self.stats = stats
    }
}

/// Where the guide is, kept until it ends: closing the window or an update reopening the
/// app resumes it there.
public struct GuideProgress: Codable, Equatable, Sendable {
    public var step: Int
    public var choices: SetupChoices
    public var initial: SetupChoices
    /// Set when the guide is being run again.
    public var undo: GuideUndo?

    public init(step: Int, choices: SetupChoices, initial: SetupChoices, undo: GuideUndo?) {
        self.step = step
        self.choices = choices
        self.initial = initial
        self.undo = undo
    }

    private static let key = "onboarding.progress"

    public static func load(_ defaults: UserDefaults = .standard) -> GuideProgress? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(GuideProgress.self, from: $0) }
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    public static func clear(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
}

/// One "type this code" task of the guide's practice step.
public struct PracticePhrase: Equatable, Sendable {
    public var code: String
    /// Any of these finishes the task; the first is the one named.
    public var texts: [String]
    /// False when the user already has phrases under this code: theirs are practised.
    public var isSample: Bool

    public init(code: String, sample: String, in table: CustomPhrases) {
        let own = table.phrases.filter { $0.code == code && $0.text != sample }.map(\.text)
        let hasSample = table.phrases.contains { $0.code == code && $0.text == sample }
        self.code = code
        isSample = hasSample || own.isEmpty
        texts = isSample ? [sample] : own
    }

    public func isDone(by typed: String) -> Bool { texts.contains(where: typed.contains) }
}
