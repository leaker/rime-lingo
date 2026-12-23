import Foundation
@testable import RimeLingoAI
@testable import RimeLingoCore
import Testing

/// Captures the request body of the next URLSession request and answers with a
/// canned chat/completions response, so tests can inspect what would be sent.
final class BodyCapturingProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var lastBody: [String: Any]?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        // Other tests run at the same time and ask other hosts.
        if request.url?.host() == "example.invalid", let stream = request.httpBodyStream,
           let data = try? Data(reading: stream) {
            Self.lastBody = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        let json = Data(#"{"choices":[{"message":{"content":"OK"}}],"model":"m"}"#.utf8)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: json)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private extension Data {
    init(reading stream: InputStream) throws {
        stream.open()
        defer { stream.close() }
        self.init()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n < 0 { throw stream.streamError ?? CocoaError(.coderReadCorrupt) }
            if n == 0 { break }
            append(contentsOf: buffer[0..<n])
        }
    }
}

struct MockProvider: AIProvider {
    let id = "mock"
    let displayName = "Mock"
    let reply: String
    func availability() async -> AIAvailability { .available }
    func complete(instructions: String, prompt: String) async throws -> String { reply }
}

struct AITests {
    let catalog: SettingCatalog = {
        let json = """
        {"version":1,"groups":[{"id":"general","title":"g"}],"settings":[
          {"id":"menu.page_size","group":"general","title":"候选词个数","file":"default","keypath":"menu/page_size","type":"int","min":1,"max":10},
          {"id":"appearance.layout","group":"general","title":"布局","file":"frontend","keypath":"style/candidate_list_layout","type":"enum",
           "options":[{"value":"linear","title":"横排"},{"value":"stacked","title":"竖排"}]},
          {"id":"spelling.fuzzy.zh_z","group":"general","title":"zh=z","file":"schema","keypath":"speller/algebra","type":"bool","algebra":["derive/^zh/z/"]}
        ]}
        """
        return try! JSONDecoder().decode(SettingCatalog.self, from: Data(json.utf8))
    }()

    @Test func validatesProposedChanges() async throws {
        let reply = """
        好的，以下是修改：
        ```json
        {"changes":[{"id":"menu.page_size","value":7},{"id":"appearance.layout","value":"stacked"},
          {"id":"spelling.fuzzy.zh_z","value":"true"},{"id":"menu.page_size_typo","value":3},{"id":"appearance.layout","value":"diagonal"}],
         "explanation":"已调整"}
        ```
        """
        let assistant = ConfigAssistant(provider: MockProvider(reply: reply), catalog: catalog)
        let result = try await assistant.propose("候选 7 个，竖排，zh z 不分") { $0.id == "menu.page_size" ? 5 : nil }
        #expect(result.proposals.map(\.setting.id) == ["menu.page_size", "spelling.fuzzy.zh_z"])
        #expect(result.proposals[0].current == 5 && result.proposals[0].proposed == 7)
        #expect(result.proposals[1].proposed == true)
        #expect(result.rejected.count == 2)
        #expect(result.explanation == "已调整")
    }

    @Test func rejectsOutOfRangeAndGarbage() async throws {
        let assistant = ConfigAssistant(provider: MockProvider(reply: #"{"changes":[{"id":"menu.page_size","value":42}]}"#), catalog: catalog)
        let result = try await assistant.propose("x") { _ in nil }
        #expect(result.proposals.isEmpty && result.rejected.count == 1)
        let broken = ConfigAssistant(provider: MockProvider(reply: "抱歉我不知道"), catalog: catalog)
        await #expect(throws: AIError.self) { try await broken.propose("x") { _ in nil } }
    }

    @Test func saysWhenATextIsLongerThanOneRunReads() {
        #expect(VocabularyExtractor.lengthNote(for: String(repeating: "字", count: VocabularyExtractor.readLimit)) == nil)
        let note = VocabularyExtractor.lengthNote(for: String(repeating: "字", count: VocabularyExtractor.readLimit + 1))
        #expect(note?.contains("8001") == true && note?.contains("8000") == true)
    }

    @Test func extractsTermsWithLocalPinyin() async throws {
        let reply = #"[{"text":"智能体","note":"AI"},{"text":"DeepSeek","note":"品牌"},{"text":"小米SU7","note":"产品"},{"text":"智能体"},{"text":"已有词"}]"#
        let terms = try await VocabularyExtractor(provider: MockProvider(reply: reply)).extract(from: "…", excluding: ["已有词"])
        #expect(terms.map(\.text) == ["智能体", "DeepSeek", "小米SU7"])
        #expect(terms.map(\.code) == ["zhinengti", "deepseek", "xiaomisu7"])
    }

    @Test func pinyinCodesHandleUmlaut() {
        #expect(VocabularyExtractor.inputCode(for: "绿色") == "lvse")
        #expect(VocabularyExtractor.inputCode(for: "   ") == nil)
    }
}

struct PolishTests {
    @Test func parsesVariantsAndDropsDuplicates() async throws {
        let reply = "```json\n{\"polished\":\"我们明天开会。\",\"formal\":\"我们将于明日召开会议。\",\"concise\":\"我们明天开会。\"}\n```"
        let variants = try await TextPolisher(provider: MockProvider(reply: reply)).polish("我们明天开个会")
        #expect(variants == [.init(label: "润色", text: "我们明天开会。"), .init(label: "正式", text: "我们将于明日召开会议。")])
    }

    @Test func rejectsOversizedSelectionWithoutCallingTheModel() async {
        await #expect(throws: AIError.self) {
            try await TextPolisher(provider: MockProvider(reply: "{}")).polish(String(repeating: "字", count: 2001))
        }
    }

    @Test func featuresDecodeWithMissingKeys() throws {
        let features = try JSONDecoder().decode(RimeLingoFeatures.self, from: Data(#"{"usageStats":true}"#.utf8))
        #expect(features.usageStats && !features.aiPolish && !features.aiRemoteAllowed && features.aiProvider == "apple")
        #expect(features.aiExtraJSON.isEmpty)
    }
}

struct TextActionTests {
    @Test func translatesWithAlternativeAndBareFallback() async throws {
        let json = #"{"translation":"See you tomorrow.","alternative":"Talk to you tomorrow."}"#
        let variants = try await TextActionRunner(provider: MockProvider(reply: json)).run(.translate(.english), on: "明天见")
        #expect(variants.map(\.text) == ["See you tomorrow.", "Talk to you tomorrow."])
        let bare = try await TextActionRunner(provider: MockProvider(reply: "“明天见。”")).run(.translate(.japanese), on: "See you tomorrow.")
        #expect(bare == [.init(label: "译文", text: "明天见。")])
    }

    @Test func customPromptReturnsCleanText() async throws {
        let reply = "```\n开会改到周三下午三点。\n```"
        let action = TextAction.custom(name: "更口语", prompt: "把这段话改得更口语")
        let variants = try await TextActionRunner(provider: MockProvider(reply: reply)).run(action, on: "会议时间调整为周三 15:00")
        #expect(variants == [.init(label: "更口语", text: "开会改到周三下午三点。")])
        #expect(action.title == "更口语" && TextAction.polish.title == "润色")
    }

    @Test func emptyAndOversizedInputsNeverReachTheModel() async throws {
        let runner = TextActionRunner(provider: MockProvider(reply: "x"))
        let empty = try await runner.run(.polish, on: "   ")
        #expect(empty.isEmpty)
        await #expect(throws: AIError.self) { try await runner.run(.translate(.english), on: String(repeating: "字", count: 2001)) }
    }
}

struct CredentialAndErrorTests {
    @Test func credentialsLiveInAnOwnerOnlyFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-cred-\(UUID().uuidString)/credentials.json")
        let store = CredentialStore(account: "openai-compatible", fileURL: url)
        #expect(store.read() == nil)
        #expect(store.write("sk-test"))
        #expect(store.read() == "sk-test")
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        #expect(CredentialStore(account: "other", fileURL: url).read() == nil)   // accounts are separate
        #expect(store.write(nil))
        #expect(store.read() == nil)
    }

    @Test func httpErrorsAreExplained() {
        #expect(OpenAICompatibleProvider.explain(status: 401, body: "").contains("API Key"))
        #expect(OpenAICompatibleProvider.explain(status: 404, body: "").contains("/v1"))
        #expect(OpenAICompatibleProvider.explain(status: 524, body: "").contains("超时"))
        #expect(OpenAICompatibleProvider.explain(status: 429, body: "").contains("额度"))
        #expect(OpenAICompatibleProvider.explain(URLError(.timedOut), host: "api.example.com") == "api.example.com 没有及时回应（本机模型可能还在载入），请稍后再试")
        #expect(AIError.http(524, OpenAICompatibleProvider.explain(status: 524, body: "")).description.hasPrefix("HTTP 524："))
    }

    @Test func extraFieldsParseOnlyJSONObjects() {
        #expect(OpenAICompatibleProvider.extraFields(from: "").isEmpty)
        #expect(OpenAICompatibleProvider.extraFields(from: "  ").isEmpty)
        #expect(OpenAICompatibleProvider.extraFields(from: "not json").isEmpty)
        #expect(OpenAICompatibleProvider.extraFields(from: "[1,2]").isEmpty)
        let fields = OpenAICompatibleProvider.extraFields(from: #"{"enable_thinking":false,"n":1}"#)
        #expect(fields["enable_thinking"] as? Bool == false && fields["n"] as? Int == 1)
    }

    @Test func reservedKeysAreNeverOverridden() async throws {
        // A user JSON carrying model/messages/stream must not change what the
        // program sends: `stream` in particular would switch the response to
        // SSE, which the client cannot parse.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-cred-\(UUID().uuidString)/credentials.json")
        let store = CredentialStore(account: "openai-compatible", fileURL: url)
        #expect(store.write("sk-test", for: URL(string: "https://example.invalid/v1")))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BodyCapturingProtocol.self]
        let provider = OpenAICompatibleProvider(
            baseURL: URL(string: "https://example.invalid/v1")!, model: "real-model",
            credentials: store, session: URLSession(configuration: config),
            extraFieldsJSON: #"{"model":"fake","messages":[],"stream":true,"temperature":0.9}"#)
        _ = try? await provider.verify()
        let sentBody = BodyCapturingProtocol.lastBody
        #expect(sentBody?["model"] as? String == "real-model")
        #expect((sentBody?["messages"] as? [[String: String]])?.first?["role"] == "user")
        #expect(sentBody?["stream"] == nil)
        #expect(sentBody?["temperature"] as? Double == 0.9)
    }

    @Test(arguments: [
        ("http://localhost:11434/v1", true), ("http://127.0.0.1:1234/v1", true), ("http://10.0.0.5/v1", true),
        ("http://172.16.0.2/v1", true), ("http://192.168.1.9:8000/v1", true), ("http://studio.local:1234/v1", true),
        ("http://studio:1234/v1", true), ("http://[::1]:1234/v1", true),
        ("https://api.openai.com/v1", false), ("http://172.32.0.2/v1", false), ("http://203.0.113.9/v1", false),
        ("https://localhost.example.com/v1", false), ("https://10.0.0.example.com/v1", false), ("http://[2001:db8::1]/v1", false)
    ])
    func onlyLocalServersNeedNoKey(_ address: String, _ local: Bool) throws {
        #expect(OpenAICompatibleProvider.worksWithoutKey(try #require(URL(string: address))) == local)
    }

    @Test func aLocalModelGetsLongerToAnswer() throws {
        let local = try #require(URL(string: "http://localhost:11434/v1"))
        let remote = try #require(URL(string: "https://example.com/v1"))
        #expect(OpenAICompatibleProvider.timeout(45, for: local) == 120)
        #expect(OpenAICompatibleProvider.timeout(45, for: remote) == 45)
        #expect(OpenAICompatibleProvider.timeout(25, for: remote) == 25)
    }

    @Test(arguments: [
        ("  https://api.openai.com/v1/ \n", "https://api.openai.com/v1"), ("api.deepseek.com/v1", "https://api.deepseek.com/v1"),
        ("https://example.com/v1/chat/completions", "https://example.com/v1"), ("localhost:11434/v1", "http://localhost:11434/v1"),
        ("https：//example.com/v1", "https://example.com/v1"), ("", nil), ("ftp://example.com", nil), ("https://", nil)
    ] as [(String, String?)])
    func addressesAreReadAsMeant(_ typed: String, _ address: String?) {
        #expect(OpenAICompatibleProvider.normalizedAddress(typed) == address)
    }

    @Test func aLocalServerIsAskedWithoutAKey() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-cred-\(UUID().uuidString)/credentials.json")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BodyCapturingProtocol.self]
        let provider = OpenAICompatibleProvider(baseURL: URL(string: "http://localhost:11434/v1")!, model: "m",
                                                credentials: CredentialStore(account: "none", fileURL: url),
                                                session: URLSession(configuration: config))
        #expect(await provider.availability().isAvailable)
        #expect(try await provider.verify().reply == "OK")
    }

    @Test func theMenuTranslatesIntoTheLanguageThatFits() {
        #expect(LiveTranslator.menuTarget(for: "明天见", languages: [.japanese, .english]) == .japanese)
        #expect(LiveTranslator.menuTarget(for: "明天见", languages: []) == .english)
        #expect(LiveTranslator.menuTarget(for: "See you tomorrow", languages: [.english]).code == "zh-Hans")
        #expect(TextActionRunner.translateInstructions(.japanese).contains("Japanese"))
    }

    @Test func aKeyOnlyGoesToTheServerItWasEnteredFor() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-cred-\(UUID().uuidString)/credentials.json")
        let store = CredentialStore(account: "openai-compatible", fileURL: file)
        let first = try #require(URL(string: "https://api.example.com/v1")), other = try #require(URL(string: "http://localhost:11434/v1"))
        store.write("sk-test", for: first)
        #expect(store.read(for: first) == "sk-test")
        #expect(store.read(for: try #require(URL(string: "https://API.example.com:443/v2"))) == "sk-test")
        #expect(store.read(for: other) == nil)
        #expect(store.read(for: try #require(URL(string: "http://api.example.com/v1"))) == nil)
        // Saved by an earlier version: tied to the address in use, once.
        store.write("sk-old")
        #expect(store.read(for: first) == nil)
        store.bind(toAddress: "https://api.example.com/v1/")
        store.bind(toAddress: "http://localhost:11434/v1")
        #expect(store.read(for: first) == "sk-old" && store.read(for: other) == nil)
        store.write(nil)
        #expect(try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file)).isEmpty)
    }

    @Test func missingKeyFailsBeforeAnyRequest() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-cred-\(UUID().uuidString)/credentials.json")
        let provider = OpenAICompatibleProvider(baseURL: URL(string: "https://example.invalid/v1")!, model: "m",
                                                credentials: CredentialStore(account: "none", fileURL: url))
        await #expect(throws: AIError.missingAPIKey) { try await provider.verify() }
    }
}
