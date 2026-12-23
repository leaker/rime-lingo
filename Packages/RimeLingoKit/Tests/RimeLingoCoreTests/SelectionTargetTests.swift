import Foundation
import Testing
@testable import RimeLingoCore

struct SelectionTargetTests {
    private let chinese = TranslationTarget(code: "zh-Hans")!
    private let traditional = TranslationTarget(code: "zh-Hant")!

    @Test func textAlreadyInTheLanguageAskedForGoesIntoSimplifiedChinese() {
        let resolved = SelectionTarget.resolve(requested: .english, polishing: false) { _ in true }
        #expect(resolved == SelectionTarget(target: chinese, alreadyIn: .english))
    }

    @Test func otherTextGoesIntoTheLanguageAskedFor() {
        let resolved = SelectionTarget.resolve(requested: .english, polishing: false) { _ in false }
        #expect(resolved == SelectionTarget(target: .english))
    }

    /// With polishing on, the same language is a request to edit the text.
    @Test func polishingKeepsTheLanguageAskedFor() {
        let resolved = SelectionTarget.resolve(requested: .english, polishing: true) { _ in true }
        #expect(resolved == SelectionTarget(target: .english))
    }

    /// Hy-MT3 does not polish, whatever the switch says.
    @Test func polishingCountsOnlyWhereItTakesEffect() {
        var features = RimeLingoFeatures()
        features.polishTranslation = true
        features.translationModel = RimeLingoFeatures.builtInTranslation
        #expect(features.polishesTranslation)
        features.translationModel = LocalTranslationModel.small.id
        #expect(!features.polishesTranslation)
        features.translationModel = RimeLingoFeatures.endpointTranslation
        features.polishTranslation = false
        #expect(!features.polishesTranslation)
    }

    @Test func chineseAskedForStaysChinese() {
        let resolved = SelectionTarget.resolve(requested: traditional, polishing: false) { _ in true }
        #expect(resolved == SelectionTarget(target: traditional))
    }

    @Test func tellsClearSentencesApart() {
        let english = "The meeting has moved to three o'clock this afternoon, please tell the others."
        #expect(TextLanguage.isWritten(english, in: .english))
        #expect(!TextLanguage.isWritten(english, in: .japanese))
        #expect(!TextLanguage.isWritten("会议改到今天下午三点了，请转告其他人。", in: .english))
        #expect(TextLanguage.isWritten("会議は今日の午後三時に変更になりましたので、皆さんにお伝えください。", in: .japanese))
        #expect(!TextLanguage.isWritten("", in: .english))
    }

    @Test func thePreviewNamesBothLanguagesUntilAnotherOneIsAskedFor() {
        let context = SelectionContext(owner: ObjectIdentifier(Marker()), client: ObjectIdentifier(Marker()), bundleID: "com.example.editor")
        let text = "Hello, world"
        let capture = SelectionCapture(context: context, range: NSRange(location: 0, length: text.utf16.count), text: text)
        var session = SelectionTranslationSession(id: 1, capture: capture, target: chinese, alreadyIn: .english)
        #expect(session.snapshot.targetLabel == "英语 → 简体中文")
        _ = session.handle(.targetPressed(.japanese))
        #expect(session.snapshot.targetLabel == "日语")
        _ = session.handle(.targetPressed(chinese, alreadyIn: .english))
        #expect(session.snapshot.targetLabel == "英语 → 简体中文")
    }
}

private final class Marker {}
