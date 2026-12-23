public import Foundation

/// Phrases in a file another input method exported or somebody wrote by hand. Three kinds of
/// line are understood, also mixed: a Rime table (`text<TAB>code[<TAB>weight]`), Sogou's custom
/// phrases (`code,position=text`), and a word alone, which gets its code from the caller.
public struct PhraseFile: Sendable, Equatable {
    public private(set) var phrases: [CustomPhrases.Phrase] = []
    /// Lines nothing could be made of, and phrases of several lines, which a table cannot hold.
    public private(set) var skipped = 0

    public init(parsing text: String, code: (String) -> String? = { _ in nil }) {
        // A line after a Sogou phrase that starts no new one belongs to it.
        var insideSogou = false
        var continued = false
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") { continue }
            if let phrase = Self.sogou(trimmed) {
                phrases.append(phrase)
                insideSogou = true
                continued = false
                continue
            }
            if insideSogou {
                if !continued {
                    phrases.removeLast()
                    skipped += 1
                    continued = true
                }
                continue
            }
            if let phrase = Self.table(line) ?? Self.word(trimmed, code: code) {
                phrases.append(phrase)
            } else {
                skipped += 1
            }
        }
    }

    /// The text of a file in the encodings such exports use: UTF-8, UTF-16 with its mark, GB 18030.
    public static func text(in data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        let utf8 = data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
        if let text = String(data: utf8, encoding: .utf8) { return text }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gb18030))
    }

    private static func table(_ line: String) -> CustomPhrases.Phrase? {
        let columns = line.components(separatedBy: "\t")
        guard columns.count == 2 || columns.count == 3 else { return nil }
        let weight = columns.count == 3 ? Int(columns[2].trimmingCharacters(in: .whitespaces)) : nil
        guard columns.count == 2 || weight != nil || columns[2].isEmpty else { return nil }
        let phrase = CustomPhrases.Phrase(text: columns[0], code: columns[1], weight: weight)
        return phrase.isValid ? phrase : nil
    }

    private static func sogou(_ line: String) -> CustomPhrases.Phrase? {
        guard let match = line.wholeMatch(of: /([A-Za-z]+),([0-9]{1,2})=(.+)/), let position = Int(match.2) else { return nil }
        // Position 1 comes first; the table puts the highest weight first.
        return .init(text: String(match.3), code: match.1.lowercased(), weight: max(1, 100 - position))
    }

    private static func word(_ line: String, code: (String) -> String?) -> CustomPhrases.Phrase? {
        guard !line.contains("\t"), line.count <= 40, let code = code(line), !code.isEmpty else { return nil }
        return .init(text: line, code: code)
    }
}
