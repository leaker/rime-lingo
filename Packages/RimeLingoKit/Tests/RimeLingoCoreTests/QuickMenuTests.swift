import Foundation
@testable import RimeLingoCore
import Testing

struct QuickMenuTests {
    let content = QuickMenu.Content(
        phrases: (1...12).map { ("短语\($0)", "dy\($0)") },
        symbols: .init(categories: [.init(id: "math", title: "数学", symbol: "plus", items: ["＋", "－", "×"])]),
        frequentWords: [("智能体", 9)], usageStatsEnabled: true, polishEnabled: false)

    @Test func rootIsAGridAndDigitsOpenModules() {
        var menu = QuickMenu(content: content)
        #expect(menu.page.layout == .grid && menu.page.items.map(\.title) == ["常用语", "符号", "高频词", "表情", "设置"])
        #expect(menu.page.primary?.title == "AI 处理")
        #expect(menu.handle(.digit(2)) == .show)
        #expect(menu.page.id == .symbols && menu.page.board?.items == ["＋", "－", "×"])
        _ = menu.handle(.next); _ = menu.handle(.next)
        #expect(menu.handle(.space) == .perform(.insertAndStay("×")))   // keeps the board open
        #expect(menu.handle(.confirm) == .perform(.insert("×")))
    }

    @Test func lettersPickCellsLikeTheKeyboardAndDigitsSwitchTabs() {
        let symbols = QuickMenu.Symbols(categories: [
            .init(id: "a", title: "甲", symbol: nil, items: (0..<45).map { "s\($0)" }),
            .init(id: "b", title: "乙", symbol: nil, items: ["x", "y"])
        ])
        var menu = QuickMenu(content: .init(symbols: symbols))
        _ = menu.handle(.digit(2))
        #expect(menu.page.board?.columns == 10 && menu.page.board?.visibleRows == 3)
        #expect(menu.handle(.letter("q", shifted: false)) == .perform(.insert("s0")))        // first key of the top row
        #expect(menu.handle(.letter("a", shifted: true)) == .perform(.insertAndStay("s10"))) // home row = second row; ⇧ stays open
        #expect(menu.handle(.letter("/", shifted: false)) == .perform(.insert("s29")))       // last key of the bottom row
        _ = menu.handle(.pageDown)                                                           // rows 2…4 are visible now
        #expect(menu.handle(.letter("q", shifted: false)) == .perform(.insert("s20")))
        #expect(menu.handle(.letter("/", shifted: false)) == .show)                          // no cell behind that key
        #expect(menu.handle(.digit(2)) == .show && menu.page.board?.items == ["x", "y"])
    }

    @Test func snippetCategoriesAreTabsWithThePhraseTableLast() {
        let snippets: [QuickMenu.Symbols.Category] = [
            .init(id: "1", title: "证件", symbol: nil, items: ["身份证 110101…"]),
            .init(id: "2", title: "地址", symbol: nil, items: ["北京市朝阳区…", "上海市徐汇区…"]),
            .init(id: "3", title: "空分类", symbol: nil, items: [])
        ]
        var menu = QuickMenu(content: .init(phrases: [("稍后回复", "uhhf")], snippets: snippets))
        _ = menu.handle(.digit(1))
        #expect(menu.page.board?.style == .list)
        #expect(menu.page.board?.categories.map(\.title) == ["证件", "地址", "短语"])          // empty ones dropped
        _ = menu.handle(.digit(2))
        #expect(menu.handle(.letter("s", shifted: false)) == .perform(.insert("上海市徐汇区…"))) // home-row keys pick rows
        _ = menu.handle(.digit(3))
        #expect(menu.handle(.confirm) == .perform(.insert("稍后回复")))
    }

    @Test func symbolBoardScrollsSwitchesCategoriesAndTakesClicks() {
        let many = QuickMenu.Symbols(categories: [
            .init(id: "a", title: "甲", symbol: nil, items: (0..<95).map { "a\($0)" }),
            .init(id: "b", title: "乙", symbol: nil, items: ["x", "y"]),
            .init(id: "empty", title: "空", symbol: nil, items: [])
        ])
        var menu = QuickMenu(content: .init(symbols: many))
        _ = menu.handle(.digit(2))
        #expect(menu.page.board?.categories.count == 2)                  // empty categories are dropped
        #expect(menu.page.board?.rowCount == 10 && menu.page.board?.visibleRange == 0..<30)
        for _ in 0..<3 { _ = menu.handle(.down) }                        // row 3 → view follows
        #expect(menu.page.board?.highlighted == 30 && menu.page.board?.firstRow == 1)
        _ = menu.handle(.pageDown)
        #expect(menu.page.board?.firstRow == 4)
        #expect(menu.page.board.map { $0.visibleRange.contains($0.highlighted) } == true)
        _ = menu.scrollBoard(rows: 99)
        #expect(menu.page.board?.firstRow == 7)                          // clamped to the last page
        #expect(menu.selectBoardCell(visibleIndex: 3) == .perform(.insertAndStay("a73")))
        _ = menu.handle(.tabNext)
        #expect(menu.page.board?.category == 1 && menu.page.board?.firstRow == 0)
        _ = menu.handle(.tabNext)
        #expect(menu.page.board?.category == 0)                          // wraps
        #expect(menu.selectBoardCategory(1) == .show && menu.page.board?.items == ["x", "y"])
        #expect(menu.handle(.back) == .show && menu.page.id == .root)
    }

    @Test func frequentWordsListPagesAndEscGoesBackThenCloses() {
        let words = (1...12).map { (text: "词\($0)", count: 20 - $0) }
        var menu = QuickMenu(content: .init(frequentWords: words, usageStatsEnabled: true))
        _ = menu.handle(.digit(3))
        #expect(menu.page.visibleItems.count == 9 && menu.page.pageCount == 2)
        #expect(menu.handle(.pageDown) == .show)
        #expect(menu.page.visibleItems.first?.title == "词10")
        #expect(menu.handle(.digit(2)) == .perform(.insert("词11")))
        #expect(menu.handle(.back) == .show)
        #expect(menu.page.id == .root)
        #expect(menu.handle(.back) == .close)
    }

    @Test func arrowsMoveInTwoColumnsAndConfirmSelects() {
        var menu = QuickMenu(content: content)
        #expect(menu.page.highlighted == -1)                                   // the main action is the default
        var fresh = QuickMenu(content: content)
        let opened: QuickMenu.Outcome = fresh.handle(.confirm)
        #expect(opened == QuickMenu.Outcome.show)   // opens the AI page
        _ = menu.handle(.down)      // main action → first item
        _ = menu.handle(.down)      // 0 → 2 (next row)
        _ = menu.handle(.next)      // 2 → 3
        #expect(menu.page.highlighted == 3)
        _ = menu.handle(.up); _ = menu.handle(.up)
        #expect(menu.page.highlighted == -1)                                   // back up to the main action
        _ = menu.handle(.down); _ = menu.handle(.down); _ = menu.handle(.down)
        #expect(menu.page.highlighted == 4)
        #expect(menu.handle(.confirm) == .perform(.openSettings(pane: nil)))
        #expect(menu.handle(.space) == .show && menu.page.id == .ai)          // AI off: the page still offers 简繁转换
        #expect(menu.handle(.other) == .passThrough)
    }

    @Test func aiActionsIncludeTheUsersOwn() {
        var menu = QuickMenu(content: .init(polishEnabled: true, customActions: ["更口语", "总结"]))
        #expect(menu.page.items.map(\.title) == ["常用语", "符号", "高频词", "表情", "设置"])
        #expect(menu.page.primary?.title == "AI 处理" && menu.page.primary?.detail == "")
        #expect(menu.handle(.digit(0)) == .perform(.openSettings(pane: nil)))
        // Space is the main action: the AI page.
        #expect(menu.handle(.space) == .show && menu.page.id == .ai && menu.page.layout == .list)
        #expect(menu.page.items.map(\.title) == ["翻译", "润色", "简繁转换", "更口语", "总结", "添加自定义动作…"])
        #expect(menu.handle(.digit(1)) == .perform(.text(.translate)))
        #expect(menu.handle(.digit(5)) == .perform(.text(.custom(1))))
        #expect(menu.handle(.digit(6)) == .perform(.openSettings(pane: "ai")))
        #expect(menu.handle(.back) == .show && menu.page.id == .root)
        // The hotkey opens the AI page directly; Esc returns to the root.
        menu.open(.ai)
        #expect(menu.page.id == .ai && menu.handle(.digit(2)) == .perform(.text(.polish)))
        #expect(menu.handle(.back) == .show && menu.page.id == .root)
    }

    @Test func translationIsOfferedForEveryLanguageOfTheUser() throws {
        var content = QuickMenu.Content(polishEnabled: false, customActions: ["总结"])
        let traditional = try #require(TranslationTarget(code: "zh-Hant"))
        content.languages = [traditional, .japanese]
        var menu = QuickMenu(content: content)
        menu.open(.ai)
        #expect(menu.page.items.map(\.title) == ["翻译", "润色", "简繁转换", "总结", "翻译成繁体中文", "翻译成日语", "添加自定义动作…"])
        #expect(menu.page.items[0].detail == "中文译成繁体中文，其他译成简体中文")
        #expect(menu.handle(.digit(6)) == .perform(.text(.translateInto(.japanese))))
        let simplified = try #require(TranslationTarget(code: "zh-Hans"))
        #expect(QuickMenu.defaultLanguage(in: [simplified, .japanese]) == .japanese)
        #expect(QuickMenu.defaultLanguage(in: [simplified]) == .english)
    }

    @Test func liveTranslationIsInTheMenuWhileItIsAvailable() {
        var content = QuickMenu.Content()
        #expect(QuickMenu(content: content).page.items.count == 5)
        content.liveTranslationOn = false
        content.languages = [.english]
        var menu = QuickMenu(content: content)
        #expect(menu.page.items.map(\.title) == ["常用语", "符号", "高频词", "表情", "实时翻译", "设置"])
        #expect(menu.handle(.digit(5)) == .perform(.liveTranslation(.english)))
        #expect(menu.handle(.digit(0)) == .perform(.openSettings(pane: nil)))
        content.liveTranslationOn = true
        content.activeLanguage = .english
        menu = QuickMenu(content: content)
        #expect(menu.page.items.map(\.title) == ["常用语", "符号", "高频词", "表情", "关闭翻译", "设置"])
        #expect(menu.handle(.digit(5)) == .perform(.liveTranslation(nil)))
    }

    /// With several languages the menu asks which one, shortcut or not; off stays one key.
    @Test func liveTranslationAsksForTheLanguageWhenThereAreSeveral() throws {
        let korean = try #require(TranslationTarget(code: "ko"))
        var content = QuickMenu.Content()
        content.liveTranslationOn = false
        content.languages = [.english, .japanese, korean]
        content.languageKeys = ["en": "⌃⌥⌘E", "ja": "⌃⌥⌘J", "ko": ""]
        var menu = QuickMenu(content: content)
        #expect(menu.handle(.digit(5)) == .show)
        #expect(menu.page.id == .live)
        #expect(menu.page.items.map(\.title) == ["译成英语", "译成日语", "译成韩语"])
        #expect(menu.page.items.map(\.detail) == ["⌃⌥⌘E", "⌃⌥⌘J", ""])
        #expect(menu.handle(.digit(3)) == .perform(.liveTranslation(korean)))
        #expect(menu.handle(.back) == .show)
        #expect(menu.page.id == .root)
        content.liveTranslationOn = true
        content.activeLanguage = .japanese
        menu = QuickMenu(content: content)
        #expect(menu.page.items.map(\.title) == ["常用语", "符号", "高频词", "表情", "关闭翻译", "换语言", "设置"])
        #expect((0..<7).map { menu.page.selectionKey(visibleIndex: $0) } == [1, 2, 3, 4, 5, 6, 0])
        #expect(menu.handle(.digit(5)) == .perform(.liveTranslation(nil)))
        #expect(menu.handle(.digit(6)) == .show)
        #expect(menu.page.id == .live)
        #expect(menu.page.items.map(\.detail) == ["⌃⌥⌘E", "正在使用  ⌃⌥⌘J", ""])
        #expect(menu.handle(.digit(3)) == .perform(.liveTranslation(korean)))
        // The one in use stays on: the same language is asked for again, never off.
        #expect(menu.handle(.digit(2)) == .perform(.liveTranslation(.japanese)))
    }

    @Test func anUnfinishedCustomActionIsNotOffered() {
        var features = RimeLingoFeatures()
        features.aiActions = [.init(name: "  ", prompt: "改短"), .init(name: "新动作", prompt: " \n"), .init(name: "总结", prompt: "总结一下")]
        #expect(features.runnableAIActions.map(\.name) == ["总结"])
        #expect(features.note(for: features.aiActions[0])?.hasPrefix("还没写完") == true)
        #expect(features.note(for: features.aiActions[2]) == nil)
        features.aiActions.append(.init(name: "总结", prompt: "一句话"))
        #expect(features.note(for: features.aiActions[2])?.hasPrefix("有另一个动作") == true)
    }

    @Test func aSentenceStaysLongerThanAWord() {
        #expect(ReadingTime.of("中文") == .milliseconds(900))
        #expect(ReadingTime.of("没有可处理的文字：先打一段字，或选中一段文字") > .seconds(3))
        #expect(ReadingTime.of(String(repeating: "字", count: 500)) == .milliseconds(4500))
    }

    @Test func noAIEntryWithoutTextToWorkOn() {
        var content = QuickMenu.Content(polishEnabled: true)
        content.hasActionTarget = false
        var menu = QuickMenu(content: content)
        #expect(menu.page.primary == nil && menu.page.highlighted == 0)
        #expect(menu.page.items.map(\.title) == ["常用语", "符号", "高频词", "表情", "设置"])
        #expect(menu.handle(.space) == .show && menu.page.id == .phrases)   // Space is plain confirm again
    }

    @Test func settingsUseZeroAndEmojisUseTheFourthDigit() {
        var menu = QuickMenu(content: content)
        #expect((0..<5).map { menu.page.selectionKey(visibleIndex: $0) } == [1, 2, 3, 4, 0])
        #expect(menu.handle(.digit(5)) == .show && menu.page.id == .root)
        #expect(menu.handle(.digit(4)) == .show)
        #expect(menu.page.id == .emojis)
        #expect(menu.handle(.back) == .show && menu.page.id == .root)
        #expect(menu.handle(.digit(0)) == .perform(.openSettings(pane: nil)))
        #expect(menu.select(visibleIndex: 4) == .perform(.openSettings(pane: nil)))
        menu.open(.ai)
        #expect(menu.handle(.digit(0)) == .show)
        #expect(menu.page.id == .ai)
        let tabs = (0..<10).map { QuickMenu.Symbols.Category(id: "tab\($0)", title: "分类\($0)", symbol: nil, items: ["符号\($0)"]) }
        var boardMenu = QuickMenu(content: .init(symbols: .init(categories: tabs)))
        boardMenu.open(.symbols)
        #expect(boardMenu.handle(.digit(0)) == .show)
        #expect(boardMenu.page.board?.category == 9)
    }

    @Test func frequentWordsExplainWhenStatisticsAreOff() {
        var menu = QuickMenu(content: QuickMenu.Content())
        _ = menu.handle(.digit(3))
        #expect(menu.page.items.isEmpty && menu.page.emptyMessage.contains("未开启"))
        #expect(menu.handle(.confirm) == .perform(.openSettings(pane: "stats")))
    }

    @Test func emptySnippetsLeadToTheirPage() {
        var menu = QuickMenu(content: QuickMenu.Content())
        _ = menu.handle(.digit(1))
        #expect(menu.page.title == "常用语" && menu.page.items.isEmpty)
        #expect(menu.handle(.confirm) == .perform(.openSettings(pane: "snippets")))
    }

    @Test func shippedSymbolsDecode() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("SharedSupport/rimelingo/symbols.json"))
        let symbols = try JSONDecoder().decode(QuickMenu.Symbols.self, from: data)
        #expect(symbols.categories.count == 10 && symbols.categories.allSatisfy { $0.items.count >= 30 })
    }

    @Test func emojiBoardFiltersEmptyCategoriesAndSupportsNineTabsScrollingAndRepeatedInsertion() {
        let items = (0..<45).compactMap { UnicodeScalar(0x1F600 + $0).map(String.init) }
        var categories = (0..<9).map { index in
            QuickMenu.Symbols.Category(id: "category\(index)", title: "分类\(index + 1)", symbol: nil,
                                       items: index == 0 ? items : ["🙂"])
        }
        categories.insert(.init(id: "empty", title: "空分类", symbol: nil, items: []), at: 1)
        var menu = QuickMenu(content: .init(emojis: .init(categories: categories)))
        #expect(menu.handle(.digit(4)) == .show && menu.page.id == .emojis)
        #expect(menu.page.board?.style == .grid && menu.page.board?.categories.count == 9)
        #expect(menu.page.board?.columns == 10 && menu.page.board?.visibleRows == 3)
        #expect(menu.handle(.digit(9)) == .show && menu.page.board?.category == 8)
        #expect(menu.handle(.digit(0)) == .show && menu.page.board?.category == 8)
        #expect(menu.handle(.digit(1)) == .show && menu.page.board?.category == 0)
        #expect(menu.handle(.pageDown) == .show && menu.page.board?.firstRow == 2)
        #expect(menu.handle(.letter("q", shifted: true)) == .perform(.insertAndStay(items[20])))
        #expect(menu.page.id == .emojis)
        #expect(menu.handle(.letter("w", shifted: true)) == .perform(.insertAndStay(items[21])))
        #expect(menu.handle(.confirm) == .perform(.insert(items[21])))
        #expect(menu.scrollBoard(rows: -99) == .show && menu.page.board?.firstRow == 0)
        #expect(menu.scrollBoard(rows: 99) == .show && menu.page.board?.firstRow == 2)
        #expect(menu.selectBoardCell(visibleIndex: 3) == .perform(.insertAndStay(items[23])))
        #expect(menu.handle(.tabNext) == .show && menu.page.board?.category == 1 && menu.page.board?.firstRow == 0)
        #expect(menu.handle(.tabPrevious) == .show && menu.page.board?.category == 0)
        #expect(menu.handle(.back) == .show && menu.page.id == .root)
        #expect(menu.handle(.back) == .close)
    }

    @Test func emojiSelectionPreservesVariationSelectorsJoinedSequencesAndFlags() {
        let items = ["❤️", "👨‍👩‍👧‍👦", "🇨🇳"]
        #expect(items.allSatisfy { $0.count == 1 })
        let emojis = QuickMenu.Symbols(categories: [.init(id: "sequences", title: "组合", symbol: nil, items: items)])
        var menu = QuickMenu(content: .init(emojis: emojis))
        _ = menu.handle(.digit(4))
        #expect(menu.handle(.letter("q", shifted: true)) == .perform(.insertAndStay("❤️")))
        #expect(menu.handle(.letter("w", shifted: true)) == .perform(.insertAndStay("👨‍👩‍👧‍👦")))
        #expect(menu.handle(.letter("e", shifted: false)) == .perform(.insert("🇨🇳")))
        #expect(menu.page.board?.items == items)
        menu.open(.emojis)
        #expect(menu.handle(.back) == .show && menu.page.id == .root)
        #expect(menu.handle(.back) == .close)
    }

    @Test func emojiLoaderPrefersUserOverrideAndFallsBackAfterMalformedOrMissingFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-emoji-loader-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("user"), sharedDataDir: root.appendingPathComponent("shared"))
        let sharedDir = paths.sharedDataDir!.appendingPathComponent("rimelingo")
        try FileManager.default.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)
        let shared = QuickMenu.Symbols(categories: [.init(id: "shared", title: "共享", symbol: nil, items: ["🙂"])])
        let user = QuickMenu.Symbols(categories: [.init(id: "user", title: "自定义", symbol: nil, items: ["❤️", "🇨🇳"])])
        let sharedFile = sharedDir.appendingPathComponent("emoji.json")
        let userFile = paths.rimelingoDir.appendingPathComponent("emoji.json")
        try JSONEncoder().encode(shared).write(to: sharedFile)
        #expect(QuickMenu.Symbols.loadEmojis(paths) == shared)
        try JSONEncoder().encode(user).write(to: userFile)
        #expect(QuickMenu.Symbols.loadEmojis(paths) == user)
        #expect(QuickMenu.Symbols.load(paths).categories.isEmpty)
        try Data("not valid JSON".utf8).write(to: userFile)
        #expect(QuickMenu.Symbols.loadEmojis(paths) == shared)
        try FileManager.default.removeItem(at: userFile)
        #expect(QuickMenu.Symbols.loadEmojis(paths) == shared)
        try FileManager.default.removeItem(at: sharedFile)
        #expect(QuickMenu.Symbols.loadEmojis(paths).categories.isEmpty)
    }

    @Test func shippedEmojisDecodeAsUniqueCompleteGraphemes() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("SharedSupport/rimelingo/emoji.json"))
        let emojis = try JSONDecoder().decode(QuickMenu.Symbols.self, from: data)
        let items = emojis.categories.flatMap(\.items)
        #expect(emojis.categories.map(\.id) == ["smileys", "people", "nature", "food", "travel", "activities", "objects", "symbols", "flags"])
        #expect(emojis.categories.allSatisfy { !$0.items.isEmpty })
        #expect(items.count == 1906 && Set(items).count == 1906)
        #expect(items.allSatisfy { $0.count == 1 })
        #expect(items.contains("❤️") && items.contains("👨‍👩‍👧‍👦") && items.contains("🇨🇳"))
    }
}

struct ScriptConverterTests {
    @Test func convertsBothWaysLocally() {
        #expect(ScriptConverter.traditional("头发很长，发展很快") == "頭髮很長，發展很快")
        #expect(ScriptConverter.simplified("頭髮很長，發展很快") == "头发很长，发展很快")
        #expect(ScriptConverter.variants(for: "简体中文").map(\.label) == ["繁体"])
        #expect(ScriptConverter.variants(for: "繁體中文").map(\.label) == ["简体"])
        #expect(ScriptConverter.variants(for: "hello 123").isEmpty)
    }

    @Test func conversionIsOfferedEvenWithAIOff() {
        var menu = QuickMenu(content: .init(polishEnabled: false))
        #expect(menu.handle(.space) == .show && menu.page.id == .ai)
        #expect(menu.page.items.map(\.title) == ["翻译", "润色", "简繁转换", "添加自定义动作…"])
        #expect(menu.handle(.digit(1)) == .perform(.text(.translate)))
        #expect(menu.handle(.digit(2)) == .perform(.openSettings(pane: "ai")))
        #expect(menu.handle(.digit(3)) == .perform(.text(.convertScript)))
    }
}
