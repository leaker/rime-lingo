import Testing
@testable import RimeLingoCore

@Suite struct SurroundingWhitespaceTests {
    @Test func aParagraphKeepsItsLineBreak() {
        #expect(SurroundingWhitespace.keeping(of: "原文\n", around: "译文") == "译文\n")
        #expect(SurroundingWhitespace.keeping(of: "\n  原文 \r\n", around: "译文") == "\n  译文 \r\n")
    }

    /// 简繁转换 keeps the white space itself: it is not added a second time.
    @Test func whitespaceTheResultAlreadyHasIsNotDoubled() {
        #expect(SurroundingWhitespace.keeping(of: " 汉字\n", around: " 漢字\n") == " 漢字\n")
    }

    @Test func breaksInsideTheResultStay() {
        #expect(SurroundingWhitespace.keeping(of: "甲\n乙", around: "a\nb\n") == "a\nb")
    }
}
