import Foundation

/// Full pinyin syllables → double pinyin codes, so vocabulary shipped or subscribed in
/// full pinyin also works for double pinyin schemas (each syllable = two keys).
public enum DoublePinyin: String, Sendable, CaseIterable {
    /// 小鹤双拼 (double_pinyin_flypy)
    case flypy
    /// 自然码双拼 (double_pinyin)
    case ziranma
    /// 微软双拼 (double_pinyin_mspy)
    case mspy
    /// 搜狗双拼 (double_pinyin_sogou)
    case sogou
    /// 智能 ABC (double_pinyin_abc)
    case abc
    /// 紫光双拼 (double_pinyin_ziguang)
    case ziguang
    /// 拼音加加 (double_pinyin_jiajia)
    case jiajia

    /// Schema ids that use this layout: 雾凇's, and 白霜's copy of it (the same spelling rules
    /// under another id).
    public var schemaIDs: [String] {
        let id = self == .ziranma ? "double_pinyin" : "double_pinyin_\(rawValue)"
        return [id, "rime_frost_" + id]
    }

    public static func layout(forSchema id: String) -> DoublePinyin? {
        allCases.first { $0.schemaIDs.contains(id) }
    }

    /// Two-key code for one syllable as the layout usually types it, or nil if the scheme has no
    /// such syllable. A code may contain `;`, which 微软, 搜狗 and 紫光 type for "ing".
    public func code(forSyllable raw: String) -> String? { codes(forSyllable: raw).first }

    /// Every two-key spelling the scheme takes for the syllable, the usual one first: 小鹤 reads
    /// both "ju" and "jv", 微软 both "aj" and "oj" for "an". Empty when it has no such syllable.
    public func codes(forSyllable raw: String) -> [String] {
        let syllable = raw.lowercased().replacingOccurrences(of: "ü", with: "v")
        guard let column = DoublePinyinTable.columns.firstIndex(of: rawValue),
              let usual = DoublePinyinTable.codes[syllable]?[column] else { return [] }
        return [usual] + (DoublePinyinTable.others[rawValue]?[syllable] ?? [])
    }

    /// Codes for a space-separated full pinyin string ("zhi neng ti" → "vingti").
    public func code(forPinyin pinyin: String) -> String? { codes(forPinyin: pinyin, limit: 1).first }

    /// Every way the scheme takes for typing the phrase, the usual one first, so a table looked
    /// up by what was typed finds it whichever spelling the user is used to. With more ways
    /// than `limit`: the usual one, and the one of somebody who takes the other spelling throughout.
    public func codes(forPinyin pinyin: String, limit: Int = 8) -> [String] {
        let syllables = pinyin.split(separator: " ").map { codes(forSyllable: String($0)) }
        guard !syllables.isEmpty, !syllables.contains(where: \.isEmpty) else { return [] }
        let usual = syllables.map { $0[0] }.joined()
        guard limit > 1, syllables.contains(where: { $0.count > 1 }) else { return [usual] }
        guard syllables.reduce(1, { $0 * $1.count }) <= limit else {
            return [usual, syllables.map { $0.count > 1 ? $0[1] : $0[0] }.joined()]
        }
        // The last syllable varies fastest, so the usual spelling comes first.
        return syllables.reduce([""]) { codes, options in codes.flatMap { code in options.map { code + $0 } } }
    }
}
