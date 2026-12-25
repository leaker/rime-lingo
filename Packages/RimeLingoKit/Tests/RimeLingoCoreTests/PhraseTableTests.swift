import Foundation
@testable import RimeLingoCore
import Testing

struct PhraseTableTests {
    let paths: RimeLingoPaths

    init() throws {
        paths = RimeLingoPaths(userDataDir: FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-phrases-\(UUID().uuidString)"))
        try FileManager.default.createDirectory(at: paths.stagingDir, withIntermediateDirectories: true)
        try "schema_list:\n  - schema: rime_ice\n  - schema: double_pinyin_flypy\n".write(to: paths.builtConfig("default"), atomically: true, encoding: .utf8)
        try "custom_phrase:\n  user_dict: custom_phrase\n".write(to: paths.builtConfig("rime_ice.schema"), atomically: true, encoding: .utf8)
        try "custom_phrase:\n  user_dict: custom_phrase_double\n".write(to: paths.builtConfig("double_pinyin_flypy.schema"), atomically: true, encoding: .utf8)
    }

    @Test func discoversTablesPerSchema() {
        let tables = SettingsStore(paths: paths).phraseTables()
        #expect(tables.map(\.name) == ["custom_phrase", "custom_phrase_double"])
        #expect(tables[1].schemas == ["double_pinyin_flypy"])
    }

    @Test func importMergesWithoutDuplicatesAndBacksUp() throws {
        let store = SettingsStore(paths: paths)
        let table = store.phraseTables()[1]
        try "# Rime table\n罗磊\tll\n".write(to: store.phraseTableURL(table), atomically: true, encoding: .utf8)
        let source = paths.userDataDir.appendingPathComponent("incoming.txt")
        try "# Rime table\n罗磊\tll\nRimeLingo\trimelingo\t9\nbad\thas\ttab\textra\n".write(to: source, atomically: true, encoding: .utf8)
        let result = try store.importPhrases(from: source, into: table)
        // Skipped: the one already there and the line that is no phrase.
        #expect(result == PhraseMergeResult(added: 1, skipped: 2, duplicates: 1))
        #expect(CustomPhrases.load(from: store.phraseTableURL(table)).phrases.map(\.text) == ["罗磊", "RimeLingo"])
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: paths.rimelingoDir.appendingPathComponent("backup").path)) ?? []
        #expect(backups.contains { $0.hasSuffix("custom_phrase_double.txt") })
    }

    @Test func readsSogouPhrasesAndPlainWords() {
        let file = PhraseFile(parsing: """
        ; 自定义短语说明
        yx,1=me@example.com
        yx,2=work@example.com
        dz,1=第一行
        第二行
        第三行
        qm,1=此致敬礼
        """)
        #expect(file.phrases.map(\.text) == ["me@example.com", "work@example.com", "此致敬礼"])
        #expect(file.phrases[0].weight! > file.phrases[1].weight!)
        #expect(file.skipped == 1)

        let words = PhraseFile(parsing: "罗磊\n???\n灵译\tly\n", code: { $0 == "罗磊" ? "luolei" : nil })
        #expect(words.phrases.map(\.code) == ["luolei", "ly"])
        #expect(words.skipped == 1)
    }

    @Test func aWordTooLongForACodeIsCountedApart() {
        let file = PhraseFile(parsing: String(repeating: "长", count: 41) + "\n???\n", code: { _ in nil })
        #expect(file.skipped == 2)
        #expect(file.tooLong == 1)
    }

    /// A phrase whose text starts on the next line takes nothing with it, and other kinds of
    /// line may follow Sogou's.
    @Test func aSogouPhraseOfSeveralLinesCostsOnlyItself() {
        let file = PhraseFile(parsing: "yx,1=a@b.c\ndz,1=\n第一行\n第二行\n灵译\tly\nqm,1=敬礼\n")
        #expect(file.phrases.map(\.text) == ["a@b.c", "灵译", "敬礼"])
        #expect(file.skipped == 1)
    }

    /// The scheme typed with decides, also right after it was chosen and before it is built.
    @Test func thePrimarySchemeDecidesTheTable() throws {
        let store = SettingsStore(paths: paths)
        #expect(store.primaryPhraseTable().name == "custom_phrase")
        try FileManager.default.removeItem(at: paths.builtConfig("double_pinyin_flypy.schema"))
        try "custom_phrase:\n  user_dict: custom_phrase_double\n"
            .write(to: paths.userDataDir.appendingPathComponent("double_pinyin_flypy.schema.yaml"), atomically: true, encoding: .utf8)
        try store.setEnabledSchemas(["double_pinyin_flypy", "rime_ice"])
        #expect(store.primaryPhraseTable().name == "custom_phrase_double")
        // The quick menu shows the phrases of the scheme the field is typing with.
        #expect(store.phraseTable(forSchema: "rime_ice").name == "custom_phrase")
        #expect(store.phraseTable(forSchema: "double_pinyin_flypy").name == "custom_phrase_double")
        #expect(store.phraseTable(forSchema: "not_enabled").name == "custom_phrase_double")
        #expect(store.phraseTable(forSchema: nil).name == "custom_phrase_double")
    }

    @Test func aFileThatCannotBeReadIsToldFromATableThatCannot() throws {
        let store = SettingsStore(paths: paths), table = store.phraseTables()[0]
        #expect(throws: PhraseImportError.self) { try store.importPhrases(from: paths.userDataDir.appendingPathComponent("none.txt"), into: table) }
        let source = paths.userDataDir.appendingPathComponent("incoming.txt")
        try "灵译\tly\n".write(to: source, atomically: true, encoding: .utf8)
        try Data([0xFF, 0xFE, 0x00, 0xD8, 0x41]).write(to: store.phraseTableURL(table))
        #expect { try store.importPhrases(from: source, into: table) } throws: { !($0 is PhraseImportError) }
    }

    @Test func readsTheEncodingsOfExports() throws {
        let line = "灵译输入法\tly\n"
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        for data in [Data(line.utf8), Data([0xEF, 0xBB, 0xBF]) + Data(line.utf8), line.data(using: .utf16)!, line.data(using: gb18030)!] {
            #expect(PhraseFile.text(in: data) == line)
        }
    }

    /// An editor that took an unreadable table for an empty one would save over it.
    @Test func aTableThatCannotBeReadIsNotAnEmptyOne() throws {
        let url = paths.userDataDir.appendingPathComponent("custom_phrase.txt")
        #expect(try CustomPhrases.read(from: url).phrases.isEmpty)
        try Data([0xFF, 0xFE, 0x00, 0xD8, 0x41]).write(to: url)
        #expect(throws: (any Error).self) { try CustomPhrases.read(from: url) }
        try FileManager.default.removeItem(at: url)
        try "灵译\tly\n".data(using: .utf16)!.write(to: url)
        #expect(try CustomPhrases.read(from: url).phrases.map(\.text) == ["灵译"])
    }

    @Test func codesAreTypedCodes() {
        #expect(CustomPhrases.normalizedCode(" ＬＹ1 \n") == "ly1")
    }

    @Test func aChangeGoesOntoWhatIsOnDiskNow() {
        let shown = CustomPhrases(parsing: "甲\ta\n乙\tb\t3\n")
        // Another program raised 乙 and added 丙.
        var current = CustomPhrases(parsing: "丙\tc\n甲\ta\n乙\tb\t9\n").keepingIDs(of: shown)
        #expect(current.phrases[1].id == shown.phrases[0].id && current.phrases[2].id == shown.phrases[1].id)
        #expect(current.phrases[0].id != shown.phrases[0].id && current.phrases[0].id != shown.phrases[1].id)
        let removed = current.remove(ids: [shown.phrases[0].id])
        #expect(current.phrases.map(\.text) == ["丙", "乙"] && current.phrases[1].weight == 9)

        // Undoing keeps what was added since, and adds nothing twice.
        var later = CustomPhrases(parsing: "丙\tc\n乙\tb\t9\n丁\td\n")
        later.restore(removed)
        #expect(later.phrases.map(\.text) == ["丙", "甲", "乙", "丁"])
        later.restore(removed)
        #expect(later.phrases.count == 4)
    }

    @Test func codesAWordAsTheSchemeReadingTheTableTypesIt() {
        func table(_ schemas: [String]) -> PhraseTable { PhraseTable(name: "custom_phrase", schemas: schemas) }
        #expect(table(["rime_ice"]).code(for: "智能") == "zhineng")
        #expect(table(["double_pinyin_mspy", "double_pinyin_abc"]).code(for: "智能") == "ving")
        #expect(table(["rime_frost_double_pinyin_mspy"]).code(for: "智能") == "ving")
        #expect(table(["rime_ice", "double_pinyin_abc"]).code(for: "智能") == "zhineng")
        #expect(table([]).code(for: "智能") == "zhineng")
    }

    /// A word pinned under either spelling, or by a version that did not know the layout, is found again.
    @Test func knowsEveryCodePinningMayHaveGiven() {
        func table(_ schemas: [String]) -> PhraseTable { PhraseTable(name: "custom_phrase", schemas: schemas) }
        #expect(table(["double_pinyin_flypy"]).codes(for: "需要") == ["xuyc", "xvyc"])
        #expect(table(["double_pinyin_flypy"]).pinCodes(for: "需要") == ["xuyc", "xvyc", "xuyao"])
        #expect(table(["double_pinyin_mspy"]).pinCodes(for: "智能") == ["ving", "zhineng"])
        #expect(table(["rime_ice"]).pinCodes(for: "需要") == ["xuyao"])
    }

    /// 小鹤 codes written with "v" by earlier versions are still the word's pinyin, not an abbreviation.
    @Test func recodesEitherSpellingOfADoublePinyinCode() {
        let target = PhraseTable(name: "custom_phrase", schemas: ["rime_ice"])
        #expect(target.adopting(.init(text: "需要", code: "xvyc")) == .init(text: "需要", code: "xuyao"))
        #expect(target.adopting(.init(text: "安全", code: "ojqr")) == .init(text: "安全", code: "anquan"))
        #expect(target.adopting(.init(text: "需要", code: "xy")) == .init(text: "需要", code: "xy"))
    }

    /// What 「复制过来」 takes over from the other tables.
    @Test func offersTheOtherTablesPhrasesCodedForTheSchemeReadingThisOne() throws {
        let store = SettingsStore(paths: paths)
        defer { try? FileManager.default.removeItem(at: paths.userDataDir) }
        try CustomPhrases(phrases: [
            .init(text: "智能", code: "zhineng", weight: 9), .init(text: "北京市朝阳区", code: "dz"),
            .init(text: "a@example.com", code: "yx"), .init(text: "智能", code: "ving")
        ]).save(to: paths.userDataDir.appendingPathComponent("custom_phrase.txt"))
        let target = PhraseTable(name: "custom_phrase_double", schemas: ["double_pinyin_abc"])
        #expect(store.phrasesElsewhere(for: target) == [
            .init(text: "智能", code: "aing", weight: 9), .init(text: "北京市朝阳区", code: "dz"),
            .init(text: "a@example.com", code: "yx")
        ])
        #expect(store.phrasesElsewhere(for: PhraseTable(name: "custom_phrase", schemas: ["rime_ice"])).isEmpty)
    }
}

@Suite struct PhraseSkipReasonTests {
    @Test func countsEachReasonSeparately() {
        let result = PhraseMergeResult(added: 1, skipped: 10, tooLong: 2, duplicates: 3, multiline: 4)
        #expect(result.skippedDetail == "3 条重复，4 条是多行短语，2 条超过 40 个字，1 条看不懂")
        #expect(PhraseMergeResult(added: 1, skipped: 0).skippedDetail.isEmpty)
    }

    @Test func aMultiLineSogouPhraseIsCountedAsSuch() {
        #expect(PhraseFile(parsing: "dz,1=\nline one\nline two").multiline == 1)
    }

    @Test func aSchemeThatIsNotPinyinGetsNoPinyinCode() {
        let shape = PhraseTable(name: "custom_phrase", schemas: ["wubi86", "rime_ice"])
        #expect(!shape.takesPinyinCodes)
        #expect(shape.code(for: "测试") == nil)
        let written = CustomPhrases.Phrase(text: "测试", code: "ceshi")
        #expect(shape.adopting(written) == written)
        for schema in ["rime_ice", "double_pinyin_flypy"] {
            #expect(PhraseTable(name: "custom_phrase", schemas: [schema]).code(for: "测试") != nil)
        }
    }
}

struct PhraseImportUndoTests {
    @Test func whatAnImportAddedCanBeToldApart() {
        let before = CustomPhrases(phrases: [.init(text: "a", code: "aa", weight: 1)])
        var after = before
        after.merge(CustomPhrases(phrases: [.init(text: "a", code: "aa"), .init(text: "a", code: "ab"), .init(text: "b", code: "bb")]))
        let added = after.added(since: before)
        #expect(added.map(\.code) == ["ab", "bb"])
        for phrase in added { after.remove(text: phrase.text, code: phrase.code) }
        #expect(after.phrases == before.phrases)
    }
}

struct PhraseEditTests {
    @Test func anEditThatCannotBeTakenSaysWhy() {
        var table = CustomPhrases(phrases: [.init(text: "a", code: "aa"), .init(text: "b", code: "bb"), .init(text: "b", code: "bb", weight: 2)])
        let first = table.phrases[0].id, twice = table.phrases[1].id
        let before = table.phrases
        #expect(table.edit(first) { $0.text = "b"; $0.code = "bb" } == .duplicate)
        #expect(table.edit(first) { $0.code = "" } == .invalid)
        #expect(table.edit(UUID()) { $0.code = "x" } == .gone)
        #expect(table.phrases == before)
        #expect(table.edit(twice) { $0.weight = 5 } == .saved)
        #expect(table.edit(first) { $0.code = "ab" } == .saved)
        #expect(table.phrases.map(\.code) == ["ab", "bb", "bb"])
    }
}
