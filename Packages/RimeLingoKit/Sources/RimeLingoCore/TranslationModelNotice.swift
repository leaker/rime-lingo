/// What the user is told while a translation waits for the local model to be loaded.
public enum TranslationModelNotice {
    public static let loading = "正在载入翻译模型…"

    /// How to be spared the wait: the switches in Settings that let the model leave the memory.
    /// Nil when it is kept loaded already.
    public static func tip(for features: RimeLingoFeatures) -> String? {
        switch (features.startsTranslationModelOnDemand, features.unloadsIdleTranslationModel) {
        case (true, false): "不想每次等？设置 › 翻译：关闭「不用翻译时不启动翻译服务」"
        case (false, true): "不想每次等？设置 › 翻译：关闭「长时间不用时释放内存」"
        case (true, true): "不想每次等？设置 › 翻译：可以让模型一直留在内存里"
        case (false, false): nil
        }
    }
}

extension TranslationHint {
    /// This hint until the model is loaded. The keys come after it, unless there is no tip.
    public func whileLoading(tip: String?) -> TranslationHint {
        var hint = self
        hint.title = TranslationModelNotice.loading
        hint.keys = tip ?? keys
        return hint
    }
}
