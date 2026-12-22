import Foundation
import RimeLingoCore
import Testing

struct TranslationModelUpkeepTests {
    private func features(_ change: (inout RimeLingoFeatures) -> Void = { _ in }) -> RimeLingoFeatures {
        var features = RimeLingoFeatures()
        features.translationModel = LocalTranslationModel.medium.id
        change(&features)
        return features
    }

    private func decide(
        _ previous: RimeLingoFeatures?, _ current: RimeLingoFeatures, isRunning: Bool = false, isTranslating: Bool = false
    ) -> TranslationModelUpkeep {
        .decide(previous: previous, current: current, isRunning: isRunning, isTranslating: isTranslating)
    }

    @Test func theModelStartsOnDemandUnlessTheUserWantsItAhead() throws {
        #expect(decide(nil, features()) == .leave)
        #expect(decide(nil, features { $0.startsTranslationModelOnDemand = false }) == .load)
        #expect(decide(nil, features { $0.startsTranslationModelOnDemand = false; $0.liveTranslation = false }) == .leave)
        // A file written before the setting existed.
        let old = try JSONDecoder().decode(RimeLingoFeatures.self, from: Data(#"{"liveTranslation":true}"#.utf8))
        #expect(old.startsTranslationModelOnDemand)
    }

    @Test func aPickedModelIsLoadedWhenOneWasInUse() {
        let picked = features { $0.translationModel = LocalTranslationModel.large.id }
        #expect(decide(features(), picked) == .leave)
        #expect(decide(features(), picked, isRunning: true) == .load)
        #expect(decide(features(), picked, isTranslating: true) == .load)
        let ahead = features { $0.startsTranslationModelOnDemand = false }
        #expect(decide(ahead, features { $0.startsTranslationModelOnDemand = false; $0.translationModel = LocalTranslationModel.large.id }) == .load)
    }

    @Test func theSwitchTakesEffectAtOnce() {
        let ahead = features { $0.startsTranslationModelOnDemand = false }
        #expect(decide(ahead, features(), isRunning: true) == .stop)
        #expect(decide(ahead, features(), isRunning: true, isTranslating: true) == .leave)
        #expect(decide(features(), ahead) == .load)
    }

    @Test func turningTranslationOffGivesTheMemoryBack() {
        let off = features { $0.liveTranslation = false }
        #expect(decide(features(), off, isRunning: true) == .stop)
        #expect(decide(off, features()) == .leave)
        let ahead = features { $0.startsTranslationModelOnDemand = false }
        #expect(decide(ahead, features { $0.startsTranslationModelOnDemand = false; $0.liveTranslation = false }, isRunning: true) == .stop)
        #expect(decide(features { $0.startsTranslationModelOnDemand = false; $0.liveTranslation = false }, ahead) == .load)
        #expect(decide(features(), off, isRunning: true, isTranslating: true) == .leave)
    }

    @Test func theModelIsKeptAfterATranslationOnlyWhenTheUserWantsItReady() {
        #expect(TranslationModelUpkeep.stopsAfterTranslating(features()))
        #expect(!TranslationModelUpkeep.stopsAfterTranslating(features { $0.startsTranslationModelOnDemand = false }))
        // 翻译 in the quick menu works with live translation off as well.
        #expect(TranslationModelUpkeep.stopsAfterTranslating(features { $0.startsTranslationModelOnDemand = false; $0.liveTranslation = false }))
    }

    @Test func otherChangesLeaveTheModelAlone() {
        #expect(decide(features(), features { $0.traditional = true }, isRunning: true) == .leave)
        let ahead = features { $0.startsTranslationModelOnDemand = false }
        #expect(decide(ahead, features { $0.startsTranslationModelOnDemand = false; $0.traditional = true }) == .leave)
    }
}
