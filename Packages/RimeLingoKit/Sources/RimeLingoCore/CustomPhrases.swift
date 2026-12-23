public import Foundation

/// `custom_phrase.txt`: a plain table of `text<TAB>code[<TAB>weight]` used by
/// `table_translator@custom_phrase`. Comment/header lines are preserved on save.
public struct CustomPhrases: Sendable, Equatable {
    public struct Phrase: Sendable, Hashable, Identifiable {
        public var id = UUID()
        public var text: String
        public var code: String
        public var weight: Int?

        public init(text: String, code: String, weight: Int? = nil) {
            self.text = text
            self.code = code
            self.weight = weight
        }

        public static func == (lhs: Phrase, rhs: Phrase) -> Bool {
            lhs.text == rhs.text && lhs.code == rhs.code && lhs.weight == rhs.weight
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(text); hasher.combine(code); hasher.combine(weight)
        }

        /// Anything librime can read back: non-empty text and code without tabs or line
        /// breaks. Codes may contain spaces (e.g. `img 1`), which librime accepts.
        public var isValid: Bool {
            !text.isEmpty && !code.trimmingCharacters(in: .whitespaces).isEmpty
                && !text.contains("\t") && !text.contains("\n") && !code.contains("\t") && !code.contains("\n")
        }
    }

    public var header: [String]
    public var phrases: [Phrase]
    /// Non-comment lines that could not be parsed. Kept verbatim so saving never loses
    /// anything the user wrote.
    public var unparsed: [String] = []

    public static let defaultHeader = [
        "# Rime table",
        "# coding: utf-8",
        "#@/db_name\tcustom_phrase.txt",
        "#@/db_type\ttabledb",
        "#",
        "# 自定义短语 — managed by RimeLingo Settings; hand edits are kept.",
        "# 格式：词条<Tab>编码<Tab>权重（可选）",
        "#",
        "# 此行之后不能写注释"
    ]

    public init(header: [String] = CustomPhrases.defaultHeader, phrases: [Phrase] = []) {
        self.header = header
        self.phrases = phrases
    }

    public init(parsing text: String) {
        var header: [String] = []
        var phrases: [Phrase] = []
        var unparsed: [String] = []
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("#") {
                if phrases.isEmpty && unparsed.isEmpty { header.append(line) }
                continue
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let columns = line.components(separatedBy: "\t")
            guard columns.count >= 2, !columns[0].isEmpty, !columns[1].isEmpty,
                  columns.count == 2 || Int(columns[2].trimmingCharacters(in: .whitespaces)) != nil || columns[2].isEmpty
            else {
                unparsed.append(line)
                continue
            }
            let weight = columns.count > 2 ? Int(columns[2].trimmingCharacters(in: .whitespaces)) : nil
            phrases.append(Phrase(text: columns[0], code: columns[1], weight: weight))
        }
        self.init(header: header.isEmpty ? Self.defaultHeader : header, phrases: phrases)
        self.unparsed = unparsed
    }

    public static func load(from url: URL) -> CustomPhrases {
        (try? read(from: url)) ?? CustomPhrases()
    }

    /// The table in `url`; an empty one when there is no file. Throws when the file is there and
    /// cannot be read, so that an editor never saves an empty table over it.
    public static func read(from url: URL) throws -> CustomPhrases {
        guard FileManager.default.fileExists(atPath: url.path) else { return CustomPhrases() }
        guard let text = PhraseFile.text(in: try Data(contentsOf: url)) else {
            throw CocoaError(.fileReadUnknownStringEncoding, userInfo: [NSURLErrorKey: url])
        }
        return CustomPhrases(parsing: text)
    }

    public var serialized: String {
        var lines = header
        for phrase in phrases where phrase.isValid {
            lines.append([phrase.text, phrase.code] .joined(separator: "\t") + (phrase.weight.map { "\t\($0)" } ?? ""))
        }
        lines.append(contentsOf: unparsed)
        return lines.joined(separator: "\n") + "\n"
    }

    public func save(to url: URL) throws {
        try serialized.write(to: url, atomically: true, encoding: .utf8)
    }

    /// A code as it is typed: half-width, lower case, nothing around it.
    public static func normalizedCode(_ code: String) -> String {
        (code.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? code)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Adds a phrase unless the same text/code pair already exists. Returns whether added.
    @discardableResult
    public mutating func add(_ phrase: Phrase) -> Bool {
        guard phrase.isValid, !phrases.contains(where: { $0.text == phrase.text && $0.code == phrase.code }) else { return false }
        phrases.append(phrase)
        return true
    }

    /// Removes the exact text/code pair. Returns whether something was removed.
    @discardableResult
    public mutating func remove(text: String, code: String) -> Bool {
        let before = phrases.count
        phrases.removeAll { $0.text == text && $0.code == code }
        return phrases.count != before
    }
}

/// Editing a table other programs write too: what is on disk now is read again, and only the
/// user's change is applied to it.
extension CustomPhrases {
    /// A table just read, its phrases keeping the ids they had in `previous`, so that a change
    /// aimed at a phrase on screen still finds it. One whose priority was changed meanwhile is
    /// the same phrase.
    public func keepingIDs(of previous: CustomPhrases) -> CustomPhrases {
        var result = self
        var matched = Set<Int>()
        var taken = Set<Phrase.ID>()
        func match(_ key: (Phrase) -> String) {
            var ids: [String: [Phrase.ID]] = [:]
            for phrase in previous.phrases where !taken.contains(phrase.id) { ids[key(phrase), default: []].append(phrase.id) }
            for index in result.phrases.indices where !matched.contains(index) {
                let name = key(result.phrases[index])
                guard let id = ids[name]?.first else { continue }
                ids[name]?.removeFirst()
                result.phrases[index].id = id
                matched.insert(index)
                taken.insert(id)
            }
        }
        match { "\($0.text)\t\($0.code)\t\($0.weight.map(String.init) ?? "")" }
        match { "\($0.text)\t\($0.code)" }
        return result
    }

    /// The phrases here that `earlier` did not have, for taking an import back with
    /// `remove(text:code:)`.
    public func added(since earlier: CustomPhrases) -> [Phrase] {
        let known = Set(earlier.phrases.map { "\($0.text)\t\($0.code)" })
        return phrases.filter { !known.contains("\($0.text)\t\($0.code)") }
    }

    public enum EditOutcome: Sendable, Equatable {
        case saved
        /// The text or the code is empty, or has more than one line.
        case invalid
        /// Another phrase has this text and code.
        case duplicate
        /// The phrase is not in the table any more.
        case gone
    }

    /// Changes the phrase with `id` as it is now: what `body` does not touch keeps its newest
    /// value. Nothing changes unless the outcome is `saved`.
    public mutating func edit(_ id: Phrase.ID, _ body: (inout Phrase) -> Void) -> EditOutcome {
        guard let index = phrases.firstIndex(where: { $0.id == id }) else { return .gone }
        let old = phrases[index]
        var new = old
        body(&new)
        guard new.isValid else { return .invalid }
        // A change of the priority alone is taken also in a table that already has a pair twice.
        if new.text != old.text || new.code != old.code,
           phrases.contains(where: { $0.id != id && $0.text == new.text && $0.code == new.code }) { return .duplicate }
        phrases[index] = new
        return .saved
    }

    /// A phrase that was deleted, and where it stood.
    public struct Removed: Sendable, Equatable {
        public var index: Int
        public var phrase: Phrase
    }

    /// Deletes the phrases with `ids` and returns them, for `restore`.
    public mutating func remove(ids: Set<Phrase.ID>) -> [Removed] {
        let removed = phrases.enumerated().filter { ids.contains($0.element.id) }
            .map { Removed(index: $0.offset, phrase: $0.element) }
        phrases.removeAll { ids.contains($0.id) }
        return removed
    }

    /// Puts deleted phrases back where they stood; one that is there again is left as it is.
    public mutating func restore(_ removed: [Removed]) {
        let present = Set(phrases.map { "\($0.text)\t\($0.code)" })
        for item in removed where !present.contains("\(item.phrase.text)\t\(item.phrase.code)") {
            phrases.insert(item.phrase, at: min(item.index, phrases.count))
        }
    }
}
