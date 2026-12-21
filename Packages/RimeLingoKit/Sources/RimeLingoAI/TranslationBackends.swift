import FoundationModels
import RimeLingoCore

/// One-shot text generation for live translation.
public protocol TranslationBackend: Sendable {
    func availability() async -> AIAvailability
    /// A single complete reply.
    func respond(instructions: String, prompt: String) async throws -> String
    /// The same with earlier turns of the conversation, which a small model follows better
    /// than examples in the instructions.
    func respond(instructions: String, turns: [TranslationTurn], prompt: String) async throws -> String
}

/// A request and the reply that was wanted for it.
public struct TranslationTurn: Sendable, Equatable {
    public let prompt: String
    public let reply: String

    public init(prompt: String, reply: String) {
        self.prompt = prompt
        self.reply = reply
    }
}

extension TranslationBackend {
    /// For a backend without conversations: the turns become part of the instructions.
    public func respond(instructions: String, turns: [TranslationTurn], prompt: String) async throws -> String {
        let examples = turns.map { "Request: \($0.prompt)\nReply: \($0.reply)" }
        return try await respond(instructions: ([instructions, "Examples:"] + examples).joined(separator: "\n"), prompt: prompt)
    }
}

/// Apple's on-device model with the guardrails meant for content transformation.
/// Every request gets a session of its own: nothing is kept, reused or run concurrently.
public struct OnDeviceTranslationBackend: TranslationBackend {
    public init() {}

    public func availability() async -> AIAvailability {
        await FoundationModelsProvider().availability()
    }

    public func respond(instructions: String, prompt: String) async throws -> String {
        try await respond(instructions: instructions, turns: [], prompt: prompt)
    }

    public func respond(instructions: String, turns: [TranslationTurn], prompt: String) async throws -> String {
        guard #available(macOS 26, *) else { throw AIError.unavailable("Apple Intelligence") }
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = turns.isEmpty
            ? LanguageModelSession(model: model, instructions: instructions)
            : LanguageModelSession(model: model, transcript: Self.transcript(instructions: instructions, turns: turns))
        // `respond` throws on cancellation. `streamResponse` does not: if this ever streams,
        // call `try Task.checkCancellation()` after the loop, or a cut-off reply looks complete.
        return try await session.respond(to: prompt, options: GenerationOptions(samplingMode: .greedy)).content
    }
}

@available(macOS 26, *)
extension OnDeviceTranslationBackend {
    private static func transcript(instructions: String, turns: [TranslationTurn]) -> Transcript {
        func text(_ content: String) -> [Transcript.Segment] { [.text(.init(content: content))] }
        return Transcript(entries: [.instructions(.init(segments: text(instructions), toolDefinitions: []))] + turns.flatMap { turn in
            [Transcript.Entry.prompt(.init(segments: text(turn.prompt))), .response(.init(assetIDs: [], segments: text(turn.reply)))]
        })
    }
}

/// Adapts an existing provider (the OpenAI-compatible endpoint).
public struct ProviderTranslationBackend: TranslationBackend {
    let provider: any AIProvider

    public init(provider: any AIProvider) { self.provider = provider }

    public func availability() async -> AIAvailability { await provider.availability() }

    public func respond(instructions: String, prompt: String) async throws -> String {
        try await provider.complete(instructions: instructions, prompt: prompt)
    }
}
