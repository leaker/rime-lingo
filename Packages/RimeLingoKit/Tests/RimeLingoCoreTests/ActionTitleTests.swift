import RimeLingoCore
import Testing

@Suite struct ActionTitleTests {
    @Test func theTitleCarriesTheBeginningOfTheText() {
        #expect(ActionTitle.text(action: "润色", source: "天气很好") == "润色「天气很好」")
        #expect(ActionTitle.text(action: "润色", source: "一二三四五六七八九十") == "润色「一二三四五六七八九十」")
        #expect(ActionTitle.text(action: "润色", source: "一二三四五六七八九十多") == "润色「一二三四五六七八九十…」")
    }

    @Test func lineBreaksDoNotBreakTheTitle() {
        #expect(ActionTitle.text(action: "润色", source: "  第一行\n\n第二行 ") == "润色「第一行 第二行」")
        #expect(ActionTitle.text(action: "润色", source: " \n") == "润色")
    }
}
