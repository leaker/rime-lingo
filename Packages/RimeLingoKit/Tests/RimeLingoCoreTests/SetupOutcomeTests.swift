import RimeLingoCore
import Testing

struct SetupOutcomeTests {
    @Test func saysAppliedOnlyWhenNothingIsLeft() {
        #expect(SetupOutcome.resolve(failure: nil, importMissing: false, deploying: false, pending: false) == .applied)
        #expect(SetupOutcome.resolve(failure: nil, importMissing: false, deploying: false, pending: true) == .applying)
        #expect(SetupOutcome.resolve(failure: nil, importMissing: false, deploying: true, pending: true) == .applying)
    }

    @Test func theEndOfANoticeFollowsTheResult() {
        #expect(SetupOutcome.applied.phrase == "已生效")
        #expect(SetupOutcome.applying.phrase == "正在应用…")
        #expect(SetupOutcome.failed("x").phrase.contains("重试"))
    }

    @Test func keepsSayingWhatFailed() {
        #expect(SetupOutcome.resolve(failure: "x", importMissing: false, deploying: false, pending: true) == .failed("x"))
        #expect(SetupOutcome.resolve(failure: nil, importMissing: true, deploying: false, pending: false)
            == .failed("鼠须管的配置没有导入"))
    }
}
