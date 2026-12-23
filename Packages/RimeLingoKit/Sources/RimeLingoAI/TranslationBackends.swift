public import Foundation
import FoundationModels
public import RimeLingoCore

/// Makes one translation at a time.
public protocol TranslationBackend: Sendable {
    func availability() async -> AIAvailability
    /// Why no translation can be made right now, nil when one can.
    func unavailableFailure() async -> TranslationFailure?
    /// One complete translation of `text`. `polish`: see `LiveTranslator.polish`.
    func translate(_ text: String, into target: TranslationTarget, polish: Bool) async throws -> String
}

extension TranslationBackend {
    public func unavailableFailure() async -> TranslationFailure? {
        await availability().isAvailable ? nil : .providerUnavailable
    }
}

/// A general language model, which has to be told how to translate.
public protocol InstructedTranslationBackend: TranslationBackend {
    /// A single complete reply.
    func respond(instructions: String, prompt: String) async throws -> String
}

extension InstructedTranslationBackend {
    public func translate(_ text: String, into target: TranslationTarget, polish: Bool) async throws -> String {
        try await respond(
            instructions: LiveTranslator.instructions(for: target, polish: polish),
            prompt: LiveTranslator.prompt(for: target, text: text))
    }
}

/// Apple's on-device model with the guardrails meant for content transformation.
/// Every request gets a session of its own: nothing is kept, reused or run concurrently.
public struct OnDeviceTranslationBackend: InstructedTranslationBackend {
    public init() {}

    public func availability() async -> AIAvailability {
        await FoundationModelsProvider().availability()
    }

    public func unavailableFailure() async -> TranslationFailure? {
        FoundationModelsProvider.translationFailure
    }

    public func respond(instructions: String, prompt: String) async throws -> String {
        guard #available(macOS 26, *) else { throw AIError.unavailable("Apple Intelligence") }
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions)
        // `respond` throws on cancellation. `streamResponse` does not: if this ever streams,
        // call `try Task.checkCancellation()` after the loop, or a cut-off reply looks complete.
        return try await session.respond(to: prompt, options: GenerationOptions(samplingMode: .greedy)).content
    }
}

/// Adapts an existing provider (the OpenAI-compatible endpoint).
public struct ProviderTranslationBackend: InstructedTranslationBackend {
    let provider: any AIProvider

    public init(provider: any AIProvider) { self.provider = provider }

    public func availability() async -> AIAvailability { await provider.availability() }

    /// A provider that is not available is one without a key.
    public func unavailableFailure() async -> TranslationFailure? {
        await provider.availability().isAvailable ? nil : .keyMissing
    }

    public func respond(instructions: String, prompt: String) async throws -> String {
        try await provider.complete(instructions: instructions, prompt: prompt)
    }
}

/// A downloaded translation model on this Mac.
public struct LocalTranslationBackend: TranslationBackend {
    let model: LocalTranslationModel
    let directory: URL
    let helper: LocalTranslationHelper

    public init(model: LocalTranslationModel, directory: URL, helper: LocalTranslationHelper = .shared) {
        self.model = model
        self.directory = directory
        self.helper = helper
    }

    public func availability() async -> AIAvailability { .available }

    public func translate(_ text: String, into target: TranslationTarget, polish: Bool) async throws -> String {
        try await helper.reply(to: HyMT3Prompt.text(for: text, into: target, model: model), model: model, directory: directory)
    }
}
