import Testing
@testable import RimeLingoCore

@Suite struct ActionStatusTests {
    @Test func aSuccessfulSyncLeavesTheApplyFailureShowing() {
        var status = ActionStatus()
        status.finish(.apply, failure: "broken")
        status.begin(.sync)
        #expect(status.shown == .running(.sync))
        status.finish(.sync)
        #expect(status.shown == .failed(.apply, "broken"))
    }

    @Test func aFailedImportStaysAfterSettingsAreAppliedAgain() {
        var status = ActionStatus()
        status.finish(.importSetup, failure: "unreadable")
        status.begin(.apply)
        status.finish(.apply)
        #expect(status.shown == .failed(.importSetup, "unreadable"))
        status.begin(.importSetup)
        status.finish(.importSetup)
        #expect(status.shown == .done(.importSetup))
    }

    @Test func anImportThatWorkedHasAppliedTheSettings() {
        var status = ActionStatus()
        status.finish(.apply, failure: "broken")
        status.finish(.importSetup)
        #expect(status.failure(.apply) == nil)
        #expect(status.hasSucceeded(.apply))
    }

    @Test func aLongWaitSaysItIsStillGoing() {
        var status = ActionStatus()
        status.begin(.apply)
        #expect(status.runningText(.apply) == "正在应用…")
        status.markSlow(.apply)
        #expect(status.runningText(.apply) == "仍在应用，请稍候…")
        status.finish(.apply)
        #expect(status.shown == .done(.apply))
    }

    @Test func aRequestNobodyAcknowledgedIsGivenUpAndOneBeingWorkedOnIsNot() {
        #expect(UnansweredRequest(acknowledged: false) == .giveUp)
        #expect(UnansweredRequest(acknowledged: true) == .keepWaiting)
    }
}
