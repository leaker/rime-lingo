/// What the user is told while a translation waits for the local model to be loaded.
public enum TranslationModelNotice {
    public static let loading = "正在载入翻译模型…"

    /// How to be spared the wait: the switch in Settings that keeps the model from being loaded
    /// ahead. Nil when it is off already.
    public static func tip(for features: RimeLingoFeatures) -> String? {
        features.startsTranslationModelOnDemand ? "不想每次等？设置 › 翻译：关闭「开启翻译功能时才启动翻译服务」" : nil
    }
}

extension TranslationHint {
    /// This hint until the model is loaded. The keys come after it, unless there is no tip.
    public func whileLoading(tip: String?) -> TranslationHint {
        var hint = self
        hint.title = TranslationModelNotice.loading
        hint.keys = tip ?? keys
        hint.draftKeys = tip ?? draftKeys
        hint.readyKeys = tip ?? readyKeys
        return hint
    }
}
