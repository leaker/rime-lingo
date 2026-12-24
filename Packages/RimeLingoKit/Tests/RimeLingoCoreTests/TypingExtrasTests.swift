import Foundation
@testable import RimeLingoCore
import Testing

@Suite struct TypingExtrasTests {
    private func extras(_ yaml: String) throws -> [String] {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("extras-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: file) }
        try yaml.write(to: file, atomically: true, encoding: .utf8)
        return try TypingExtras(schema: ConfigValue.load(contentsOf: file)).items.map(\.code)
    }

    @Test func namesTheCodesTheSchemeAnswersTo() throws {
        #expect(try extras(#"""
        engine:
          translators:
            - script_translator
            - lua_translator@*date_translator
            - lua_translator@*lunar
            - table_translator@radical_lookup
            - lua_translator@*number_translator
            - lua_translator@*calc_translator
        date_translator:
          date: riqi
          time: sj
          week: xq
        lunar: nl
        recognizer:
          patterns:
            radical_lookup: "^uU[a-z]+$"
            number: "^R[0-9]+[.]?[0-9]*"
            calculator: "^cC.+"
        """#) == ["riqi", "sj", "xq", "nl", "cC12*3+4", "R1234", "uUmumu"])
    }

    /// Nothing is promised that the scheme cannot do.
    @Test func plainSchemeHasNone() throws {
        #expect(try extras(#"""
        engine:
          translators: [script_translator]
        lunar: nl
        recognizer:
          patterns:
            calculator: "^cC.+"
        """#).isEmpty)
    }

    /// 「今天的日期」 beside a date that is not today's reads as a mistake.
    @Test func theDateCodesShowWhatTheyGiveToday() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("extras-\(UUID().uuidString).yaml")
        defer { try? FileManager.default.removeItem(at: file) }
        try #"""
        engine:
          translators:
            - lua_translator@*date_translator
            - lua_translator@*lunar
        date_translator:
          date: rq
          time: sj
          week: xq
        lunar: nl
        """#.write(to: file, atomically: true, encoding: .utf8)
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        // 2026-12-24 10:22 in Tokyo, a Thursday, the 16th day of the 11th lunar month.
        let now = Date(timeIntervalSince1970: 1_798_075_320)
        let items = try TypingExtras(schema: ConfigValue.load(contentsOf: file), now: now, timeZone: tokyo).items
        #expect(items.map(\.example) == ["2026-12-24", "10:22", "星期四", "冬月十六"])
        // The day is the one where the user is: a few hours west it is still the 23rd.
        let honolulu = try #require(TimeZone(identifier: "Pacific/Honolulu"))
        let west = try TypingExtras(schema: ConfigValue.load(contentsOf: file), now: now, timeZone: honolulu).items
        #expect(west.map(\.example).prefix(3) == ["2026-12-23", "15:22", "星期三"])
    }
}
