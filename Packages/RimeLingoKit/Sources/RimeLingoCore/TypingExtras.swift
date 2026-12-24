public import Foundation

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

    /// `schema` is the scheme as deployed. The date, the time and the weekday are shown as
    /// the codes give them at `now`: an invented date beside 「今天的日期」 reads as a mistake.
    public init(schema: ConfigValue, now: Date = Date(), timeZone: TimeZone = .current) {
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
            let today = Today(now, timeZone)
            for (key, title, example) in [("date", "今天的日期", today.date), ("time", "现在的时间", today.time), ("week", "星期几", today.weekday)] {
                if let code = schema.value(at: "date_translator/\(key)")?.stringValue, !code.isEmpty {
                    items.append(Item(code: code, title: title, example: example))
                }
            }
        }
        if has("lunar"), let code = schema.value(at: "lunar")?.stringValue, !code.isEmpty {
            items.append(Item(code: code, title: "今天的农历", example: Today(now, timeZone).lunar))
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

/// The day as the date codes write it.
private struct Today {
    let date: String, time: String, weekday: String, lunar: String

    init(_ now: Date, _ timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: now)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        date = "\(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day))"
        time = "\(two(parts.hour)):\(two(parts.minute))"
        weekday = "星期" + ["日", "一", "二", "三", "四", "五", "六"][((parts.weekday ?? 1) - 1) % 7]
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .chinese)
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        // 「2026丙午年冬月十六」: the month and the day are what the code is asked for.
        let long = formatter.string(from: now)
        lunar = long.range(of: "年").map { String(long[$0.upperBound...]) } ?? long
    }
}
