import RimeLingoCore
import Testing

struct LocalTranslationStatusTests {
    @Test func survivesTheNotification() {
        let status = LocalTranslationStatus(phase: .loading, model: "hy-mt3-7b")
        #expect(LocalTranslationStatus(userInfo: status.userInfo) == status)
        #expect(LocalTranslationStatus.Request(userInfo: LocalTranslationStatus.Request.stop.userInfo) == .stop)
    }

    @Test func ignoresWhatItDoesNotKnow() {
        #expect(LocalTranslationStatus(userInfo: nil) == nil)
        #expect(LocalTranslationStatus(userInfo: ["phase": "later", "model": ""]) == nil)
        #expect(LocalTranslationStatus.Request(userInfo: ["request": "later"]) == nil)
    }
}
