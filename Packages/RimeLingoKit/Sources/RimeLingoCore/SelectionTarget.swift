public import Foundation
import NaturalLanguage

/// The language a selection is translated into when a language shortcut asks for one.
///
/// Asking for the language the text is already written in would hand it back unchanged.
/// What the user wants then is to read it: it goes into Simplified Chinese, and the
/// preview names both languages.
public struct SelectionTarget: Sendable, Equatable {
    public let target: TranslationTarget
    /// The language that was asked for, when the text is already written in it.
    public let alreadyIn: TranslationTarget?

    public init(target: TranslationTarget, alreadyIn: TranslationTarget? = nil) {
        self.target = target
        self.alreadyIn = alreadyIn
    }

    /// `polishing`: translations are edited as well, so the same language is a request to
    /// polish the text and stays. Chinese stays too: there is nothing else to turn to.
    /// `isWritten` tells whether the text is in the language asked for.
    public static func resolve(
        requested: TranslationTarget, polishing: Bool, isWritten: (TranslationTarget) -> Bool
    ) -> SelectionTarget {
        guard !polishing, !requested.code.lowercased().hasPrefix("zh"), isWritten(requested),
              let chinese = TranslationTarget(code: "zh-Hans") else { return SelectionTarget(target: requested) }
        return SelectionTarget(target: chinese, alreadyIn: requested)
    }
}

/// Which language a piece of text is written in, judged on this Mac: nothing is sent.
public enum TextLanguage {
    /// Whether `text` is clearly written in the language of `target`. Text too short or
    /// too mixed to tell with confidence counts as not.
    public static func isWritten(_ text: String, in target: TranslationTarget) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2000)))
        guard let guess = recognizer.languageHypotheses(withMaximum: 1).max(by: { $0.value < $1.value }),
              guess.value >= 0.6 else { return false }
        return primary(guess.key.rawValue) == primary(target.code)
    }

    private static func primary(_ code: String) -> String {
        code.split(separator: "-").first.map { $0.lowercased() } ?? ""
    }
}
