@testable import RimeLingoCore
import Testing

struct DoublePinyinTests {
    let flypy = DoublePinyin.flypy

    @Test func convertsSyllablesToFlypy() {
        let cases: [String: String] = [
            "ni": "ni", "hao": "hc", "zhi": "vi", "neng": "ng", "ti": "ti", "shi": "ui", "jie": "jp",
            "chuang": "il", "xue": "xt", "lv": "lv", "lve": "lt", "ju": "ju", "qu": "qu", "xu": "xu", "yu": "yu",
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
        #expect(flypy.code(forPinyin: "ju shen zhi neng") == "juufving")
    }

    @Test func recognizesOnlyKnownDoublePinyinSchemas() {
        #expect(DoublePinyin.layout(forSchema: "double_pinyin") == .ziranma)
        #expect(DoublePinyin.layout(forSchema: "double_pinyin_flypy") == .flypy)
        #expect(DoublePinyin.layout(forSchema: "double_pinyin_custom") == nil)
        #expect(DoublePinyin.layout(forSchema: "double_pinyin_mspy") == .mspy)
        #expect(DoublePinyin.layout(forSchema: "rime_ice") == nil)
        // 白霜 ships the same layouts under its own ids.
        #expect(DoublePinyin.layout(forSchema: "rime_frost_double_pinyin") == .ziranma)
        #expect(DoublePinyin.layout(forSchema: "rime_frost_double_pinyin_flypy") == .flypy)
        #expect(DoublePinyin.layout(forSchema: "rime_frost") == nil)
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

    /// What each scheme's derive rules add: the vocabulary must come up for these too.
    @Test func knowsTheOtherSpellingsASchemeTakes() {
        #expect(flypy.codes(forSyllable: "ju") == ["ju", "jv"])
        #expect(flypy.codes(forSyllable: "an") == ["an", "aj"])
        #expect(flypy.codes(forSyllable: "hao") == ["hc"])
        #expect(DoublePinyin.mspy.codes(forSyllable: "an") == ["aj", "oj"])
        #expect(DoublePinyin.mspy.codes(forSyllable: "xue") == ["xt", "xv"])
        #expect(DoublePinyin.sogou.codes(forSyllable: "yu") == ["yu", "yy"])
        #expect(DoublePinyin.jiajia.codes(forSyllable: "er") == ["eq", "oq"])
        #expect(DoublePinyin.abc.codes(forSyllable: "an") == ["oj"])
        #expect(flypy.codes(forSyllable: "xq").isEmpty)
        for layout in DoublePinyin.allCases {
            for syllable in DoublePinyinTable.codes.keys {
                let codes = layout.codes(forSyllable: syllable)
                #expect(codes.allSatisfy { $0.count == 2 } && Set(codes).count == codes.count, "\(layout) \(syllable)")
            }
        }
    }

    @Test func spellsAPhraseEveryWayTheSchemeTakes() {
        #expect(flypy.codes(forPinyin: "zhi neng ti") == ["vingti"])
        #expect(flypy.codes(forPinyin: "xu yao") == ["xuyc", "xvyc"])
        #expect(flypy.codes(forPinyin: "yu ju") == ["yuju", "yujv", "yvju", "yvjv"])
        #expect(DoublePinyin.mspy.codes(forPinyin: "an quan") == ["ajqr", "ojqr"])
        #expect(flypy.codes(forPinyin: "xu xq").isEmpty)
        // More ways than the limit: the usual one, and the other spelling throughout.
        #expect(flypy.codes(forPinyin: "yu ju xu qu") == ["yujuxuqu", "yvjvxvqv"])
        #expect(flypy.codes(forPinyin: "yu ju xu qu", limit: 16).count == 16)
        #expect(flypy.code(forPinyin: "yu ju xu qu") == "yujuxuqu")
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
