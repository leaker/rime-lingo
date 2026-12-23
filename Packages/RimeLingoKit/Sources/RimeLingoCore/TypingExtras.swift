/// What a scheme types besides words: the date, sums, rare characters by their parts. Schemes
/// of the rime-ice family bring these with codes nobody finds by accident, so Settings lists
/// them, with the codes the deployed scheme answers to.
public struct TypingExtras: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String { code }
        public let code: String
        public let title: String
        public let example: String
    }

    public let items: [Item]

    /// `schema` is the scheme as deployed.
    public init(schema: ConfigValue) {
        let translators = (schema.value(at: "engine/translators")?.listValue ?? []).compactMap(\.stringValue)
        func has(_ script: String) -> Bool { translators.contains { $0.hasPrefix("lua_translator@*\(script)") } }
        func pattern(_ name: String) -> String? { schema.value(at: "recognizer/patterns/\(name)")?.stringValue }
        /// The letters a pattern begins with: `^cC.+` starts with cC.
        func prefix(_ name: String) -> String? {
            guard let pattern = pattern(name), pattern.hasPrefix("^") else { return nil }
            let letters = String(pattern.dropFirst().prefix { $0.isASCII && $0.isLetter })
            return letters.isEmpty ? nil : letters
        }
        var items: [Item] = []
        if has("date_translator") {
            for (key, title, example) in [("date", "今天的日期", "2026-01-31"), ("time", "现在的时间", "18:30"), ("week", "星期几", "星期六")] {
                if let code = schema.value(at: "date_translator/\(key)")?.stringValue, !code.isEmpty {
                    items.append(Item(code: code, title: title, example: example))
                }
            }
        }
        if has("lunar"), let code = schema.value(at: "lunar")?.stringValue, !code.isEmpty {
            items.append(Item(code: code, title: "今天的农历", example: "八月十五"))
        }
        if has("calc_translator"), let start = prefix("calculator") {
            items.append(Item(code: start + "12*3+4", title: "算数", example: "40"))
        }
        if has("number_translator"), let start = prefix("number") {
            items.append(Item(code: start + "1234", title: "大写数字和金额", example: "壹仟贰佰叁拾肆"))
        }
        if translators.contains("table_translator@radical_lookup"), let start = prefix("radical_lookup") {
            items.append(Item(code: start + "mumu", title: "不会读的字，打它的各个部分", example: "林（木 + 木）"))
        }
        self.items = items
    }
}
