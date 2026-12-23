import RimeLingoCore
import Testing

struct InputSourceNameTests {
    @Test(arguments: [(["zh-Hans-CN"], "灵译输入法"), (["en-US"], "RimeLingo"), (["en-US", "zh-Hans-CN"], "RimeLingo"),
                      (["zh-Hans-CN", "en-US"], "灵译输入法"), (["fr-FR"], "灵译输入法"), (["ja-JP", "en-US"], "RimeLingo")])
    func followsTheSystemLanguages(languages: [String], name: String) {
        #expect(InputSourceName.shown(preferredLanguages: languages) == name)
    }
}
