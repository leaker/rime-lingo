import Foundation
import NaturalLanguage

/// Rewrites colloquial Chinese into plain standard Chinese before it is translated.
///
/// Small on-device translators take slang, idioms, shop talk and homophone typos at face
/// value ("泡汤" becomes hot water, "打八折" becomes 80% off). Saying the same thing in plain
/// words first is what helped them most in blind-judged comparisons, more than any prompt.
/// Matching is literal and knows no context, so an entry belongs here only when it cannot
/// mean anything else. A phrase counts only between word boundaries ("拿手" is not in
/// "拿手机"); an entry that maps to itself protects a longer phrase from a shorter one.
public struct PlainChinese: Sendable {
    /// The bundled lexicon. Empty when the resource is missing: the rules still apply.
    public static let standard = PlainChinese(lexicon: bundledLexicon())

    /// Replacements by first character, longest first.
    private let lexicon: [Character: [(phrase: [Character], plain: String)]]

    public init(lexicon entries: [String: String]) {
        var byFirst: [Character: [(phrase: [Character], plain: String)]] = [:]
        for (phrase, plain) in entries {
            let characters = Array(phrase)
            guard let first = characters.first else { continue }
            byFirst[first, default: []].append((characters, plain))
        }
        lexicon = byFirst.mapValues { $0.sorted { $0.phrase.count > $1.phrase.count } }
    }

    /// Chinese text, possibly with Latin words in it. Kana or Hangul means another language.
    public static func isChinese(_ text: String) -> Bool {
        var hasHan = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3041...0x30FA, 0x31F0...0x31FF, 0xFF66...0xFF9D, 0x1100...0x11FF, 0xAC00...0xD7AF: return false
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0x20000...0x323AF: hasHan = true
            default: break
            }
        }
        return hasHan
    }

    /// Traditional characters become simplified ones, which is what the lexicon is written in.
    public static func simplified(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }

    /// The same text in plain words. Line breaks and everything that is not matched stay.
    public func rewrite(_ text: String) -> String {
        var result = text
        for rule in Self.typoRules { result = rule.apply(to: result) }
        result = replacePhrases(in: result)
        result = Self.discounts(in: result)
        for rule in Self.phrasingRules { result = rule.apply(to: result) }
        return result
    }

    private func replacePhrases(in text: String) -> String {
        let characters = Array(text)
        let boundaries = Self.wordBoundaries(in: text)
        var result = ""
        var index = 0
        while index < characters.count {
            if boundaries.contains(index), let match = lexicon[characters[index]]?.first(where: { entry in
                boundaries.contains(index + entry.phrase.count)
                    && characters[index..<(index + entry.phrase.count)].elementsEqual(entry.phrase)
            }), !Self.isAlternativeQuestion(match.phrase, after: characters[..<index]) {
                index += match.phrase.count
                let next = index < characters.count ? characters[index] : nil
                result += Self.fit(match.plain, after: result.last, before: next)
            } else {
                result.append(characters[index])
                index += 1
            }
        }
        return result
    }

    /// "靠不靠谱", "涨没涨薪": the verb is doubled around 不 or 没, and replacing only its
    /// second half breaks the sentence. The common ones are entries of their own.
    private static func isAlternativeQuestion(_ phrase: [Character], after text: ArraySlice<Character>) -> Bool {
        let before = text.suffix(2)
        return before.count == 2 && before.first == phrase.first && "不没".contains(before.last ?? " ")
    }

    /// Drops what the sentence already says next to the slot: "真是太" + "太好笑了" + "了".
    static func fit(_ plain: String, after previous: Character?, before next: Character?) -> String {
        var plain = plain
        if let previous {
            if "很太真挺超最更好".contains(previous), plain.hasPrefix("非常") {
                plain.removeFirst(2)
            } else if "很太真先最都".contains(previous), plain.first == previous {
                plain.removeFirst()
            }
        }
        if let next, "了的".contains(next), plain.last == next { plain.removeLast() }
        return plain
    }

    /// Character offsets where a word starts or ends. What is not part of a word
    /// (punctuation, spaces, emoji) has a boundary on both sides.
    static func wordBoundaries(in text: String) -> Set<Int> {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.simplifiedChinese)
        tokenizer.string = text
        var boundaries = Set(0...text.count)
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let length = text.distance(from: range.lowerBound, to: range.upperBound)
            for offset in 1..<max(length, 1) { boundaries.remove(start + offset) }
            return true
        }
        return boundaries
    }

    // MARK: - Lexicon

    /// Two tab-separated columns; blank lines and lines starting with # are skipped.
    static func parse(_ source: String) -> [String: String] {
        var entries: [String: String] = [:]
        for line in source.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 2, !columns[0].isEmpty else { continue }
            entries[String(columns[0])] = String(columns[1])
        }
        return entries
    }

    static func bundledLexicon() -> [String: String] {
        guard let url = CoreResources.url(forResource: "plain-chinese", withExtension: "tsv")
            ?? Bundle.module.url(forResource: "plain-chinese", withExtension: "tsv"),
            let source = try? String(contentsOf: url, encoding: .utf8)
        else { return [:] }
        return parse(source)
    }

    // MARK: - Rules

    struct Rule: Sendable {
        let expression: NSRegularExpression
        let template: String

        init(_ pattern: String, _ template: String) {
            guard let expression = try? NSRegularExpression(pattern: pattern) else {
                preconditionFailure("invalid pattern: \(pattern)")
            }
            self.expression = expression
            self.template = template
        }

        func apply(to text: String) -> String {
            expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }
    }

    /// Homophones a pinyin keyboard offers first. 在 for 再 is only fixed where 在 cannot stand.
    static let typoRules = [
        Rule("(?<![现正实存自好内外])在(?=([看想试说听等找问查])\\1|(?![这那同上下某每第哪最前后])[一-鿿]{1,2}(?:一下|一遍|一次|一会)"
            + "|(?:便宜|多|少|早|晚|大|小|快|慢|长|短|高|低)(?:一?点|一些|就))", "再"),
        Rule("(等会儿?|等下|待会儿?|晚点|回头|以后|明天|下次|有空)在(?=说|回|联系|看|聊|弄|处理|讨论|改|约|商量)", "$1再"),
        Rule("([我你他她们都也])[觉决]的(?=[一-鿿])", "$1觉得"),
        Rule("的华(?=可能|就|，|,|会|要|请|帮|麻烦|我|你|吧|呢)", "的话"),
        Rule("有是(?=找|要|想|跟|和|问)", "有事"),
        // Both forms mean "nearly, but did not"; the negated one is read as its opposite.
        Rule("差一?点没(?=摔|笑|哭|气|吓|吐|死|晕|迟到|忘)", "差点")
    ]

    private static let number = "0-9零一二两三四五六七八九十百千万"

    /// Prices, dates and phrasings with a slot in them, applied after the lexicon.
    static let phrasingRules = [
        Rule("满([\(number)]+)减([\(number)]+)", "买满$1便宜$2"),
        Rule("[才只就](?:卖|要|收|花)一半(?!的)", "只要一半的价钱"),

        Rule("大前天", "三天前"),
        Rule("大后天", "三天后"),
        Rule("(?<![以之日年月目提周期午天会当])前天(?!天|气)", "两天前"),
        Rule("(?<![今明最以之日年月周期午天然背和是])后天(?!天|气|黑|亮|之|性|养|形|培|环境|影响|获|习|学|发育|教育|因素|失调|免疫|弥补|修炼|的(?:努力|培养|教育|环境|因素))", "两天后"),
        Rule("上上个?(?:周|星期|礼拜)([一二三四五六日天])", "两周前的星期$1"),
        Rule("下下个?(?:周|星期|礼拜)([一二三四五六日天])", "两周后的星期$1"),
        Rule("上上个?周末", "两周前的周末"),
        Rule("下下个?周末", "两周后的周末"),
        Rule("上上个?(?:周|星期|礼拜)", "两周前"),
        Rule("下下个?(?:周|星期|礼拜)", "两周后"),
        Rule("上上个?月", "两个月前"),
        Rule("下下个?月", "两个月后"),
        Rule("([\(number)]点)一刻(?!钟)", "$1十五分"),
        Rule("([\(number)]点)三刻(?!钟)", "$1四十五分"),
        Rule("一刻钟", "十五分钟"),
        Rule("三刻钟", "四十五分钟"),
        Rule("(?<![有哪每某那这周期拜初十])一个?(上午|下午)(?!的)", "整个$1"),
        Rule("快([\(number)]+个?半?(?:小时|分钟|天|年|月|个月|周|星期))", "将近$1"),
        Rule("(?<!从)(?<!点)提前到((?:今|明|后天|早上|早晨|上午|中午|下午|晚上|[本这上下]个?(?:周|月|星期|礼拜)|周[一二三四五六日末]|星期|礼拜|[年月]底|月初|"
            + "[\(number)]+[点号月日:：])[^，。！？,!?了\\n]{0,8}?)了?(?=[，。！？,!?\\n]|$)", "提前了，改到$1"),

        // Rhetorical and advice-seeking questions, 临时 for "suddenly", 给 left out.
        Rule("你不是说过?([^，。！？,!?\\n]+?)吗", "你说过$1的吧"),
        Rule("你说(我们?)要不要([^，。！？,!?\\n]+)", "你觉得$1应该$2吗"),
        Rule("临时(?=改|有事|有急事|取消|通知|决定|加班|要|说|来|出差|变)", "突然"),
        Rule("(?<![出沙分头宣流遗自])([发寄转传])([我你您他她])(?=[了吧啊哈呢，。！？,!?\\n]|$|一)", "$1给$2"),
        Rule("(?<!归)还([我你您他她])(?=[了吧啊，。！？,!?\\n]|$|钱)", "还给$1"),
        Rule("发([我你您他她])(邮箱|微信|手机|LINE|Line|line)", "发到$1的$2"),
        Rule("(?<![来带送拿退])回([你您])(?=[，。！？,!?\\n]|$)", "回复$1")
    ]

    private static let discount = Rule("(?<![波第十曲百鸢])打?([一二三四五六七八九1-9])[.点]?([一二三四五六七八九1-9])?折(?![叠页腰断八扣两纸通肱臂])", "")

    /// 八折 is 20% off, not 80%: the number is turned into what the buyer saves.
    static func discounts(in text: String) -> String {
        let digits: [Substring: Int] = Dictionary(uniqueKeysWithValues: "一二三四五六七八九".enumerated().map { (Substring(String($1)), $0 + 1) })
        func value(_ range: NSRange, in text: String) -> Int? {
            guard let range = Range(range, in: text) else { return nil }
            return digits[text[range]] ?? Int(text[range])
        }
        var result = text
        let matches = discount.expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let tens = value(match.range(at: 1), in: text), let range = Range(match.range, in: text) else { continue }
            result.replaceSubrange(range, with: "便宜\(100 - tens * 10 - (value(match.range(at: 2), in: text) ?? 0))%")
        }
        return result
    }
}
