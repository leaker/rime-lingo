public import Foundation

/// Phrases in a file another input method exported or somebody wrote by hand. Three kinds of
/// line are understood, also mixed: a Rime table (`text<TAB>code[<TAB>weight]`), Sogou's custom
/// phrases (`code,position=text`), and a word alone, which gets its code from the caller. After a
/// Sogou phrase a line alone is the rest of that phrase.
public struct PhraseFile: Sendable, Equatable {
    public private(set) var phrases: [CustomPhrases.Phrase] = []
    /// Lines nothing could be made of, and phrases of several lines, which a table cannot hold.
    public private(set) var skipped = 0
    /// Those of the skipped that were words without a code, over `maxWordLength` characters.
    public private(set) var tooLong = 0
    /// Those of the skipped that were phrases of several lines.
    public private(set) var multiline = 0
    public static let maxWordLength = 40

    public init(parsing text: String, code: (String) -> String? = { _ in nil }) {
        // A line after a Sogou phrase that starts no new one belongs to it.
        var insideSogou = false
        var continued = false
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") { continue }
            if let head = trimmed.wholeMatch(of: /([A-Za-z]+),([0-9]{1,2})=(.*)/), let position = Int(head.2) {
                insideSogou = true
                // Without text here the phrase starts on the next line, so it has several.
                continued = head.3.isEmpty
                if continued {
                    skipped += 1
                    multiline += 1
                } else {
                    // Position 1 comes first; the table puts the highest weight first.
                    phrases.append(.init(text: String(head.3), code: head.1.lowercased(), weight: max(1, 100 - position)))
                }
                continue
            }
            if let phrase = Self.table(line) {
                insideSogou = false
                phrases.append(phrase)
                continue
            }
            if insideSogou {
                if !continued {
                    phrases.removeLast()
                    skipped += 1
                    multiline += 1
                    continued = true
                }
                continue
            }
            if let phrase = Self.word(trimmed, code: code) {
                phrases.append(phrase)
            } else {
                skipped += 1
                if !line.contains("\t"), trimmed.count > Self.maxWordLength { tooLong += 1 }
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

    private static func word(_ line: String, code: (String) -> String?) -> CustomPhrases.Phrase? {
        guard !line.contains("\t"), line.count <= maxWordLength, let code = code(line), !code.isEmpty else { return nil }
        return .init(text: line, code: code)
    }
}
