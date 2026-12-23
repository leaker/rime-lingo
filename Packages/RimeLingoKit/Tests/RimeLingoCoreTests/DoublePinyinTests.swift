@testable import RimeLingoCore
import Testing

struct DoublePinyinTests {
    let flypy = DoublePinyin.flypy

    @Test func convertsSyllablesToFlypy() {
        let cases: [String: String] = [
            "ni": "ni", "hao": "hc", "zhi": "vi", "neng": "ng", "ti": "ti", "shi": "ui", "jie": "jp",
            "chuang": "il", "xue": "xt", "lv": "lv", "lve": "lt", "ju": "jv", "qu": "qv", "yu": "yv",
            "a": "aa", "e": "ee", "ai": "ai", "an": "an", "ang": "ah", "eng": "eg", "er": "er", "ou": "ou",
            "xiong": "xs", "guang": "gl", "zhuang": "vl", "sheng": "ug", "yuan": "yr", "yun": "yy"
        ]
        for (pinyin, code) in cases {
            #expect(flypy.code(forSyllable: pinyin) == code, "\(pinyin)")
        }
    }

    @Test func convertsPhrases() {
        #expect(flypy.code(forPinyin: "zhi neng ti") == "vingti")
        #expect(flypy.code(forPinyin: "ti shi ci") == "tiuici")
        #expect(flypy.code(forPinyin: "not a syllable xq") == nil)
        #expect(DoublePinyin.layout(forSchema: "double_pinyin_flypy") == .flypy)
    }

    @Test func convertsSyllablesToZiranma() {
        let ziranma = DoublePinyin.ziranma
        let cases: [String: String] = [
            "ni": "ni", "hao": "hk", "jie": "jx", "chuang": "id", "xue": "xt",
            "lv": "lv", "lve": "lt", "ju": "ju", "qu": "qu", "xu": "xu", "yu": "yu",
            "a": "aa", "e": "ee", "ai": "ai", "an": "an", "ang": "ah", "eng": "eg", "er": "er", "ou": "ou",
            "xiong": "xs", "guang": "gd", "zhuang": "vd", "sheng": "ug", "yuan": "yr", "yun": "yp",
            "bin": "bn", "liu": "lq", "shuang": "ud", "jiao": "jc", "gou": "gb", "ying": "yy"
        ]
        for (pinyin, code) in cases {
            #expect(ziranma.code(forSyllable: pinyin) == code, "\(pinyin)")
        }
        #expect(ziranma.code(forPinyin: "xiang liang shu ju ku") == "xdlduujuku")
        #expect(ziranma.code(forPinyin: "ju shen zhi neng") == "juufving")
        #expect(flypy.code(forPinyin: "ju shen zhi neng") == "jvufving")
    }

    @Test func recognizesOnlyKnownDoublePinyinSchemas() {
        #expect(DoublePinyin.layout(forSchema: "double_pinyin") == .ziranma)
        #expect(DoublePinyin.layout(forSchema: "double_pinyin_flypy") == .flypy)
        #expect(DoublePinyin.layout(forSchema: "double_pinyin_custom") == nil)
        #expect(DoublePinyin.layout(forSchema: "double_pinyin_mspy") == .mspy)
        #expect(DoublePinyin.layout(forSchema: "rime_ice") == nil)
    }

    /// The expected keys come from each layout's speller/algebra in rime-ice.
    @Test func convertsSyllablesInTheOtherLayouts() {
        let syllables = "a o e ai an ang er ou zhi chong shang ju qu xu yu lv nv lve ying xiong guang".split(separator: " ")
        let expected: [DoublePinyin: String] = [
        .mspy: "aa oo ee al aj ah er ou vi is uh ju qu xu yu ly ny lt y; xs gd",
        .sogou: "aa oo ee al aj ah er ou vi is uh ju qu xu yu ly ny lt y; xs gd",
        .abc: "oa oo oe ol oj oh or ob ai es vh ju qu xu yu lv nv lm yy xs gt",
        .ziguang: "oa oo oe op or os oj oz ui ah is ju qu xu yu lv nv ln y; xh gg",
        .jiajia: "aa oo ee as af ag eq ou vi uy ig ju qu xu yu lv nv lx yq xy gh"
        ]
        for (layout, codes) in expected {
            let codes = codes.split(separator: " ")
            #expect(codes.count == syllables.count, "\(layout)")
            for (syllable, code) in zip(syllables, codes) {
                #expect(layout.code(forSyllable: String(syllable)) == String(code), "\(layout) \(syllable)")
            }
        }
    }

    @Test func convertsPhrasesInTheOtherLayouts() {
        let expected: [DoublePinyin: String] = [.mspy: "vingti", .sogou: "vingti", .abc: "aingti", .ziguang: "uintti", .jiajia: "vintti"]
        for (layout, code) in expected {
            #expect(layout.code(forPinyin: "zhi neng ti") == code, "\(layout)")
            #expect(layout.code(forPinyin: "zhi xq") == nil)
        }
        #expect(DoublePinyin.mspy.code(forPinyin: "ying yong") == "y;ys")
    }

    @Test func everyLayoutMountsAndCodesEverySyllableInTwoKeys() {
        let ids = ["double_pinyin_flypy", "double_pinyin", "double_pinyin_mspy", "double_pinyin_sogou",
                   "double_pinyin_abc", "double_pinyin_ziguang", "double_pinyin_jiajia"]
        #expect(ids.compactMap(DoublePinyin.layout(forSchema:)) == DoublePinyin.allCases)
        #expect(ids.allSatisfy(SubscriptionManager.canMount))
        #expect(DoublePinyinTable.codes.count == 418)
        for layout in DoublePinyin.allCases {
            for syllable in DoublePinyinTable.codes.keys {
                #expect(layout.code(forSyllable: syllable)?.count == 2, "\(layout) \(syllable)")
            }
        }
    }
}
