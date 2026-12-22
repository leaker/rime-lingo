public import Foundation

/// The byte-level BPE tokenizer described by a Hugging Face `tokenizer.json`, as far as the
/// Hy-MT3 models use the format.
public struct Tokenizer: Sendable {
    public struct UnsupportedFile: Error {}

    private struct Merge {
        let rank: Int32
        let result: Int32
    }

    /// Every token's bytes, by id. Control tokens have none: they are not part of a text.
    private let bytes: [[UInt8]]
    /// Tokens written into the text as such, longest first.
    private let added: [(text: String, id: Int32)]
    /// The token of each single byte. Without one, the byte is left out: some do not occur in
    /// UTF-8, and one vocabulary has no carriage return.
    private let singles: [Int32?]
    /// What two adjacent tokens become, by both ids.
    private let merges: [UInt64: Merge]
    /// A piece that is a token already is taken as it is (tiktoken does the same).
    private let wholePieces: [String: Int32]
    private let patterns: [NSRegularExpression]

    public init(contentsOf url: URL) throws { try self.init(json: Data(contentsOf: url)) }

    public init(json: Data) throws {
        guard let file = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let model = file["model"] as? [String: Any], model["type"] as? String == "BPE",
              let vocabulary = model["vocab"] as? [String: Int], let pairs = model["merges"] as? [[String]],
              let addedTokens = file["added_tokens"] as? [[String: Any]],
              let preTokenizer = file["pre_tokenizer"] as? [String: Any],
              let steps = preTokenizer["pretokenizers"] as? [[String: Any]], steps.last?["type"] as? String == "ByteLevel"
        else { throw UnsupportedFile() }

        // The vocabulary is written in an alphabet that has a visible character for every byte.
        let alphabet = Self.alphabet
        let byteOf = Dictionary(uniqueKeysWithValues: alphabet.enumerated().map { ($1, UInt8($0)) })
        let last = max(vocabulary.values.max() ?? 0, addedTokens.compactMap { $0["id"] as? Int }.max() ?? 0)
        var bytes = [[UInt8]](repeating: [], count: last + 1)
        for (text, id) in vocabulary { bytes[id] = text.unicodeScalars.compactMap { byteOf[$0] } }
        var added: [(text: String, id: Int32)] = []
        for token in addedTokens {
            guard let id = token["id"] as? Int, let text = token["content"] as? String else { throw UnsupportedFile() }
            added.append((text, Int32(id)))
            bytes[id] = token["special"] as? Bool == true ? [] : Array(text.utf8)
        }
        self.bytes = bytes
        self.added = added.sorted { $0.text.utf8.count > $1.text.utf8.count }
        singles = alphabet.map { vocabulary[String($0)].map(Int32.init) }
        var merges = [UInt64: Merge](minimumCapacity: pairs.count)
        for (rank, pair) in pairs.enumerated() {
            guard pair.count == 2, let left = vocabulary[pair[0]], let right = vocabulary[pair[1]],
                  let result = vocabulary[pair[0] + pair[1]] else { throw UnsupportedFile() }
            merges[Self.key(Int32(left), Int32(right))] = Merge(rank: Int32(rank), result: Int32(result))
        }
        self.merges = merges
        wholePieces = model["ignore_merges"] as? Bool == true ? vocabulary.mapValues(Int32.init) : [:]
        patterns = try steps.dropLast().map { step in
            guard step["type"] as? String == "Split", step["behavior"] as? String == "Isolated",
                  let pattern = (step["pattern"] as? [String: String])?["Regex"] else { throw UnsupportedFile() }
            // Oniguruma counts two more control characters as white space than ICU does.
            return try NSRegularExpression(pattern: pattern
                .replacingOccurrences(of: "\\s", with: "\\p{White_Space}")
                .replacingOccurrences(of: "\\S", with: "\\P{White_Space}"))
        }
    }

    /// The tokens of a text, in which nothing is taken for a control token.
    public func encode(_ text: String) -> [Int32] {
        var pieces = [text]
        for pattern in patterns { pieces = pieces.flatMap { Self.split($0, by: pattern) } }
        return pieces.flatMap(encodePiece)
    }

    /// The tokens of a part of the chat format: control tokens written out count as such.
    public func encodeTemplate(_ template: String) -> [Int32] {
        var tokens: [Int32] = [], plain = "", rest = template[...]
        while !rest.isEmpty {
            if let token = added.first(where: { rest.hasPrefix($0.text) }) {
                tokens += encode(plain) + [token.id]
                plain = ""
                rest = rest.dropFirst(token.text.count)
            } else {
                plain.append(rest.removeFirst())
            }
        }
        return tokens + encode(plain)
    }

    /// The bytes a token stands for, which may be a part of a character only.
    public func bytes(of token: Int32) -> [UInt8] {
        bytes.indices.contains(Int(token)) ? bytes[Int(token)] : []
    }

    /// Joins the pair that comes first in the list of merges, until none is left.
    private func encodePiece(_ piece: String) -> [Int32] {
        if !wholePieces.isEmpty, let token = wholePieces[String(String.UnicodeScalarView(piece.utf8.map { Self.alphabet[Int($0)] }))] {
            return [token]
        }
        var tokens = piece.utf8.compactMap { singles[Int($0)] }
        guard tokens.count > 1 else { return tokens }
        func merge(at index: Int) -> Merge? { merges[Self.key(tokens[index], tokens[index + 1])] }
        // What becomes of each token and the next one.
        var next = tokens.indices.dropLast().map(merge(at:))
        while true {
            var best = -1, rank = Int32.max
            for index in next.indices {
                if let candidate = next[index], candidate.rank < rank { (best, rank) = (index, candidate.rank) }
            }
            guard best >= 0, let merged = next[best] else { return tokens }
            tokens[best] = merged.result
            tokens.remove(at: best + 1)
            next.remove(at: best)
            if best > 0 { next[best - 1] = merge(at: best - 1) }
            if best < next.count { next[best] = merge(at: best) }
        }
    }

    /// The matches and what lies between them.
    private static func split(_ text: String, by pattern: NSRegularExpression) -> [String] {
        let whole = text as NSString
        var pieces: [String] = [], end = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: whole.length)) where match.range.length > 0 {
            if match.range.location > end {
                pieces.append(whole.substring(with: NSRange(location: end, length: match.range.location - end)))
            }
            pieces.append(whole.substring(with: match.range))
            end = NSMaxRange(match.range)
        }
        if end < whole.length { pieces.append(whole.substring(from: end)) }
        return pieces
    }

    private static func key(_ left: Int32, _ right: Int32) -> UInt64 { UInt64(UInt32(left)) << 32 | UInt64(UInt32(right)) }

    /// GPT-2's alphabet: printable Latin-1 characters stand for themselves, the other bytes
    /// for the characters from U+0100 on.
    private static let alphabet: [Unicode.Scalar] = {
        var next: UInt32 = 0x100
        return (UInt32(0)...255).compactMap { byte in
            if (0x21...0x7E).contains(byte) || (0xA1...0xAC).contains(byte) || (0xAE...0xFF).contains(byte) { return Unicode.Scalar(byte) }
            defer { next += 1 }
            return Unicode.Scalar(next)
        }
    }()
}
