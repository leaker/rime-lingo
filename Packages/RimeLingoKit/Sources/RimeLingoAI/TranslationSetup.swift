public import RimeLingoCore

/// What Settings says about translating before anything is translated.
public enum TranslationSetup {
    /// The confirmation of deleting the model in use: what translates afterwards on this Mac.
    /// - `source`: what takes over, `.builtIn` or `.endpoint`.
    /// - `problem`: why that cannot translate here, nil when it can.
    public static func afterDeletingModelInUse(source: RimeLingoFeatures.TranslationSource, problem: String?) -> String {
        let name = source == .endpoint ? "自备接口" : " macOS 内置翻译"
        guard let problem else { return "翻译改用\(name)。" }
        return "删除后暂时无法翻译：改用的\(name.trimmingCharacters(in: .whitespaces))现在用不了（\(problem)）。可以改选其他模型，或重新下载这个模型。"
    }

    /// What has to be filled in before the user's own endpoint can be asked, nil when nothing.
    public static func endpointMissing(_ features: RimeLingoFeatures, credentials: CredentialStore? = nil) -> String? {
        guard let url = OpenAICompatibleProvider.endpoint(features.aiBaseURL) else { return "接口地址还不是有效的网址" }
        let store = credentials ?? CredentialStore(account: "openai-compatible")
        return store.read(for: url) == nil && !OpenAICompatibleProvider.worksWithoutKey(url) ? "还没有填 API Key" : nil
    }

    /// Why that source cannot translate with these features on this Mac, nil when it can.
    public static func problem(of features: RimeLingoFeatures, credentials: CredentialStore? = nil) async -> String? {
        switch features.translationSource {
        case .model: return nil
        case .builtIn:
            if case let .unavailable(reason) = await FoundationModelsProvider().availability() { return reason }
            return nil
        case .endpoint:
            if let missing = endpointMissing(features, credentials: credentials) { return missing }
            return features.aiRemoteAllowed ? nil : "还没有允许把文字发送到这个接口"
        }
    }
}
