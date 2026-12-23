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
}
