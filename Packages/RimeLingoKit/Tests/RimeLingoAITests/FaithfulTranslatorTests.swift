import Foundation
@testable import RimeLingoAI
@testable import RimeLingoCore
import Testing

/// Answers from a table and remembers what it was asked.
private final class FakeModel: TranslationBackend, @unchecked Sendable {
    private let lock = NSLock()
    private let reply: Result<String, any Error>
    private var asked: [String] = []
    private var turnCounts: [Int] = []

    private let available: AIAvailability

    init(_ reply: Result<String, any Error>, available: AIAvailability = .available) {
        self.reply = reply
        self.available = available
    }

    var prompts: [String] { lock.withLock { asked } }
    var turns: [Int] { lock.withLock { turnCounts } }

    func availability() async -> AIAvailability { available }

    func respond(instructions: String, prompt: String) async throws -> String {
        try await respond(instructions: instructions, turns: [], prompt: prompt)
    }

    func respond(instructions: String, turns: [TranslationTurn], prompt: String) async throws -> String {
        lock.withLock {
            asked.append(prompt)
            turnCounts.append(turns.count)
        }
        return try reply.get()
    }
}

private final class FakeSentences: SentenceTranslator, @unchecked Sendable {
    private let lock = NSLock()
    private let table: [String: String]
    private let ready: Bool
    private var asked: [String] = []

    init(_ table: [String: String], ready: Bool = true) {
        self.table = table
        self.ready = ready
    }

    var requests: [String] { lock.withLock { asked } }

    func isReady(from source: String, to target: String) async -> Bool { ready }

    func translate(_ text: String, from source: String, to target: String) async throws -> String {
        lock.withLock { asked.append(text) }
        guard let result = table[text] else { throw AIError.unavailable("no entry") }
        return result
    }
}

struct FaithfulTranslatorTests {
    private func translator(_ model: FakeModel, _ sentences: FakeSentences) -> FaithfulTranslator {
        FaithfulTranslator(model: model, sentences: sentences, plain: PlainChinese(lexicon: ["泡汤": "落空"]))
    }

    @Test func theSystemTranslatorGetsTheSourceInPlainWords() async throws {
        let model = FakeModel(.success("お風呂")), sentences = FakeSentences(["计划落空了": "計画がだめになりました"])
        #expect(try await translator(model, sentences).translate("計劃泡湯了") == "計画がだめになりました")
        #expect(sentences.requests == ["计划落空了"])
        #expect(model.prompts.isEmpty)
    }

    /// Not downloaded, or it failed: the model translates the same plain words.
    @Test(arguments: [true, false])
    func withoutTheSystemTranslatorTheModelAnswers(ready: Bool) async throws {
        let model = FakeModel(.success("計画が流れた")), sentences = FakeSentences([:], ready: ready)
        #expect(try await translator(model, sentences).translate("计划泡汤了") == "計画が流れた")
        #expect(model.prompts == ["Translate into Japanese:\n\n计划落空了"])
        #expect(model.turns == [FaithfulTranslator.turns.count])
        let refusing = FakeModel(.failure(AIError.badResponse("refused")))
        await #expect(throws: AIError.self) { try await translator(refusing, sentences).translate("计划泡汤了") }
    }

    @Test func aCancelledRequestDoesNotGoOnToTheModel() async throws {
        let model = FakeModel(.success("計画が流れた"))
        let translator = translator(model, FakeSentences([:]))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await translator.translate("计划泡汤了")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(model.prompts.isEmpty)
    }

    /// Only Chinese into Japanese, and only when the setting is on; the rest is one request.
    @Test func onlyChineseIntoJapaneseTakesThisWay() async throws {
        let model = FakeModel(.success("ok")), sentences = FakeSentences(["你好": "こんにちは"])
        let live = LiveTranslator(backend: model, polish: true, faithful: translator(model, sentences))
        #expect(await live.translate("你好", into: .english) == .success("ok"))
        #expect(await live.translate("お元気ですか", into: .japanese) == .success("ok"))
        #expect(model.turns == [0, 0])
        #expect(sentences.requests.isEmpty)
        #expect(await live.translate("你好", into: .japanese) == .success("こんにちは"))
        #expect(model.turns == [0, 0])
    }

    /// Apple Intelligence turned off or not supported: the system translator does not need it.
    @Test func theSystemTranslatorWorksWithoutTheModel() async throws {
        let model = FakeModel(.success("ok"), available: .unavailable(reason: "off")), table = ["你好": "こんにちは"]
        let ready = LiveTranslator(backend: model, polish: true, faithful: translator(model, FakeSentences(table)))
        #expect(await ready.translate("你好", into: .japanese) == .success("こんにちは"))
        #expect(await ready.translate("你好", into: .english) == .failure(.providerUnavailable))
        let missing = LiveTranslator(backend: model, polish: true, faithful: translator(model, FakeSentences(table, ready: false)))
        #expect(await missing.translate("你好", into: .japanese) == .failure(.providerUnavailable))
    }

    @Test func theSettingDecides() throws {
        var features = RimeLingoFeatures()
        #expect(try LiveTranslator.resolve(features: features).get().faithful != nil)
        features.faithfulJapanese = false
        #expect(try LiveTranslator.resolve(features: features).get().faithful == nil)
        features.faithfulJapanese = true
        features.aiProvider = "openai"
        features.aiRemoteAllowed = true
        #expect(try LiveTranslator.resolve(features: features).get().faithful == nil)
    }
}
