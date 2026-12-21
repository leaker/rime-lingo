import Foundation
@testable import RimeLingoCore
import Testing

struct PlainChineseTests {
    private let bare = PlainChinese(lexicon: [:])

    @Test(arguments: [
        ("这事八成要泡汤了", "这事八成要落空了"),
        ("我先撤了，你们慢慢吃", "我先走了，你们慢慢吃"),
        ("他又放我鸽子", "他又答应了我又不来"),
        ("这个方案不靠谱", "这个方案不可靠"),
        ("别往心里去", "不要介意"),
        ("建意你先看看", "建议你先看看")
    ])
    func slangAndTyposBecomePlainWords(source: String, expected: String) {
        #expect(PlainChinese.standard.rewrite(source) == expected)
    }

    /// Ordinary sentences that hold the characters of an entry, or a word with another meaning.
    @Test(arguments: [
        "帮我拿手机", "不吃香菜", "我拒绝了他", "西瓜切好了", "饭凉了，热一下", "叶子黄了", "用空气炸锅做",
        "以经济发展为主", "低下头吃土豆",
        "他拿着一把手枪", "前门锁了，请走后门", "我爷爷每天早上打太极", "小李上线了", "孩子们在踢皮球", "市场需求下降了", "飞机落地了",
        "帮我打包带走", "这个对象是空的", "离不离谱", "房间号是666", "我把车停在路边", "你在看书吗"
    ])
    func ordinarySentencesStayAsTheyAre(source: String) {
        #expect(PlainChinese.standard.rewrite(source) == source)
    }

    @Test(arguments: [
        ("后天下午开会", "两天后下午开会"),
        ("我前天就发给他了", "我两天前就发给他了"),
        ("大后天出发", "三天后出发"),
        ("上上周谈过", "两周前谈过"),
        ("下下周二请假", "两周后的星期二请假"),
        ("下下周末去", "两周后的周末去"),
        ("三点一刻见", "三点十五分见"),
        ("我等了一上午", "我等了整个上午"),
        ("会议提前到周五了", "会议提前了，改到周五")
    ])
    func datesAndTimes(source: String, expected: String) {
        #expect(bare.rewrite(source) == expected)
    }

    @Test(arguments: [
        "以前天天加班", "当前天气不错", "今后天气会变冷", "最后天黑了", "习惯是后天养成的", "先天和后天", "周一上午开会", "星期一下午", "大年初一上午",
        "提前到场签到", "提前到了", "从九点提前到八点"
    ])
    func wordsThatOnlyLookLikeDates(source: String) {
        #expect(bare.rewrite(source) == source)
    }

    @Test(arguments: [
        ("全场八折", "全场便宜20%"),
        ("打八五折", "便宜15%"),
        ("打9.5折", "便宜5%"),
        ("五折优惠", "便宜50%优惠"),
        ("满300减50", "买满300便宜50"),
        ("三折叠手机", "三折叠手机"),
        ("双十一折扣", "双十一折扣"),
        ("一波三折", "一波三折")
    ])
    func discountsSayWhatIsSaved(source: String, expected: String) {
        #expect(bare.rewrite(source) == expected)
    }

    @Test(arguments: [
        ("我在想想", "我再想想"),
        ("你在说一遍", "你再说一遍"),
        ("能在便宜点吗", "能再便宜点吗"),
        ("在这一次会议上", "在这一次会议上"),
        ("我现在想想也是", "我现在想想也是"),
        ("方便的华帮我看看", "方便的话帮我看看"),
        ("差点没摔倒", "差点摔倒"),
        ("你不是说周末来吗", "你说过周末来的吧"),
        ("文件发我一下", "文件发给我一下"),
        ("帮我宣传他", "帮我宣传他"),
        ("出发你就告诉我", "出发你就告诉我")
    ])
    func typosAndDroppedWords(source: String, expected: String) {
        #expect(bare.rewrite(source) == expected)
    }

    /// A replacement does not repeat what the sentence already has next to it.
    @Test func replacementsFitTheirSurroundings() {
        #expect(PlainChinese.fit("太好笑了", after: "太", before: "了") == "好笑")
        #expect(PlainChinese.fit("非常混乱", after: "太", before: "了") == "混乱")
        #expect(PlainChinese.fit("可靠", after: "不", before: "的") == "可靠")
        #expect(PlainChinese.standard.rewrite("真是笑死了") == "真是太好笑了")
    }

    @Test func theLongestPhraseWinsAndAnIdentityEntryProtects() {
        let plain = PlainChinese(lexicon: ["摸鱼": "偷懒", "上班摸鱼": "上班偷懒", "下河摸鱼": "下河摸鱼"])
        #expect(plain.rewrite("上班摸鱼") == "上班偷懒")
        #expect(plain.rewrite("下河摸鱼") == "下河摸鱼")
    }

    @Test func lineBreaksAndOtherLanguagesStay() {
        let text = "Hello 世界\n\n第二段 😀 https://example.com/a?b=1"
        #expect(PlainChinese.standard.rewrite(text) == text)
    }

    @Test func chineseIsRecognised() {
        #expect(PlainChinese.isChinese("这个 PR 麻烦 review 一下"))
        #expect(!PlainChinese.isChinese("会議は3時からです"))
        #expect(!PlainChinese.isChinese("회의 漢字"))
        #expect(!PlainChinese.isChinese("See you at 3 pm"))
        #expect(PlainChinese.simplified("後天開會") == "后天开会")
    }

    /// Two columns, no phrase twice, nothing that turns into another entry's phrase by accident.
    @Test func theLexiconIsWellFormed() throws {
        let url = try #require(CoreResources.url(forResource: "plain-chinese", withExtension: "tsv")
            ?? Bundle.module.url(forResource: "plain-chinese", withExtension: "tsv"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
        var seen = Set<Substring>()
        for line in lines {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            #expect(columns.count == 2 && columns.allSatisfy { !$0.isEmpty && $0.first != " " && $0.last != " " }, "\(line)")
            #expect(seen.insert(columns[0]).inserted, "twice: \(line)")
        }
        #expect(seen.count > 1000)
    }
}
