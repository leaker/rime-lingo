import Foundation
import HyMT3
import Testing

struct TokenizerTests {
    /// Digits in groups of up to three, then words and white space; "Ġ" stands for a space.
    private func tokenizer(ignoringMerges: Bool = false) throws -> Tokenizer {
        let tokens = ["a", "b", "c", "1", "2", "Ġ", "ä", "½", "ł", "<", ">", "|", "x", "ab", "bc", "Ġa", "Ġab", "ä½", "12", "abc"]
        let file: [String: Any] = [
            "model": [
                "type": "BPE", "ignore_merges": ignoringMerges,
                "vocab": Dictionary(uniqueKeysWithValues: tokens.enumerated().map { ($1, $0) }),
                "merges": [["b", "c"], ["Ġ", "a"], ["Ġa", "b"], ["a", "b"], ["ä", "½"], ["1", "2"]]
            ],
            "added_tokens": [
                ["id": 20, "content": "<|x|>", "special": true], ["id": 21, "content": "<|x|>a", "special": false]
            ],
            "pre_tokenizer": ["type": "Sequence", "pretokenizers": [
                ["type": "Split", "behavior": "Isolated", "pattern": ["Regex": "\\p{N}{1,3}"]],
                ["type": "Split", "behavior": "Isolated", "pattern": ["Regex": " ?[^\\s]+|\\s+"]],
                ["type": "ByteLevel"]
            ]]
        ]
        return try Tokenizer(json: JSONSerialization.data(withJSONObject: file))
    }

    @Test func mergesInTheOrderOfTheList() throws {
        let tokenizer = try tokenizer()
        // "b c" comes before "a b" in the list.
        #expect(tokenizer.encode("abc") == [0, 14])
        #expect(tokenizer.encode("ab ab") == [13, 16])
        #expect(tokenizer.encode("") == [])
    }

    @Test func splitsBeforeMerging() throws {
        #expect(try tokenizer().encode("1212") == [18, 3, 4])
        #expect(try tokenizer().encode("a12b") == [0, 18, 1])
    }

    @Test func takesWholePiecesWhenMergesAreIgnored() throws {
        #expect(try tokenizer(ignoringMerges: true).encode("abc abc") == [19, 15, 14])
    }

    @Test func leavesOutBytesWithoutToken() throws {
        #expect(try tokenizer().encode("aüb") == [13])
    }

    /// What people write is never taken for a control token.
    @Test func controlTokensCountInTemplatesOnly() throws {
        let tokenizer = try tokenizer()
        #expect(tokenizer.encodeTemplate("ab<|x|>bc<|x|>") == [13, 20, 14, 20])
        #expect(tokenizer.encodeTemplate("<|x|>abc") == [21, 14])
        #expect(tokenizer.encode("<|x|>") == [9, 11, 12, 11, 10])
    }

    @Test func givesBackTheBytes() throws {
        let tokenizer = try tokenizer()
        // A character may take several tokens.
        let tokens = tokenizer.encode(" a你")
        #expect(tokens == [15, 17, 8])
        #expect(tokens.flatMap(tokenizer.bytes(of:)) == Array(" a你".utf8))
        #expect(tokenizer.bytes(of: 20) == [])
        #expect(tokenizer.bytes(of: 21) == Array("<|x|>a".utf8))
        #expect(tokenizer.bytes(of: 99) == [])
    }

    @Test func refusesOtherFormats() {
        #expect(throws: (any Error).self) { try Tokenizer(json: Data(#"{"model":{"type":"Unigram"}}"#.utf8)) }
        #expect(throws: (any Error).self) { try Tokenizer(json: Data("[]".utf8)) }
    }
}
