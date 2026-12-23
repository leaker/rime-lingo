@testable import RimeLingoCore
import Testing

struct SchemeMenuTests {
    @Test func listsEveryEnabledSchemeAndChecksTheOneInUse() {
        let entries = SchemeMenuEntry.entries(
            enabled: [("rime_ice", "雾凇拼音"), ("double_pinyin_mspy", "微软双拼"), ("own", "")], current: "double_pinyin_mspy")
        #expect(entries == [
            SchemeMenuEntry(id: "rime_ice", title: "雾凇拼音", checked: false),
            SchemeMenuEntry(id: "double_pinyin_mspy", title: "微软双拼", checked: true),
            SchemeMenuEntry(id: "own", title: "own", checked: false)
        ])
    }

    @Test func addsNothingWithOneScheme() {
        #expect(SchemeMenuEntry.entries(enabled: [("rime_ice", "雾凇拼音")], current: "rime_ice").isEmpty)
        #expect(SchemeMenuEntry.entries(enabled: [], current: nil).isEmpty)
    }
}
