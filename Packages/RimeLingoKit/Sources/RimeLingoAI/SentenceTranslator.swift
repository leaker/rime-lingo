import Foundation
import Translation

/// A plain sentence translator, as opposed to a language model that follows instructions.
/// Languages are BCP 47 codes.
public protocol SentenceTranslator: Sendable {
    /// Whether the pair can be used right now, without a download or a question to the user.
    func isReady(from source: String, to target: String) async -> Bool
    func translate(_ text: String, from source: String, to target: String) async throws -> String
}

/// The system's Translation framework in its most accurate mode. Runs on this Mac only.
public struct AppleSentenceTranslator: SentenceTranslator {
    public init() {}

    public func isReady(from source: String, to target: String) async -> Bool {
        guard #available(macOS 26.4, *) else { return false }
        let status = await LanguageAvailability(preferredStrategy: .highFidelity)
            .status(from: Locale.Language(identifier: source), to: Locale.Language(identifier: target))
        return status == .installed
    }

    /// Every line on its own, so that the line breaks stay as they are: given a whole list,
    /// the framework puts blank lines between the items.
    public func translate(_ text: String, from source: String, to target: String) async throws -> String {
        guard #available(macOS 26.4, *) else { throw AIError.unavailable("Translation") }
        var lines = text.components(separatedBy: "\n")
        let filled = lines.indices.filter { !lines[$0].allSatisfy(\.isWhitespace) }
        nonisolated(unsafe) let session = TranslationSession(
            installedSource: Locale.Language(identifier: source), target: Locale.Language(identifier: target),
            preferredStrategy: .highFidelity)
        // Without the handler a request nobody waits for any more runs to its end, and the
        // next one has to share the machine with it.
        let responses = try await withTaskCancellationHandler {
            try await session.translations(from: filled.map { .init(sourceText: lines[$0]) })
        } onCancel: {
            session.cancel()
        }
        try Task.checkCancellation()
        for (index, response) in zip(filled, responses) { lines[index] = response.targetText }
        return lines.joined(separator: "\n")
    }
}
