import Foundation

/// RimeLingo's own names, which no scheme's dictionary lists. Each main dictionary the enabled
/// schemes type with gets a librime dictionary pack (`translator/packs`), so the names are
/// ordinary words there: they join sentences and are learned like any other word.
///
/// A pack shares the syllables of its dictionary, hence one pack per dictionary, spelled the
/// way that dictionary spells the characters (万象 writes tones, 雾凇 does not) and weighted
/// on that dictionary's scale.
///
/// Typed by their initials (`ly`, `lysrf`) the names are words like any other too, but `ly`
/// is also 利用, 旅游 and hundreds more, and a new word comes far down that list. A candidate
/// filter brings the name onto the first page there, behind the words people type most.
public struct BuiltInWords: Sendable {
    public struct Word: Sendable, Equatable {
        public let text: String
        /// Toneless pinyin, one syllable per character.
        public let syllables: [String]
        /// The first letter of each syllable, as people shorten a word they type often.
        public var initials: String { syllables.map { String($0.prefix(1)) }.joined() }
    }

    /// One row of a pack: a word as one dictionary holds it.
    struct Entry: Sendable, Equatable, Codable {
        var text: String
        var code: String
        var weight: Double
    }

    public static let words = [
        Word(text: "灵译", syllables: ["ling", "yi"]),
        Word(text: "灵译输入法", syllables: ["ling", "yi", "shu", "ru", "fa"])
    ]

    static let packPrefix = "rimelingo_words_"
    static let mountKey = "translator/packs/+"
    /// The candidate filter that brings a name onto the first page, the file it is read from
    /// (shipped in the shared data directory) and the keys it listens for, per scheme.
    static let shortcutFilter = "lua_filter@*rimelingo_names"
    static let shortcutScript = "lua/rimelingo_names.lua"
    static let shortcutFilterKey = "engine/filters/+"
    static let shortcutNamesKey = "rimelingo_names"

    public let paths: RimeLingoPaths

    public init(paths: RimeLingoPaths) {
        self.paths = paths
    }

    /// The pack of `dictionary`. librime builds every table into one flat directory, so the
    /// name must not collide with a dictionary's own.
    static func packName(for dictionary: String) -> String { packPrefix + dictionary }

    /// A pack source RimeLingo writes into the user directory and rewrites before each deploy.
    static func isPackFile(_ name: String) -> Bool { name.hasPrefix(packPrefix) && name.hasSuffix(".dict.yaml") }

    // MARK: - Deploy

    /// Called before every deploy: writes the pack of each main dictionary the enabled schemes
    /// type with, and lists it in those schemes. The dictionaries are read again only after
    /// their files changed. Returns whether anything was written.
    @discardableResult
    public func ensurePacks() throws -> Bool {
        let fm = FileManager.default
        let layers = ConfigLayers(paths: paths)
        let schemas = SubscriptionManager(paths: paths).mountSchemas()
        var dictionaryOf: [String: String] = [:]
        for schema in schemas { dictionaryOf[schema] = mainDictionary(of: schema, layers: layers) }

        let stored = readCache()
        var cache = stored
        var entriesOf: [String: [Entry]] = [:]
        for dictionary in Set(dictionaryOf.values) {
            let files = sourceFiles(of: dictionary)
            let signature = signature(of: files)
            if let known = cache[dictionary], known.signature == signature {
                entriesOf[dictionary] = known.entries
            } else {
                let entries = Self.entries(for: Self.words, in: files, columns: Self.columns(of: files.first))
                entriesOf[dictionary] = entries
                cache[dictionary] = Cached(signature: signature, entries: entries)
            }
        }
        var changed = false
        let kept = cache.filter { entriesOf[$0.key] != nil }
        if kept != stored {
            try fm.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
            try JSONEncoder().encode(CacheFile(version: Self.cacheVersion, dictionaries: kept)).write(to: cacheURL, options: .atomic)
        }

        // Packs: one per dictionary that can spell at least one of the words.
        var packs = Set<String>()
        for (dictionary, entries) in entriesOf where !entries.isEmpty {
            let name = Self.packName(for: dictionary)
            packs.insert(name)
            let url = paths.userDataDir.appendingPathComponent(name + ".dict.yaml")
            let contents = Self.packSource(name: name, dictionary: dictionary, entries: entries)
            if (try? String(contentsOf: url, encoding: .utf8)) != contents {
                try contents.write(to: url, atomically: true, encoding: .utf8)
                changed = true
            }
        }
        for name in (try? fm.contentsOfDirectory(atPath: paths.userDataDir.path)) ?? [] where Self.isPackFile(name) {
            let pack = String(name.dropLast(".dict.yaml".count))
            guard !packs.contains(pack) else { continue }
            try? fm.removeItem(at: paths.userDataDir.appendingPathComponent(name))
            try? fm.removeItem(at: paths.stagingDir.appendingPathComponent(pack + ".table.bin"))
            changed = true
        }

        // Mounts: each scheme lists the pack of its dictionary, and no other pack of ours. A
        // scheme typed in full pinyin also gets the names' initials; a double pinyin layout
        // reads those keys as syllables of its own.
        let hasScript = locate(Self.shortcutScript) != nil
        let filter = ConfigValue.string(Self.shortcutFilter)
        for schema in schemas {
            let pack = dictionaryOf[schema].map(Self.packName(for:)).flatMap { packs.contains($0) ? $0 : nil }
            let listed = layers.generatedValue(.schema(schema), keypath: Self.mountKey)?.listValue ?? []
            let wanted = listed.filter { !($0.stringValue ?? "").hasPrefix(Self.packPrefix) } + (pack.map { [ConfigValue.string($0)] } ?? [])

            let shortcuts: [ConfigValue.Entry] = pack == nil || !hasScript || DoublePinyin.layout(forSchema: schema) != nil ? []
                : Self.words.map { .init($0.initials, .string($0.text)) }
            let names = layers.generatedValue(.schema(schema), keypath: Self.shortcutNamesKey)
            let wantedNames: ConfigValue? = shortcuts.isEmpty ? nil : .map(shortcuts)
            let filters = layers.generatedValue(.schema(schema), keypath: Self.shortcutFilterKey)?.listValue ?? []
            let wantedFilters = filters.filter { $0 != filter } + (shortcuts.isEmpty ? [] : [filter])

            guard wanted != listed || wantedNames != names || wantedFilters != filters else { continue }
            try layers.updateGenerated(.schema(schema)) { patch in
                patch.removeAll { [Self.mountKey, Self.shortcutNamesKey, Self.shortcutFilterKey].contains($0.key) }
                if !wanted.isEmpty { patch.append(.init(Self.mountKey, .list(wanted))) }
                if let wantedNames { patch.append(.init(Self.shortcutNamesKey, wantedNames)) }
                if !wantedFilters.isEmpty { patch.append(.init(Self.shortcutFilterKey, .list(wantedFilters))) }
            }
            changed = true
        }
        return changed
    }

    /// The dictionary a scheme's main `script_translator` reads, with the user's patches
    /// applied. Nil for schemes that type another way (tables, shapes) or cannot be read.
    func mainDictionary(of schema: String, layers: ConfigLayers) -> String? {
        guard let url = locate("\(schema).schema.yaml"), let document = try? ConfigValue.load(contentsOf: url) else { return nil }
        let patch = (try? layers.composedPatch(.schema(schema))) ?? []
        func setting(_ keypath: String) -> ConfigValue? {
            patch.last { $0.key == keypath || $0.key == keypath + "/=" }?.value ?? document.value(at: keypath)
        }
        guard setting("engine/translators")?.listValue?.contains("script_translator") == true,
              let name = setting("translator/dictionary")?.stringValue, !name.isEmpty,
              name.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_.-".unicodeScalars.contains($0)) })
        else { return nil }
        return name
    }

    /// The user's copy of a file shadows the shipped one, as in librime.
    private func locate(_ name: String) -> URL? {
        [paths.userDataDir, paths.sharedDataDir].compactMap { $0?.appendingPathComponent(name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// `<dictionary>.dict.yaml` and the tables it imports: what librime compiles into one table.
    func sourceFiles(of dictionary: String) -> [URL] {
        guard let root = locate("\(dictionary).dict.yaml") else { return [] }
        let imports = (SquirrelImporter.dictionaryHeader(root)?["import_tables"]?.listValue ?? []).compactMap(\.stringValue)
        return [root] + imports.compactMap { locate("\($0).dict.yaml") }
    }

    // MARK: - Cache

    struct Cached: Codable, Equatable {
        var signature: String
        var entries: [Entry]
    }

    private struct CacheFile: Codable {
        var version: Int
        var dictionaries: [String: Cached]
    }

    /// Raise when `entries(for:in:columns:)` or `words` change, so that every pack is worked out again.
    static let cacheVersion = 1

    var cacheURL: URL { paths.rimelingoDir.appendingPathComponent("words.json") }

    private func readCache() -> [String: Cached] {
        guard let data = try? Data(contentsOf: cacheURL), let file = try? JSONDecoder().decode(CacheFile.self, from: data),
              file.version == Self.cacheVersion else { return [:] }
        return file.dictionaries
    }

    /// Changes when a source file is replaced; reading tens of megabytes to hash them would
    /// cost more than the scan it saves. Files are named from their data directory, which
    /// keeps the home folder's name out of the cache.
    func signature(of files: [URL]) -> String {
        files.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let user = paths.userDataDir.path + "/"
            let name = url.path.hasPrefix(user) ? "user/" + url.path.dropFirst(user.count)
                : "shared/" + url.path.dropFirst((paths.sharedDataDir?.path ?? "").count + 1)
            return "\(name)|\(values?.fileSize ?? -1)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "\n")
    }

    // MARK: - Pack contents

    static func packSource(name: String, dictionary: String, entries: [Entry]) -> String {
        var lines = [
            "# RimeLingo's own names, for the dictionary \(dictionary). Written by RimeLingo before",
            "# every deploy: changes made here are lost.",
            "---", "name: \(name)", "version: \"\(cacheVersion)\"", "sort: by_weight", "use_preset_vocabulary: false", "..."
        ]
        for entry in entries { lines.append("\(entry.text)\t\(entry.code)\t\(String(format: "%.10g", entry.weight))") }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Where a dictionary keeps the text, the code and the weight of a row.
    struct Columns: Equatable {
        var text = 0
        var code = 1
        var weight: Int? = 2
    }

    static func columns(of root: URL?) -> Columns {
        guard let root, let declared = SquirrelImporter.dictionaryHeader(root)?["columns"]?.listValue?.compactMap(\.stringValue),
              let text = declared.firstIndex(of: "text"), let code = declared.firstIndex(of: "code") else { return Columns() }
        return Columns(text: text, code: code, weight: declared.firstIndex(of: "weight"))
    }

    /// `words` as the dictionary made of `files` can hold them. A word is left out when the
    /// dictionary does not spell one of its characters that way (another language, shapes),
    /// or lists the word already.
    static func entries(for words: [Word], in files: [URL], columns: Columns) -> [Entry] {
        // 1. How the dictionary spells each character: its heaviest reading that sounds as asked.
        var asked: [String: Set<String>] = [:]
        for word in words {
            for (character, syllable) in zip(word.text, word.syllables) { asked[String(character), default: []].insert(syllable) }
        }
        let characters = asked.keys.map { (text: $0, bytes: Array($0.utf8)) }
        var readings: [String: [String: (code: String, weight: Double?)]] = [:]
        for file in files {
            rows(of: file) { row in
                guard let text = row.field(columns.text), let character = characters.first(where: { text.elementsEqual($0.bytes) })?.text,
                      let code = row.string(columns.code) else { return }
                let syllable = toneless(code)
                guard asked[character]?.contains(syllable) == true else { return }
                let weight = row.number(columns.weight)
                if let known = readings[character]?[syllable], (known.weight ?? -.infinity) >= (weight ?? -.infinity) { return }
                readings[character, default: [:]][syllable] = (code, weight)
            }
            // A character's readings sit together: the file that answered the last one is enough.
            if asked.allSatisfy({ character, syllables in syllables.allSatisfy { readings[character]?[$0] != nil } }) { break }
        }
        struct Spelled {
            var word: Word
            var code: String
            var characterWeights: [Double]
        }
        let spelled: [Spelled] = words.compactMap { word in
            var codes: [String] = [], weights: [Double] = []
            for (character, syllable) in zip(word.text, word.syllables) {
                guard let reading = readings[String(character)]?[syllable] else { return nil }
                codes.append(reading.code)
                if let weight = reading.weight { weights.append(weight) }
            }
            return codes.isEmpty ? nil : Spelled(word: word, code: codes.joined(separator: " "), characterWeights: weights)
        }
        guard !spelled.isEmpty else { return [] }

        // 2. The words typed with the same keys, tones aside, and their weights.
        let sounds = spelled.map { $0.word.syllables.joined(separator: " ") }
        var homophones = [[String: Double]](repeating: [:], count: spelled.count)
        var listed = Set<Int>()
        let initials = Set(sounds.compactMap(\.utf8.first))
        for file in files {
            rows(of: file) { row in
                // Most rows are dismissed by their first byte: a tone mark changes it only when the
                // syllable begins with the vowel that carries it (ān), and then it is not ASCII.
                guard let code = row.field(columns.code), code[0] >= 0x80 || initials.contains(code[0]) else { return }
                let syllables = code.reduce(1) { $1 == 0x20 ? $0 + 1 : $0 }
                var decoded: String?
                for (index, sound) in sounds.enumerated()
                where (code[0] >= 0x80 || sound.utf8.first == code[0]) && spelled[index].word.syllables.count == syllables {
                    if decoded == nil { decoded = toneless(String(decoding: code, as: UTF8.self)) }
                    guard decoded == sound, let text = row.string(columns.text) else { continue }
                    if text == spelled[index].word.text {
                        listed.insert(index)
                    } else if let weight = row.number(columns.weight), weight > (homophones[index][text] ?? 0) {
                        homophones[index][text] = weight
                    }
                }
            }
        }
        return spelled.enumerated().compactMap { index, item in
            guard !listed.contains(index) else { return nil }
            return Entry(text: item.word.text, code: item.code,
                         weight: weight(among: Array(homophones[index].values), characters: item.characterWeights))
        }
    }

    /// The weight that puts a word third among those typed with the same keys: on the first
    /// page, below the two the dictionary ranks highest. With no such word, the weight of its
    /// rarest character keeps it on the dictionary's scale, which decides whether a sentence
    /// takes the word or splits it.
    static func weight(among homophones: [Double], characters: [Double]) -> Double {
        let ranked = homophones.filter { $0 > 0 }.sorted(by: >)
        switch ranked.count {
        case 0: return characters.filter { $0 > 0 }.min() ?? 1
        case 1, 2: return ranked[ranked.count - 1] / 2
        default: return (ranked[1] * ranked[2]).squareRoot()
        }
    }

    /// A dictionary's syllable as RimeLingo's list writes it: no tone mark, no tone digit,
    /// nothing after `;` (auxiliary codes), and ü as v.
    static func toneless(_ code: String) -> String {
        var result = String.UnicodeScalarView()
        var skipping = false
        for scalar in code.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.value {
            case 0x20: skipping = false; result.append(scalar)
            case _ where skipping: continue
            case 0x3B: skipping = true
            case 0x0308 where result.last == "u": result.removeLast(); result.append("v")
            case 0x0300...0x036F, 0x30...0x39: continue
            default: result.append(scalar)
            }
        }
        return String(result)
    }

    // MARK: - Reading dictionary sources

    /// One entry row, as bytes of the mapped file. A dictionary has millions of rows and a
    /// handful matter, so a field is located only when it is asked for and nothing is decoded
    /// before a row is known to be wanted.
    struct Row {
        fileprivate let base: UnsafeRawPointer
        fileprivate var start = 0
        fileprivate var end = 0

        func field(_ index: Int?) -> UnsafeRawBufferPointer? {
            guard var remaining = index, remaining >= 0 else { return nil }
            var from = start
            while true {
                let tab = memchr(base + from, 0x09, end - from).map { base.distance(to: UnsafeRawPointer($0)) } ?? end
                if remaining == 0 { return tab > from ? UnsafeRawBufferPointer(start: base + from, count: tab - from) : nil }
                guard tab < end else { return nil }
                remaining -= 1
                from = tab + 1
            }
        }

        func string(_ index: Int?) -> String? {
            field(index).map { String(decoding: $0, as: UTF8.self) }
        }

        func number(_ index: Int?) -> Double? {
            string(index).flatMap(Double.init)
        }
    }

    /// Calls `body` with every entry row of a dictionary source, the way librime reads one:
    /// the YAML header, comments and empty lines are skipped.
    static func rows(of url: URL, _ body: (Row) -> Void) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var row = Row(base: base)
            var inHeader = false
            var start = 0
            let count = bytes.count
            while start < count {
                let newline = memchr(base + start, 0x0A, count - start).map { base.distance(to: UnsafeRawPointer($0)) } ?? count
                var end = newline
                if end > start, base.load(fromByteOffset: end - 1, as: UInt8.self) == 0x0D { end -= 1 }
                let first = end > start ? base.load(fromByteOffset: start, as: UInt8.self) : 0x23
                let from = start
                start = newline + 1
                if end - from == 3, first == 0x2D || first == 0x2E {
                    let line = UnsafeRawBufferPointer(start: base + from, count: 3)
                    if line.elementsEqual("---".utf8) { inHeader = true; continue }
                    if line.elementsEqual("...".utf8) { inHeader = false; continue }
                }
                guard !inHeader, first != 0x23 else { continue }
                row.start = from
                row.end = end
                body(row)
            }
        }
    }
}
