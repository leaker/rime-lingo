import Foundation
import RimeKit
@testable import RimeLingoCore
import Testing

struct BuiltInWordsTests {
    let root: URL
    let paths: RimeLingoPaths
    var shared: URL { paths.sharedDataDir! }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-words-\(UUID().uuidString)")
        paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("user"), sharedDataDir: root.appendingPathComponent("shared"))
        try FileManager.default.createDirectory(at: shared.appendingPathComponent("parts"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: paths.userDataDir, withIntermediateDirectories: true)
    }

    private func write(_ text: String, _ name: String, user: Bool = false) throws {
        try text.write(to: (user ? paths.userDataDir : shared).appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    private func schema(_ id: String, dictionary: String, translator: String = "script_translator") -> String {
        """
        schema: {schema_id: \(id), name: 测试, version: '1'}
        engine:
          processors: [speller, selector, express_editor]
          segmentors: [abc_segmentor, fallback_segmentor]
          translators: [punct_translator, \(translator)]
        speller: {alphabet: abcdefghijklmnopqrstuvwxyz, delimiter: " '"}
        translator: {dictionary: \(dictionary), enable_user_dict: true}
        """
    }

    static let characters = "灵\tling\t878814\n译\tyi\t60762\n输\tshu\t180207\n入\tru\t1472056\n法\tfa\t2798486\n"
    static let homophones = "另一\tling yi\t430485\n灵异\tling yi\t33860\n另议\tling yi\t21830\n零一\tling yi\t2222\n# 凌一\tling yi\t0\n"

    /// A dictionary laid out as 雾凇's: a root that only imports, characters in one table, words in another.
    private func writePlainDictionary(_ name: String = "plain", words: String = BuiltInWordsTests.homophones) throws {
        try write("---\nname: \(name)\nversion: '1'\nimport_tables:\n  - parts/characters  # 字表\n  - parts/words\n...\n", "\(name).dict.yaml")
        try write("---\nname: characters\nversion: '1'\n...\n" + Self.characters, "parts/characters.dict.yaml")
        try write("---\nname: words\nversion: '1'\n...\n" + words + "输入法\tshu ru fa\t121505\n", "parts/words.dict.yaml")
    }

    private func entries(of dictionary: String) -> [BuiltInWords.Entry] {
        let words = BuiltInWords(paths: paths)
        let files = words.sourceFiles(of: dictionary)
        return BuiltInWords.entries(for: BuiltInWords.words, in: files, columns: BuiltInWords.columns(of: files.first))
    }

    private func pack(_ dictionary: String) -> String? {
        try? String(contentsOf: paths.userDataDir.appendingPathComponent("rimelingo_words_\(dictionary).dict.yaml"), encoding: .utf8)
    }

    @Test func tonelessDropsTonesDigitsAndAuxiliaryCodes() {
        #expect(BuiltInWords.toneless("líng") == "ling")
        #expect(BuiltInWords.toneless("lìng yī") == "ling yi")
        #expect(BuiltInWords.toneless("lǜ") == "lv")
        #expect(BuiltInWords.toneless("nü3") == "nv")
        #expect(BuiltInWords.toneless("LING2 yi4") == "ling yi")
        #expect(BuiltInWords.toneless("líng;ab yì;cd") == "ling yi")
        #expect(BuiltInWords.toneless("ling") == "ling")
    }

    @Test func weightPutsAWordThirdAmongThoseTypedTheSame() {
        let third = BuiltInWords.weight(among: [2222, 430485, 21830, 33860], characters: [5])
        #expect(third < 33860 && third > 21830)
        #expect(BuiltInWords.weight(among: [100, 40], characters: []) == 20)
        #expect(BuiltInWords.weight(among: [100], characters: []) == 50)
        // Nothing typed the same way: the rarest character keeps the word on the dictionary's scale.
        #expect(BuiltInWords.weight(among: [], characters: [9, 4, 0]) == 4)
        #expect(BuiltInWords.weight(among: [0], characters: []) == 1)
    }

    @Test func wordsAreSpelledAndWeightedAsTheDictionaryDoes() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writePlainDictionary()
        let entries = entries(of: "plain")
        #expect(entries.map(\.text) == ["灵译", "灵译输入法"])
        #expect(entries.map(\.code) == ["ling yi", "ling yi shu ru fa"])
        #expect(entries[0].weight < 33860 && entries[0].weight > 21830)
        #expect(entries[1].weight == 60762)
    }

    /// 万象 writes tones: the pack must use its syllables, while the words typed with the same
    /// keys are every tone of them.
    @Test func aTonedDictionaryGetsTonedCodes() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("---\nname: toned\nversion: 'LTS'\nsort: by_weight\nimport_tables:\n  - parts/zi\n  - parts/ci\n...\n", "toned.dict.yaml")
        try write("---\nname: zi\n...\n法\tfà\t3\n法\tfǎ\t50285\n法\tfá\t2\n灵\tlíng\t2723\n入\trù\t62868\n输\tshū\t4904\n译\tyì\t903\n", "parts/zi.dict.yaml")
        try write("---\nname: ci\n...\n另一\tlìng yī\t14121\n灵异\tlíng yì\t1441\n零一\tlíng yī\t800\n领衣\tlǐng yī\t10\n临沂\tlín yí\t9999\n", "parts/ci.dict.yaml")
        let entries = entries(of: "toned")
        #expect(entries.map(\.code) == ["líng yì", "líng yì shū rù fǎ"])
        #expect(abs(entries[0].weight - (1441.0 * 800).squareRoot()) < 0.001)
        #expect(entries[1].weight == 903)
    }

    /// A syllable that begins with its vowel begins with the tone mark too.
    @Test func tonesOnTheFirstLetterStillCountAsTheSameKeys() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("---\nname: vowels\n...\n安\tān\t500\n亿\tyì\t400\n安逸\tān yì\t300\n暗义\tàn yì\t200\n按一\tàn yī\t100\n", "vowels.dict.yaml")
        let files = BuiltInWords(paths: paths).sourceFiles(of: "vowels")
        let word = BuiltInWords.Word(text: "安亿", syllables: ["an", "yi"])
        let entries = BuiltInWords.entries(for: [word], in: files, columns: BuiltInWords.Columns())
        #expect(entries.map(\.code) == ["ān yì"])
        #expect(abs((entries.first?.weight ?? 0) - (200.0 * 100).squareRoot()) < 0.001)
    }

    @Test func aWordTheDictionaryListsIsLeftOut() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writePlainDictionary(words: Self.homophones + "灵译\tling yi\t7\n")
        #expect(entries(of: "plain").map(\.text) == ["灵译输入法"])
    }

    @Test func aDictionaryThatSpellsOtherwiseGetsNothing() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("---\nname: shape\nversion: '1'\n...\n灵\tvo\t10\n译\tycf\t10\n输\tlwg\t10\n入\tty\t10\n法\tif\t10\n", "shape.dict.yaml")
        #expect(entries(of: "shape").isEmpty)
        #expect(entries(of: "missing").isEmpty)
    }

    @Test func declaredColumnsAreFollowed() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let rows = Self.characters.split(separator: "\n").map { $0.split(separator: "\t") }.map { "\($0[1])\t\($0[2])\t\($0[0])" }
        try write("---\nname: turned\nversion: '1'\ncolumns:\n  - code\n  - weight\n  - text\n...\n" + rows.joined(separator: "\r\n") + "\r\n", "turned.dict.yaml")
        let entries = entries(of: "turned")
        #expect(entries.map(\.code) == ["ling yi", "ling yi shu ru fa"])
        #expect(entries.map(\.weight) == [60762, 60762])
    }

    @Test func packsAreWrittenAndListedInTheSchemesOfTheDictionary() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writePlainDictionary()
        try write("---\nname: shape\nversion: '1'\n...\n灵\tvo\t10\n", "shape.dict.yaml")
        try write("schema_list: [{schema: full}, {schema: double}, {schema: table}, {schema: shape}, {schema: gone}]\n", "default.yaml")
        try write(schema("full", dictionary: "plain"), "full.schema.yaml")
        try write(schema("double", dictionary: "plain"), "double.schema.yaml")
        try write(schema("table", dictionary: "plain", translator: "table_translator"), "table.schema.yaml")
        try write(schema("shape", dictionary: "shape"), "shape.schema.yaml")
        let words = BuiltInWords(paths: paths)
        let layers = ConfigLayers(paths: paths)

        #expect(try words.ensurePacks())
        let source = try #require(pack("plain"))
        #expect(source.contains("\nname: rimelingo_words_plain\n"))
        #expect(source.contains("\n灵译输入法\tling yi shu ru fa\t60762\n"))
        #expect(pack("shape") == nil)
        for scheme in ["full", "double"] {
            #expect(layers.generatedValue(.schema(scheme), keypath: "translator/packs/+") == ["rimelingo_words_plain"])
            #expect(try layers.composedPatch(.schema(scheme)).contains { $0.key == "translator/packs/+" })
        }
        for scheme in ["table", "shape", "gone"] {
            #expect(!FileManager.default.fileExists(atPath: layers.shimURL(.schema(scheme)).path), "\(scheme)")
        }
        // Nothing changed: nothing is written, and the dictionary is not read again.
        #expect(try words.ensurePacks() == false)
        let cache = try String(contentsOf: words.cacheURL, encoding: .utf8)
        #expect(cache.contains("shared\\/parts\\/words.dict.yaml") && !cache.contains(root.lastPathComponent))
    }

    @Test func aPackFollowsItsDictionary() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try writePlainDictionary()
        try write("schema_list: [{schema: full}]\n", "default.yaml")
        try write(schema("full", dictionary: "plain"), "full.schema.yaml")
        let words = BuiltInWords(paths: paths)
        let layers = ConfigLayers(paths: paths)
        try words.ensurePacks()
        let first = try #require(pack("plain"))

        // The words file is replaced: one of the words is listed now, another weighs differently.
        let wordsFile = shared.appendingPathComponent("parts/words.dict.yaml")
        try write("---\nname: words\nversion: '2'\n...\n另一\tling yi\t100\n灵译输入法\tling yi shu ru fa\t5\n", "parts/words.dict.yaml")
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: wordsFile.path)
        #expect(try words.ensurePacks())
        let second = try #require(pack("plain"))
        #expect(second != first && second.contains("\n灵译\tling yi\t50\n") && !second.contains("灵译输入法"))

        // The scheme is patched to another dictionary: its pack takes over, the old one goes.
        try writePlainDictionary("mine")
        try fm.createDirectory(at: paths.stagingDir, withIntermediateDirectories: true)
        try Data().write(to: paths.stagingDir.appendingPathComponent("rimelingo_words_plain.table.bin"))
        try layers.writeImported(.schema("full"), yaml: "patch:\n  translator/dictionary: mine\n  translator/packs: [user]\n")
        #expect(try words.ensurePacks())
        #expect(pack("plain") == nil && pack("mine") != nil)
        #expect(!fm.fileExists(atPath: paths.stagingDir.appendingPathComponent("rimelingo_words_plain.table.bin").path))
        #expect(layers.generatedValue(.schema("full"), keypath: "translator/packs/+") == ["rimelingo_words_mine"])
        // The user's own pack stays in front of RimeLingo's.
        #expect(try layers.composedPatch(.schema("full")).last { $0.key == "translator/packs" }?.value == ["user", "rimelingo_words_mine"])

        // The dictionary stops spelling the words (replaced by something else): pack and mount go.
        try write("---\nname: mine\nversion: '3'\n...\n灵\tvo\t10\n", "mine.dict.yaml")
        #expect(try words.ensurePacks())
        #expect(pack("mine") == nil)
        #expect(layers.generatedValue(.schema("full"), keypath: "translator/packs/+") == nil)
        #expect(try words.ensurePacks() == false)
    }

    @Test func aPackWrittenOverIsRestoredAndOthersInTheListAreKept() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writePlainDictionary()
        try write("schema_list: [{schema: full}]\n", "default.yaml")
        try write(schema("full", dictionary: "plain"), "full.schema.yaml")
        let words = BuiltInWords(paths: paths)
        let layers = ConfigLayers(paths: paths)
        try layers.setGenerated(.schema("full"), keypath: "translator/packs/+", value: ["theirs", "rimelingo_words_old"])
        try words.ensurePacks()
        #expect(layers.generatedValue(.schema("full"), keypath: "translator/packs/+") == ["theirs", "rimelingo_words_plain"])
        let source = try #require(pack("plain"))
        try write("edited\n", "rimelingo_words_plain.dict.yaml", user: true)
        #expect(try words.ensurePacks())
        #expect(pack("plain") == source)
    }

    @Test func packsStayOutOfBackups() {
        #expect(!BackupManager.isRootFile("rimelingo_words_rime_ice.dict.yaml"))
        #expect(BackupManager.isRootFile("my_words.dict.yaml"))
    }

    /// The filter RimeLingo ships, in the repository's shared data.
    static let shortcutScript = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SharedSupport").appendingPathComponent(BuiltInWords.shortcutScript)

    @Test func theInitialsOfANameAreItsShortcut() throws {
        #expect(BuiltInWords.words.map(\.initials) == ["ly", "lysrf"])
        // The shipped filter reads the key the schemes list the shortcuts under.
        #expect(try String(contentsOf: Self.shortcutScript, encoding: .utf8).contains("get_map(\"\(BuiltInWords.shortcutNamesKey)\")"))
        #expect(BuiltInWords.shortcutFilter == "lua_filter@*" + Self.shortcutScript.deletingPathExtension().lastPathComponent)
    }

    @Test func shortcutsAreListedInFullPinyinSchemesThatHaveThePack() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try writePlainDictionary()
        try write("---\nname: shape\nversion: '1'\n...\n灵\tvo\t10\n", "shape.dict.yaml")
        let schemes = ["full", "double_pinyin_flypy", "rime_frost_double_pinyin", "shape"]
        try write("schema_list: [\(schemes.map { "{schema: \($0)}" }.joined(separator: ", "))]\n", "default.yaml")
        for scheme in schemes { try write(schema(scheme, dictionary: scheme == "shape" ? "shape" : "plain"), "\(scheme).schema.yaml") }
        let words = BuiltInWords(paths: paths)
        let layers = ConfigLayers(paths: paths)
        func names(_ scheme: String) -> ConfigValue? { layers.generatedValue(.schema(scheme), keypath: "rimelingo_names") }
        func filters(_ scheme: String) -> ConfigValue? { layers.generatedValue(.schema(scheme), keypath: "engine/filters/+") }

        // A shared directory without the filter (an older one): the packs alone.
        try words.ensurePacks()
        #expect(names("full") == nil && filters("full") == nil)
        #expect(layers.generatedValue(.schema("full"), keypath: "translator/packs/+") == ["rimelingo_words_plain"])

        try FileManager.default.createDirectory(at: shared.appendingPathComponent("lua"), withIntermediateDirectories: true)
        try write("return {}\n", BuiltInWords.shortcutScript)
        #expect(try words.ensurePacks())
        #expect(names("full") == .map([.init("ly", "灵译"), .init("lysrf", "灵译输入法")]))
        #expect(filters("full") == ["lua_filter@*rimelingo_names"])
        #expect(try layers.composedPatch(.schema("full")).contains { $0.key == "engine/filters/+" })
        // A double pinyin layout reads those keys as its own syllables; a shape scheme has no pack.
        for scheme in schemes.dropFirst() {
            #expect(names(scheme) == nil && filters(scheme) == nil, "\(scheme)")
        }
        #expect(layers.generatedValue(.schema("double_pinyin_flypy"), keypath: "translator/packs/+") == ["rimelingo_words_plain"])
        #expect(try words.ensurePacks() == false)

        // Filters listed by others stay, ours comes once and last.
        try layers.setGenerated(.schema("full"), keypath: "engine/filters/+", value: ["lua_filter@*rimelingo_names", "lua_filter@*theirs"])
        #expect(try words.ensurePacks())
        #expect(filters("full") == ["lua_filter@*theirs", "lua_filter@*rimelingo_names"])

        // The dictionary stops spelling the names: pack, shortcuts and filter go, theirs stays.
        try write("---\nname: plain\nversion: '3'\n...\n灵\tvo\t10\n", "plain.dict.yaml")
        #expect(try words.ensurePacks())
        #expect(names("full") == nil && filters("full") == ["lua_filter@*theirs"])
        #expect(layers.generatedValue(.schema("full"), keypath: "translator/packs/+") == nil)
        #expect(try words.ensurePacks() == false)
    }
}

/// The pack against a real librime deploy: the names are ordinary words of the dictionary.
@MainActor
@Suite(.serialized)
struct BuiltInWordsEngineTests {
    @Test func theNamesAreTypedJoinSentencesAndAreLearned() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("rimelingo-words-engine-\(UUID().uuidString)")
        let paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("user"), sharedDataDir: root.appendingPathComponent("shared"))
        let shared = paths.sharedDataDir!
        let engine = RimeEngine.shared
        defer { engine.finalize(); try? fm.removeItem(at: root) }
        for dir in [shared, paths.userDataDir] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        try "schema_list: [{schema: words_test}]\nmenu: {page_size: 5}\n".write(to: shared.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        try """
        schema: {schema_id: words_test, name: 测试, version: '1'}
        engine:
          processors: [speller, selector, express_editor]
          segmentors: [abc_segmentor, fallback_segmentor]
          translators: [script_translator]
        speller: {alphabet: abcdefghijklmnopqrstuvwxyz, delimiter: " '"}
        translator: {dictionary: words_test, enable_user_dict: true}
        """.write(to: shared.appendingPathComponent("words_test.schema.yaml"), atomically: true, encoding: .utf8)
        try ("---\nname: words_test\nversion: '1'\nsort: by_weight\n...\n" + BuiltInWordsTests.characters + BuiltInWordsTests.homophones
            + "输入法\tshu ru fa\t121505\n我\two\t5000000\n用\tyong\t900000\n我用\two yong\t40000\n")
            .write(to: shared.appendingPathComponent("words_test.dict.yaml"), atomically: true, encoding: .utf8)

        engine.initialize(RimeTraits(sharedDataDir: shared, userDataDir: paths.userDataDir, minLogLevel: 2))
        try ConfigLayers(paths: paths).prepareForDeploy()
        engine.deployAndWait()
        #expect(fm.fileExists(atPath: paths.stagingDir.appendingPathComponent("rimelingo_words_words_test.table.bin").path))

        let session = try engine.createSession()
        #expect(session.selectSchema("words_test"))
        func candidates(_ keys: String) -> [String] {
            session.clearComposition()
            session.simulate(keySequence: keys)
            return session.context().candidates.map(\.text)
        }
        #expect(candidates("lingyi").prefix(4) == ["另一", "灵异", "灵译", "另议"])
        #expect(candidates("lingyishurufa").first == "灵译输入法")
        #expect(candidates("woyonglingyishurufa").first == "我用灵译输入法")

        // Picked once, the name is learned like any word of the dictionary.
        let index = try #require(candidates("lingyi").firstIndex(of: "灵译"))
        #expect(session.selectCandidate(onCurrentPage: index))
        #expect(session.consumeCommit() == "灵译")
        #expect(candidates("lingyi").first == "灵译")
    }

    /// `ly` is hundreds of words, and a new one comes far down that list: the filter brings
    /// the name to the end of the first page, and from there it is learned like the others.
    @Test(.enabled("needs librime's lua plugin: scripts/stage-plugins.sh") { await MainActor.run { RimeEngine.shared.availablePlugins.contains("lua") } })
    func typedByTheirInitialsTheNamesAreOnTheFirstPage() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("rimelingo-words-initials-\(UUID().uuidString)")
        let paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("user"), sharedDataDir: root.appendingPathComponent("shared"))
        let shared = paths.sharedDataDir!
        let engine = RimeEngine.shared
        defer { engine.finalize(); try? fm.removeItem(at: root) }
        for dir in [shared.appendingPathComponent("lua"), paths.userDataDir] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        try fm.copyItem(at: BuiltInWordsTests.shortcutScript, to: shared.appendingPathComponent(BuiltInWords.shortcutScript))
        try "schema_list: [{schema: words_test}, {schema: words_short}]\nmenu: {page_size: 5}\n"
            .write(to: shared.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        for (id, menu) in [("words_test", ""), ("words_short", "menu: {page_size: 2}\n")] {
            try ("""
            schema: {schema_id: \(id), name: 测试, version: '1'}
            engine:
              processors: [speller, selector, express_editor]
              segmentors: [abc_segmentor, fallback_segmentor]
              translators: [script_translator]
              filters: [uniquifier]
            speller:
              alphabet: abcdefghijklmnopqrstuvwxyz
              delimiter: " '"
              algebra: ['abbrev/^([a-z]).+$/$1/']
            translator: {dictionary: words_test, enable_user_dict: true}

            """ + menu).write(to: shared.appendingPathComponent("\(id).schema.yaml"), atomically: true, encoding: .utf8)
        }
        // Six words typed more often than any `ling yi`, as in a real dictionary.
        let common = "利用\tli yong\t900000\n来源\tlai yuan\t800000\n旅游\tlv you\t700000\n领域\tling yu\t600000\n留言\tliu yan\t500000\n理由\tli you\t450000\n"
        try ("---\nname: words_test\nversion: '1'\nsort: by_weight\n...\n" + BuiltInWordsTests.characters + BuiltInWordsTests.homophones
            + "输入法\tshu ru fa\t121505\n" + common)
            .write(to: shared.appendingPathComponent("words_test.dict.yaml"), atomically: true, encoding: .utf8)

        engine.initialize(RimeTraits(sharedDataDir: shared, userDataDir: paths.userDataDir, minLogLevel: 2))
        try ConfigLayers(paths: paths).prepareForDeploy()
        engine.deployAndWait()

        let session = try engine.createSession()
        func candidates(_ keys: String) -> [String] {
            session.clearComposition()
            session.simulate(keySequence: keys)
            return session.context().candidates.map(\.text)
        }
        // By weight the name is the ninth word of `ly`: it takes the last place of the first
        // page, and the word that was there opens the second.
        #expect(session.selectSchema("words_test"))
        #expect(candidates("ly") == ["利用", "来源", "旅游", "领域", "灵译"])
        #expect(candidates("ly{Page_Down}") == ["留言", "理由", "另一", "灵异", "另议"])
        #expect(candidates("lysrf").first == "灵译输入法")
        #expect(candidates("lingyi").prefix(3) == ["另一", "灵异", "灵译"])
        #expect(candidates("liyong").first == "利用")

        // A page of two: the first two places stay with the words typed most.
        #expect(session.selectSchema("words_short"))
        #expect(candidates("ly") == ["利用", "来源"])
        #expect(candidates("ly{Page_Down}") == ["灵译", "旅游"])

        // The candidate is the dictionary's own: picked, it is learned and moves up as any word
        // would (how far is the engine's business), and it is not listed a second time.
        #expect(session.selectSchema("words_test"))
        let index = try #require(candidates("ly").firstIndex(of: "灵译"))
        #expect(index == 4)
        #expect(session.selectCandidate(onCurrentPage: index))
        #expect(session.consumeCommit() == "灵译")
        #expect(try #require(candidates("ly").firstIndex(of: "灵译")) < 2)
        #expect((candidates("ly") + candidates("ly{Page_Down}")).filter { $0 == "灵译" }.count == 1)
    }
}
