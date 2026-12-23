import Foundation
@testable import RimeLingoAI
@testable import RimeLingoCore
import Testing

struct HyMT3PromptTests {
    /// The published requests, word for word.
    @Test func usesTheChineseRequestFromAndIntoChinese() throws {
        #expect(HyMT3Prompt.text(for: "明天见", into: .japanese, model: .medium)
            == "将以下文本翻译为日语，注意只需要输出翻译后的结果，不要额外解释：\n\n明天见")
        let traditional = try #require(TranslationTarget(code: "zh-Hant")), simplified = try #require(TranslationTarget(code: "zh-Hans"))
        #expect(HyMT3Prompt.text(for: "See you", into: traditional, model: .medium).hasPrefix("将以下文本翻译为繁体中文，"))
        // The official name of the language is 中文, not 简体中文.
        #expect(HyMT3Prompt.text(for: "また明日", into: simplified, model: .medium).hasPrefix("将以下文本翻译为中文，"))
    }

    /// The published request with background information, where it was found to help.
    @Test func explainsTypedChineseToTheLargestModelForJapanese() {
        let request = HyMT3Prompt.text(for: "明天见", into: .japanese, model: .large)
        #expect(request.hasPrefix("【背景信息】\n"))
        #expect(request.hasSuffix("\n\n请结合背景信息将以下文本翻译为日语。\n\n【待翻译文本】\n明天见"))
        #expect(HyMT3Prompt.text(for: "明天见", into: .english, model: .large) == HyMT3Prompt.text(for: "明天见", into: .english, model: .medium))
        #expect(HyMT3Prompt.text(for: "See you", into: .japanese, model: .large) == HyMT3Prompt.text(for: "See you", into: .japanese, model: .medium))
    }

    @Test func usesTheEnglishRequestOtherwise() {
        #expect(HyMT3Prompt.text(for: "また明日ね", into: .english, model: .medium)
            == "Translate the following text into English. Note that you should only output the translated result without any additional explanation:\n\nまた明日ね")
    }

    /// It has to begin like the requests that follow it, or it prepares nothing for them.
    @Test(arguments: LocalTranslationModel.all, [TranslationTarget.english, .japanese])
    func warmsUpWithTheSameRequest(model: LocalTranslationModel, target: TranslationTarget) {
        let warmUp = HyMT3Prompt.warmUp(for: target, model: model), request = HyMT3Prompt.text(for: "明天见", into: target, model: model)
        #expect(warmUp.commonPrefix(with: request).count >= request.count - "明天见".count)
        #expect(HyMT3Prompt.warmUp(for: TranslationTarget(code: "zh-Hans")!, model: model).contains("meeting"))
    }

    @Test(arguments: [("把 PR 合进 main", true), ("PR 已经合了", true), ("用 SwiftUI 写 macOS app", true),
        ("看 https://example.com/a/b/c", true), ("Please ship the 北京 package tomorrow", false), ("Ask 王伟 about it", false),
        ("明日の会議", false), ("회의 會議", false), ("Hello", false), ("123", false)])
    func recognisesChinese(text: String, expected: Bool) {
        #expect(HyMT3Prompt.isChinese(text) == expected)
    }
}

/// Talks to a script that keeps to the helper's protocol and does what the prompt says.
final class LocalTranslationHelperTests: Sendable {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("helper-\(UUID().uuidString)", isDirectory: true)
    private var log: URL { directory.appendingPathComponent("log") }
    private var script: URL { directory.appendingPathComponent("helper") }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try #"""
        #!/bin/sh
        echo "start $$" >> "$1"
        echo '{"id":0,"text":""}'
        while IFS= read -r line; do
            id=${line#*\"id\":}; id=${id%%[,\}]*}
            case "$line" in
                *prompt*wait*|*wait*prompt*) ;;
                *prompt*deaf*|*deaf*prompt*) kill -STOP $$ ;;
                *prompt*die*|*die*prompt*) exit 1 ;;
                *prompt*long*|*long*prompt*) echo "{\"id\":$id,\"failure\":\"promptTooLong\"}" ;;
                *prompt*) echo "{\"id\":$id,\"text\":\"$$\"}" ;;
                *) echo "cancel $id" >> "$1" ;;
            esac
        done
        """#.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func reply(_ helper: LocalTranslationHelper, _ prompt: String, model: LocalTranslationModel = .small) async throws -> String {
        try await helper.reply(to: prompt, model: model, directory: log)
    }

    /// Waits, with a bound, until the script wrote the line.
    private func logged(_ line: String, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<1000 {
            if let text = try? String(contentsOf: log, encoding: .utf8), text.contains(line) { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("never logged: \(line)", sourceLocation: sourceLocation)
    }

    /// Waits, with a bound, until the process with this identifier is gone.
    private func ended(_ process: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let identifier = try #require(pid_t(process))
        for _ in 0..<1000 {
            if kill(identifier, 0) != 0 { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("still running", sourceLocation: sourceLocation)
    }

    @Test func oneProcessAnswersEverything() async throws {
        let helper = LocalTranslationHelper(executable: script)
        await helper.warmUp(.small, directory: log, prompt: "a")
        let warm = await helper.processIdentifier
        async let first = reply(helper, "a"), second = reply(helper, "b")
        #expect(try await [first, second] == [String(#require(warm)), String(#require(warm))])
        await helper.stop()
    }

    /// The status is what Settings shows. Loading includes the first translation, and a
    /// request does not wait for that one.
    @Test func reportsLoadingReadyAndStopped() async throws {
        let helper = LocalTranslationHelper(executable: script)
        var changes = helper.statusChanges.makeAsyncIterator()
        await helper.warmUp(.small, directory: log, prompt: "wait")
        #expect(await changes.next() == .init(phase: .loading, model: LocalTranslationModel.small.id))
        await logged("start")
        #expect(try await !reply(helper, "a").isEmpty)
        await logged("cancel 1")
        #expect(await changes.next() == .init(phase: .ready, model: LocalTranslationModel.small.id))
        await helper.keepOnly(RimeLingoFeatures.builtInTranslation)
        #expect(await changes.next() == .stopped)

        await helper.warmUp(.medium, directory: log, prompt: "a")
        #expect(await changes.next() == .init(phase: .loading, model: LocalTranslationModel.medium.id))
        #expect(await changes.next() == .init(phase: .ready, model: LocalTranslationModel.medium.id))
        await helper.stop()
        #expect(await changes.next() == .stopped)
    }

    /// Settings says so instead of showing the same "stopped" as after 「停止」.
    @Test func aModelThatDoesNotLoadIsReportedAsFailed() async throws {
        let failed = LocalTranslationStatus(phase: .stopped, model: LocalTranslationModel.small.id, failed: true)
        for executable in [directory.appendingPathComponent("missing"), URL(fileURLWithPath: "/usr/bin/false")] {
            let helper = LocalTranslationHelper(executable: executable)
            var changes = helper.statusChanges.makeAsyncIterator()
            await helper.warmUp(.small, directory: log, prompt: "a")
            var status = await changes.next()
            // The reader may have seen "loading" first.
            if status?.phase == .loading { status = await changes.next() }
            #expect(status == failed)
        }
        #expect(LocalTranslationStatus(userInfo: failed.userInfo) == failed)
    }

    @Test func warmsUpOncePerRequestText() async throws {
        let helper = LocalTranslationHelper(executable: script)
        for prompt in ["wait 1", "wait 1", "wait 2"] { await helper.warmUp(.small, directory: log, prompt: prompt) }
        // The second warm-up has id 2 and replaces the first one: there was none for the repeated text.
        #expect(try await !reply(helper, "a").isEmpty)
        await logged("cancel 1")
        await logged("cancel 2")
        #expect(try !String(contentsOf: log, encoding: .utf8).contains("cancel 3"))
        await helper.stop()
    }

    @Test func aFailureIsNamed() async throws {
        let helper = LocalTranslationHelper(executable: script)
        await #expect(throws: TranslationFailure.sourceTooLong) { try await reply(helper, "long") }
        await helper.stop()
    }

    @Test func aProcessThatDiesFailsItsRequestsAndIsReplaced() async throws {
        let helper = LocalTranslationHelper(executable: script)
        let before = try await reply(helper, "a")
        await #expect(throws: TranslationFailure.requestFailed) { try await reply(helper, "die") }
        #expect(try await reply(helper, "a") != before)
        await helper.stop()
    }

    @Test func cancellationReturnsAtOnceAndIsPassedOn() async throws {
        let helper = LocalTranslationHelper(executable: script)
        let request = Task { try await reply(helper, "wait") }
        await logged("start")
        try await Task.sleep(for: .milliseconds(50))
        request.cancel()
        await #expect(throws: CancellationError.self) { try await request.value }
        await logged("cancel 1")
        #expect(try await !reply(helper, "a").isEmpty)
        await helper.stop()
    }

    @Test func staysUntilStoppedOrReplaced() async throws {
        let helper = LocalTranslationHelper(executable: script)
        let first = try await reply(helper, "a")
        #expect(try await reply(helper, "a") == first)
        await helper.stop()
        try await ended(first)
        #expect(await helper.processIdentifier == nil)

        let patient = LocalTranslationHelper(executable: script)
        let small = try await reply(patient, "a")
        let medium = try await reply(patient, "a", model: .medium)
        try await ended(small)
        await patient.keepOnly(LocalTranslationModel.medium.id)
        #expect(try await reply(patient, "a", model: .medium) == medium)
        await patient.keepOnly("")
        try await ended(medium)
    }

    /// A process that is stuck is ended, also when it does not read what it is told.
    @Test func aStuckProcessIsGivenUp() async throws {
        let helper = LocalTranslationHelper(executable: script, replyLimit: .seconds(1))
        let silent = try await reply(helper, "a")
        await #expect(throws: TranslationFailure.requestFailed) { try await reply(helper, "wait") }
        try await ended(silent)

        let deaf = try await reply(helper, "a")
        #expect(deaf != silent)
        let requests = Task { [self] in
            await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<40 {
                    group.addTask { (try? await self.reply(helper, "deaf" + String(repeating: "x", count: 8000))) == nil }
                }
                return await group.allSatisfy { $0 }
            }
        }
        #expect(await requests.value)
        try await ended(deaf)
        #expect(try await !reply(helper, "a").isEmpty)
        await helper.stop()
    }

    @Test func aMissingExecutableIsUnavailable() async {
        let helper = LocalTranslationHelper(executable: directory.appendingPathComponent("nothing"))
        await #expect(throws: TranslationFailure.providerUnavailable) { try await reply(helper, "a") }
    }
}

struct LocalModelSelectionTests {
    @Test func aSelectedModelHasToBeDownloaded() throws {
        let store = LocalTranslationModelStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent("selection-\(UUID().uuidString)", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var features = RimeLingoFeatures()
        for id in [LocalTranslationModel.small.id, "a-model-of-a-later-version"] {
            features.translationModel = id
            guard case .failure(.modelNotDownloaded) = LiveTranslator.resolve(features: features, models: store) else {
                Issue.record("\(id) must not be replaced silently")
                continue
            }
        }

        // Sparse files of the right size stand for downloaded ones.
        let directory = store.directory(of: .small)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in LocalTranslationModel.small.files {
            let url = directory.appendingPathComponent(file.name)
            #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.byteCount))
            try handle.close()
        }
        features.translationModel = LocalTranslationModel.small.id
        // Whatever the AI assistant uses.
        features.aiProvider = "openai"
        let backend = try LiveTranslator.resolve(features: features, models: store).get().backend as? LocalTranslationBackend
        #expect(backend?.model == .small)
        #expect(backend?.directory == directory)
    }

    /// Until the user chose, what the AI assistant uses translates as well; a choice is not
    /// touched by it.
    @Test func theBuiltInModelAndTheEndpointCanBeChosen() {
        var features = RimeLingoFeatures()
        #expect(features.translationSource == .builtIn)
        features.aiProvider = "openai"
        #expect(features.translationSource == .endpoint)
        features.translationModel = RimeLingoFeatures.builtInTranslation
        #expect(features.translationSource == .builtIn)
        features.aiProvider = "apple"
        features.translationModel = RimeLingoFeatures.endpointTranslation
        #expect(features.translationSource == .endpoint)
        guard case .failure(.remoteNotAuthorised) = LiveTranslator.resolve(features: features) else {
            Issue.record("nothing is sent without the consent")
            return
        }
        features.translationModel = LocalTranslationModel.large.id
        #expect(features.translationSource == .model(LocalTranslationModel.large.id))
    }

    @Test func theSelectionIsStored() throws {
        var features = RimeLingoFeatures()
        #expect(features.translationModel.isEmpty)
        features.translationModel = LocalTranslationModel.medium.id
        features.startsTranslationModelOnDemand = false
        #expect(try JSONDecoder().decode(RimeLingoFeatures.self, from: JSONEncoder().encode(features)) == features)
        #expect(try JSONDecoder().decode(RimeLingoFeatures.self, from: Data(#"{"translationModel":3}"#.utf8)).translationModel.isEmpty)
    }
}
