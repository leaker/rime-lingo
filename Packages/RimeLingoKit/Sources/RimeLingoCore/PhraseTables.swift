public import Foundation

/// A phrase table (`table_translator@custom_phrase` user_dict) and the schemas using it.
public struct PhraseTable: Sendable, Hashable, Identifiable {
    /// File name without extension, e.g. `custom_phrase_double`.
    public let name: String
    public let schemas: [String]
    public var id: String { name }
    public var fileName: String { "\(name).txt" }

    public init(name: String, schemas: [String]) {
        self.name = name
        self.schemas = schemas
    }

    /// The double pinyin layout of the first scheme reading the table; nil for full pinyin.
    public var layout: DoublePinyin? { schemas.first.flatMap(DoublePinyin.layout(forSchema:)) }

    /// Whether a code can be worked out from the pinyin of a word: not for a table of a
    /// shape-based or other scheme (五笔, 仓颉…), whose codes only the user knows.
    public var takesPinyinCodes: Bool { schemas.first.map(SubscriptionManager.canMount) ?? true }

    /// The code a word gets here, as that scheme types it.
    public func code(for word: String) -> String? { codes(for: word).first }

    /// Every code that types the word here, the usual one first: a double pinyin scheme takes
    /// more than one spelling for some syllables ("ju" and "jv" in 小鹤).
    public func codes(for word: String) -> [String] {
        guard takesPinyinCodes, let pinyin = VocabularyParser.pinyin(for: word) else { return [] }
        let codes = layout?.codes(forPinyin: pinyin) ?? []
        return codes.isEmpty ? [pinyin.replacingOccurrences(of: " ", with: "")] : codes
    }

    /// The codes pinning may have given the word here: each spelling the scheme takes, and the
    /// full pinyin that versions up to 0.2.16 wrote into the table of a layout they did not know.
    public func pinCodes(for word: String) -> Set<String> {
        guard let pinyin = VocabularyParser.pinyin(for: word) else { return [] }
        return Set(codes(for: word) + [pinyin.replacingOccurrences(of: " ", with: "")])
    }

    /// A phrase from another table as it is typed here. A code that spells the Chinese text's
    /// pinyin, in full or in a double pinyin layout, is written over; any other code is one the
    /// user chose (`dz` for an address) and is typed the same everywhere, so it stays.
    public func adopting(_ phrase: CustomPhrases.Phrase) -> CustomPhrases.Phrase {
        guard phrase.text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }),
              let pinyin = VocabularyParser.pinyin(for: phrase.text), let code = code(for: phrase.text) else { return phrase }
        let spellings = [pinyin.replacingOccurrences(of: " ", with: "")] + DoublePinyin.allCases.flatMap { $0.codes(forPinyin: pinyin) }
        guard spellings.contains(phrase.code) else { return phrase }
        return .init(text: phrase.text, code: code, weight: phrase.weight)
    }
}

public struct PhraseMergeResult: Sendable, Equatable {
    public var added: Int
    public var skipped: Int
    /// Those of the skipped that were words without a code, too long to be given one.
    public var tooLong = 0
    /// Those of the skipped that the table already had.
    public var duplicates = 0
    /// Those of the skipped that were phrases of several lines.
    public var multiline = 0

    public init(added: Int, skipped: Int, tooLong: Int = 0, duplicates: Int = 0, multiline: Int = 0) {
        self.added = added
        self.skipped = skipped
        self.tooLong = tooLong
        self.duplicates = duplicates
        self.multiline = multiline
    }

    /// How many were skipped for each reason; empty when none was.
    public var skippedDetail: String {
        let unreadable = skipped - duplicates - multiline - tooLong
        return [
            duplicates > 0 ? "\(duplicates) 条重复" : nil,
            multiline > 0 ? "\(multiline) 条是多行短语" : nil,
            tooLong > 0 ? "\(tooLong) 条超过 \(PhraseFile.maxWordLength) 个字" : nil,
            unreadable > 0 ? "\(unreadable) 条看不懂" : nil
        ].compactMap { $0 }.joined(separator: "，")
    }
}

extension CustomPhrases {
    /// Adds every valid phrase from `other` that is not already present.
    @discardableResult
    public mutating func merge(_ other: CustomPhrases) -> PhraseMergeResult {
        var result = PhraseMergeResult(added: 0, skipped: 0)
        var existing = Set(phrases.map { "\($0.text)\t\($0.code)" })
        for phrase in other.phrases {
            let key = "\(phrase.text)\t\(phrase.code)"
            if phrase.isValid, existing.insert(key).inserted {
                phrases.append(Phrase(text: phrase.text, code: phrase.code, weight: phrase.weight))
                result.added += 1
            } else {
                result.skipped += 1
                if phrase.isValid { result.duplicates += 1 }
            }
        }
        return result
    }

    /// True for Rime text tables (custom_phrase-style files).
    public static func looksLikeTable(_ url: URL) -> Bool {
        guard url.pathExtension == "txt", let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 512)) ?? Data(), as: UTF8.self)
        return head.contains("# Rime table") || head.contains("db_type\ttabledb")
    }
}

/// The file chosen for importing could not be read; anything else thrown is about the table.
public enum PhraseImportError: Error { case unreadableFile }

extension SettingsStore {
    /// Phrase tables used by the enabled schemas (from each schema's
    /// `custom_phrase/user_dict`), plus any table file already in the user directory.
    public func phraseTables() -> [PhraseTable] {
        var bySchema: [String: [String]] = [:]
        for schema in pendingSchemas() {
            bySchema[phraseTableName(schema), default: []].append(schema)
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: paths.userDataDir.path)) ?? []
        for file in files where file.hasPrefix("custom_phrase") && file.hasSuffix(".txt") {
            let name = String(file.dropLast(4))
            if bySchema[name] == nil { bySchema[name] = [] }
        }
        if bySchema.isEmpty { bySchema["custom_phrase"] = [] }
        return bySchema.keys.sorted().map { PhraseTable(name: $0, schemas: bySchema[$0]!) }
    }

    /// The table the scheme being typed with reads (双拼 schemes use custom_phrase_double).
    public func primaryPhraseTable() -> PhraseTable {
        let tables = phraseTables(), primary = pendingSchemas().first
        return tables.first { table in primary.map(table.schemas.contains) ?? false }
            ?? tables.first { !$0.schemas.isEmpty } ?? PhraseTable(name: "custom_phrase", schemas: [])
    }

    /// The table `schema` reads; the primary scheme's when it is not an enabled one.
    public func phraseTable(forSchema schema: String?) -> PhraseTable {
        phraseTables().first { table in schema.map(table.schemas.contains) ?? false } ?? primaryPhraseTable()
    }

    /// A scheme just enabled is not built yet: its own file says which table it reads.
    private func phraseTableName(_ schema: String) -> String {
        let source = [paths.userDataDir, paths.sharedDataDir].compactMap { $0?.appendingPathComponent("\(schema).schema.yaml") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        let config = built(.schema(schema)) ?? source.flatMap { try? ConfigValue.load(contentsOf: $0) }
        return config?.value(at: "custom_phrase/user_dict")?.stringValue ?? "custom_phrase"
    }

    public func phraseTableURL(_ table: PhraseTable) -> URL {
        paths.userDataDir.appendingPathComponent(table.fileName)
    }

    /// The phrases of every other table, each once, as they are typed in `table`.
    public func phrasesElsewhere(for table: PhraseTable) -> [CustomPhrases.Phrase] {
        var found = CustomPhrases()
        for other in phraseTables() where other.name != table.name {
            let phrases = CustomPhrases.load(from: phraseTableURL(other)).phrases
            found.merge(CustomPhrases(phrases: phrases.map(table.adopting)))
        }
        return found.phrases
    }

    /// Merges phrases from `source` into `table`, backing the table up first. `code` gives a
    /// word that comes without a code the one it is typed with.
    @discardableResult
    public func importPhrases(
        from source: URL, into table: PhraseTable, code: (String) -> String? = { _ in nil }
    ) throws -> PhraseMergeResult {
        let destination = phraseTableURL(table)
        var current = try CustomPhrases.read(from: destination)
        guard let data = try? Data(contentsOf: source), let text = PhraseFile.text(in: data) else {
            throw PhraseImportError.unreadableFile
        }
        let file = PhraseFile(parsing: text, code: code)
        var result = current.merge(CustomPhrases(phrases: file.phrases))
        result.skipped += file.skipped
        result.tooLong = file.tooLong
        result.multiline = file.multiline
        guard result.added > 0 else { return result }
        if FileManager.default.fileExists(atPath: destination.path) {
            let backup = paths.rimelingoDir.appendingPathComponent("backup/phrases-\(Int(Date().timeIntervalSince1970))-\(table.fileName)")
            try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: destination, to: backup)
        }
        try current.save(to: destination)
        return result
    }
}
