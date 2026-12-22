import RimeLingoCore

/// The requests Hy-MT3 was trained on, as Tencent publishes them. There are no system
/// instructions: the whole request is one message.
/// https://huggingface.co/tencent/Hy-MT3-7B#prompts
enum HyMT3Prompt {
    static func text(for source: String, into target: TranslationTarget, model: LocalTranslationModel) -> String {
        let fromChinese = isChinese(source)
        guard fromChinese || isChinese(target) else {
            return "Translate the following text into \(target.promptName). Note that you should only output the translated result "
                + "without any additional explanation:\n\n\(source)"
        }
        let language = target.code == "zh-Hans" ? "中文" : target.displayName
        if fromChinese, target == .japanese, model == .large {
            return "【背景信息】\n\(typedChinese)\n\n请结合背景信息将以下文本翻译为\(language)。\n\n【待翻译文本】\n\(source)"
        }
        return "将以下文本翻译为\(language)，注意只需要输出翻译后的结果，不要额外解释：\n\n\(source)"
    }

    /// A request like the ones to come, to be answered ahead of them.
    static func warmUp(for target: TranslationTarget, model: LocalTranslationModel) -> String {
        text(for: isChinese(target) ? "The meeting has moved to three this afternoon." : "会议改到今天下午三点了。", into: target, model: model)
    }

    /// Background information for the published request that takes some. In blind comparisons on
    /// two corpora it made the largest model's Japanese clearly better (who does what is often
    /// left out in Chinese, and Japanese shows it); it did nothing for English and Korean, and
    /// nothing or harm in the smaller models.
    private static let typedChinese = "这是我用拼音输入法打的一条中文消息，译文会直接发给对方。原文里可能有同音错别字、口语和省略的主语，"
        + "请按我真正想说的意思翻译：陈述句没写主语时通常是“我”，请求和问句没写主语时通常是“你”。"

    /// The Chinese request is meant for translations from or into Chinese.
    private static func isChinese(_ target: TranslationTarget) -> Bool { target.code.hasPrefix("zh") }

    /// Han characters without the kana or hangul of a Japanese or Korean text. In a mixed text,
    /// Chinese starts with one or has at least as many as words of the other language: a name in
    /// an English sentence does not make it Chinese, and English terms do not make Chinese English.
    static func isChinese(_ text: String) -> Bool {
        var han = 0, words = 0
        var isInWord = false, startsWithHan = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F, 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: return false
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF:
                if words == 0 { startsWithHan = true }
                han += 1
                isInWord = false
            default:
                if scalar.properties.isWhitespace {
                    isInWord = false
                } else if !isInWord, scalar.properties.isAlphabetic {
                    isInWord = true
                    words += 1
                }
            }
        }
        return han > 0 && (startsWithHan || han >= words)
    }
}
