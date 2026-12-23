import Foundation
import RimeLingoAI
import RimeLingoCore
import Testing

struct TranslationSetupTests {
    @Test func deletingTheModelInUseSaysWhatTranslatesNext() {
        #expect(TranslationSetup.afterDeletingModelInUse(source: .builtIn, problem: nil) == "翻译改用 macOS 内置翻译。")
        #expect(TranslationSetup.afterDeletingModelInUse(source: .endpoint, problem: nil) == "翻译改用自备接口。")
        let none = TranslationSetup.afterDeletingModelInUse(source: .builtIn, problem: "需要 macOS 26")
        #expect(none.hasPrefix("删除后暂时无法翻译"))
        #expect(none.contains("需要 macOS 26"))
    }

    @Test func namesWhatTheEndpointStillNeeds() {
        let store = CredentialStore(account: "test", fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("rimelingo-setup-\(UUID().uuidString)/credentials.json"))
        var features = RimeLingoFeatures()
        features.aiBaseURL = "https://api.example.com/v1"
        #expect(TranslationSetup.endpointMissing(features, credentials: store) == "还没有填 API Key")
        features.aiBaseURL = "http://localhost:11434/v1"
        #expect(TranslationSetup.endpointMissing(features, credentials: store) == nil)
        features.aiBaseURL = "not an address"
        #expect(TranslationSetup.endpointMissing(features, credentials: store) == "接口地址还不是有效的网址")
    }
}
