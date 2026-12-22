import RimeLingoCore
import Testing

struct TranslationModelNoticeTests {
    private func tip(onDemand: Bool, unloads: Bool) -> String? {
        var features = RimeLingoFeatures()
        features.startsTranslationModelOnDemand = onDemand
        features.unloadsIdleTranslationModel = unloads
        return TranslationModelNotice.tip(for: features)
    }

    @Test func theTipNamesTheSwitchThatCausesTheWait() throws {
        #expect(try #require(TranslationModelNotice.tip(for: RimeLingoFeatures())).contains("不用翻译时不启动翻译服务"))
        #expect(try #require(tip(onDemand: false, unloads: true)).contains("长时间不用时释放内存"))
        #expect(tip(onDemand: true, unloads: true) != nil)
        #expect(tip(onDemand: false, unloads: false) == nil)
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
