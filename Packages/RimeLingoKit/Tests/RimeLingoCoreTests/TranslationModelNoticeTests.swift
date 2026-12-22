import RimeLingoCore
import Testing

struct TranslationModelNoticeTests {
    @Test func theTipNamesTheSwitchThatCausesTheWait() throws {
        var features = RimeLingoFeatures()
        #expect(try #require(TranslationModelNotice.tip(for: features)).contains("开启翻译功能时才启动翻译服务"))
        features.startsTranslationModelOnDemand = false
        #expect(TranslationModelNotice.tip(for: features) == nil)
    }

    @Test func theHintOfTheModeNamesTheLoading() {
        let started = ShortcutBindings(features: RimeLingoFeatures()).liveStartedHint(for: .english)
        let loading = started.whileLoading(tip: "tip")
        #expect(loading.title == TranslationModelNotice.loading)
        #expect(loading.keys == "tip")
        #expect(loading.targetLabel == started.targetLabel)
        #expect(started.whileLoading(tip: nil).keys == started.keys)
    }
}
