@testable import RimeLingoCore
import Testing

struct SchemaHelperTests {
    private func schema(_ id: String) -> SchemaInfo {
        SchemaInfo(id: id, name: id, author: "", summary: "", fromUserDir: false)
    }

    @Test func tellsHelpersFromSchemesOneTypesWith() {
        for id in ["melt_eng", "radical_pinyin", "t9"] { #expect(schema(id).helperNote != nil, "\(id)") }
        for id in ["rime_ice", "double_pinyin_flypy", "wubi86"] { #expect(schema(id).helperNote == nil, "\(id)") }
    }
}
