import Observation
import RimeLingoAI

/// What was typed or produced on a page and not used yet. A page is rebuilt each time it is
/// opened, so this lives in the model: it is there again on the way back, and gone when
/// Settings quits. Never written to disk.
@MainActor
@Observable
final class PageDrafts {
    // AI 助手
    enum Tool { case propose, extract }
    var request = ""
    /// The tool that is running; one at a time, and each button shows only its own.
    var working: Tool?
    var result: ConfigAssistant.Result?
    var sourceText = ""
    var terms: [VocabularyExtractor.Term] = []
    var chosen = Set<String>()
    var message: String?
    /// The message is about words on their way to the input method.
    var messageFollowsApply = false

    // 词库订阅
    var isAddingSubscription = false
    var subscriptionURL = ""

    // 自定义短语
    var phraseText = ""
    var phraseCode = ""
}
