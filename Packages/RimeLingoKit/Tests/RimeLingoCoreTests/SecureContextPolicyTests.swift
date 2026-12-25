@testable import RimeLingoCore
import Testing

struct SecureContextPolicyTests {
    typealias Decision = SecureContextPolicy.Decision

    @Test func ordinaryAppWithoutSecureEventInputIsEligible() {
        let decision = SecureContextPolicy.decision(bundleID: "com.apple.Safari", secureEventInput: false)
        #expect(decision == .eligible)
        #expect(!decision.isSecure)
    }

    private func applies(_ owner: String?, _ client: String?) -> Bool {
        SecureContextPolicy.secureEventInputApplies(ownerBundleID: owner, clientBundleID: client)
    }

    /// A browser left Secure Event Input on in the background: other applications type as usual.
    @Test func secureEventInputLeftOnByAnotherApplicationDoesNotApply() {
        #expect(!applies("com.microsoft.edgemac", "com.apple.TextEdit"))
        #expect(!applies("com.microsoft.edgemac", "com.microsoft.edgemac2"))
    }

    @Test func secureEventInputAppliesToItsOwnerAndItsHelpers() {
        #expect(applies("com.microsoft.edgemac", "com.microsoft.edgemac"))
        #expect(applies("com.microsoft.edgemac", "COM.Microsoft.EdgeMac.helper"))
        #expect(applies("com.apple.Safari.PasswordHelper", "com.apple.Safari"))
    }

    @Test func secureEventInputAppliesWhenItsOwnerOrTheClientIsUnknown() {
        #expect(applies(nil, "com.apple.TextEdit"))
        #expect(applies("", "com.apple.TextEdit"))
        #expect(applies("com.microsoft.edgemac", nil))
        #expect(applies("com.microsoft.edgemac", ""))
    }

    @Test func secureEventInputOfAnAuthenticationSurfaceAppliesEverywhere() {
        #expect(applies("com.apple.loginwindow", "com.apple.TextEdit"))
    }

    @Test func ordinaryAppIsSecureWhileSecureEventInputAppliesToIt() {
        let decision = SecureContextPolicy.decision(bundleID: "com.apple.Safari", secureEventInput: true)
        #expect(decision == .secureEventInput)
        #expect(decision.isSecure)
    }

    /// The system-wide flag may lag behind the first keys on the lock screen, so identity
    /// alone must be enough; and with the flag on, identity still decides the reason.
    @Test(arguments: [
        "com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.authorizationhost",
        "com.apple.LocalAuthentication.UIAgent", "com.apple.LocalAuthenticationRemoteService",
        "com.apple.ScreenSaver.Engine"
    ], [false, true])
    func authenticationSurfacesAreSecureWhateverTheFlagSays(bundleID: String, flag: Bool) {
        let decision = SecureContextPolicy.decision(bundleID: bundleID, secureEventInput: flag)
        #expect(decision == .secureClient)
        #expect(decision.isSecure)
    }

    /// Whichever program draws the lock screen, and whatever the flag says: the unlock
    /// does not depend on the list of authentication surfaces naming it.
    @Test(arguments: ["com.apple.loginwindow", "com.example.NewLockScreen", "com.apple.Safari", "", nil] as [String?], [false, true])
    func everyFieldIsSecureWhileTheScreenIsLocked(bundleID: String?, flag: Bool) {
        let decision = SecureContextPolicy.decision(bundleID: bundleID, secureEventInput: flag, screenLocked: true)
        #expect(decision == .screenLocked)
        #expect(decision.isSecure)
        #expect(!decision.showsPausedHint)
        #expect(SecureContextPolicy.menuNotice(for: decision, frontWhenTurnedOn: "Example").isEmpty)
    }

    @Test func anUnlockedScreenLeavesTheDecisionToTheClient() {
        #expect(SecureContextPolicy.decision(bundleID: "com.apple.Safari", secureEventInput: false, screenLocked: false) == .eligible)
        #expect(SecureContextPolicy.decision(bundleID: "com.apple.loginwindow", secureEventInput: false, screenLocked: false) == .secureClient)
    }

    @Test func notLockedIsTrustedForAMomentAndLockedIsAskedAgainEveryTime() {
        var lock = ScreenLockSample()
        var asked = 0
        var locked = false
        let sample = { asked += 1; return locked }
        var answers = [lock.isLocked(now: 10, sample: sample), lock.isLocked(now: 10.5, sample: sample)]
        #expect(answers == [false, false])
        #expect(asked == 1)
        // Locked meanwhile: seen once the moment of trust is over.
        locked = true
        answers = [lock.isLocked(now: 10.9, sample: sample), lock.isLocked(now: 11, sample: sample)]
        #expect(answers == [false, true])
        #expect(asked == 2)
        // Unlocked: the very next question finds out.
        answers = [lock.isLocked(now: 11.01, sample: sample)]
        locked = false
        answers.append(lock.isLocked(now: 11.02, sample: sample))
        #expect(answers == [true, false])
        #expect(asked == 4)
    }

    @Test func aFieldBecomingActiveAsksTheSessionAtOnce() {
        var lock = ScreenLockSample()
        let before = lock.isLocked(now: 10) { false }
        let refreshed = lock.refresh(now: 10.1) { true }
        let after = lock.isLocked(now: 10.2) { true }
        #expect([before, refreshed, after] == [false, true, true])
    }

    /// A clock that went backwards is no reason to trust an old answer.
    @Test func anAnswerFromTheFutureIsNotTrusted() {
        var lock = ScreenLockSample()
        let first = lock.isLocked(now: 100) { false }
        let second = lock.isLocked(now: 50) { true }
        #expect([first, second] == [false, true])
    }

    @Test func clientIdentityIgnoresLetterCase() {
        #expect(SecureContextPolicy.decision(bundleID: "COM.APPLE.LOGINWINDOW", secureEventInput: false) == .secureClient)
    }

    @Test(arguments: [nil, ""] as [String?], [false, true])
    func unidentifiedClientIsSecure(bundleID: String?, flag: Bool) {
        let decision = SecureContextPolicy.decision(bundleID: bundleID, secureEventInput: flag)
        #expect(decision == .unknownClient)
        #expect(decision.isSecure)
    }

    @Test func aSimilarLookingBundleIdentifierIsNotAnAuthenticationSurface() {
        #expect(SecureContextPolicy.decision(bundleID: "com.apple.loginwindow.helper", secureEventInput: false) == .eligible)
        #expect(SecureContextPolicy.decision(bundleID: "org.example.com.apple.loginwindow", secureEventInput: false) == .eligible)
    }

    @Test func pausedHintIsNeverOfferedOnAuthenticationSurfacesOrEligibleFields() {
        #expect(Decision.allCases.filter(\.showsPausedHint) == [.secureEventInput, .unknownClient])
    }

    @Test func bubbleIsAllowedOnAnUnlockedConsoleSessionWithAnOrdinaryOrUnknownAppInFront() {
        #expect(SecureContextPolicy.allowsBubble(frontmostBundleID: "com.apple.Safari", screenLocked: false, onConsole: true))
        #expect(SecureContextPolicy.allowsBubble(frontmostBundleID: nil, screenLocked: false, onConsole: true))
    }

    @Test func noBubbleOverALockedScreen() {
        #expect(!SecureContextPolicy.allowsBubble(frontmostBundleID: "com.apple.Safari", screenLocked: true, onConsole: true))
        #expect(!SecureContextPolicy.allowsBubble(frontmostBundleID: nil, screenLocked: true, onConsole: true))
    }

    @Test func offTheConsoleForbidsTheBubbleOnlyWithoutAKnownFrontmostApp() {
        #expect(SecureContextPolicy.allowsBubble(frontmostBundleID: "com.apple.Safari", screenLocked: false, onConsole: false))
        #expect(!SecureContextPolicy.allowsBubble(frontmostBundleID: nil, screenLocked: false, onConsole: false))
        #expect(!SecureContextPolicy.allowsBubble(frontmostBundleID: "com.apple.loginwindow", screenLocked: false, onConsole: false))
    }

    @Test(arguments: ["com.apple.loginwindow", "com.apple.SecurityAgent", "COM.APPLE.LOCALAUTHENTICATION.UIAGENT"])
    func noBubbleWhileAnAuthenticationSurfaceIsFrontmost(bundleID: String) {
        #expect(!SecureContextPolicy.allowsBubble(frontmostBundleID: bundleID, screenLocked: false, onConsole: true))
    }

    @Test func hintShowsOncePerActivation() {
        var hint = SecureInputHint()
        let shown = [
            hint.shouldShow(for: .secureEventInput),
            hint.shouldShow(for: .secureEventInput),
            hint.shouldShow(for: .unknownClient)
        ]
        #expect(shown == [true, false, false])
        hint.activated()
        let afterActivation = hint.shouldShow(for: .unknownClient)
        #expect(afterActivation)
    }

    @Test func hintIsNotSpentByContextsThatDoNotShowIt() {
        var hint = SecureInputHint()
        let shown = [
            hint.shouldShow(for: .secureClient),
            hint.shouldShow(for: .eligible),
            hint.shouldShow(for: .secureEventInput)
        ]
        #expect(shown == [false, false, true])
    }

    @Test func theInputMenuSaysWhyChineseIsPaused() {
        typealias Policy = SecureContextPolicy
        #expect(Policy.menuNotice(for: .eligible, frontWhenTurnedOn: "Example").isEmpty)
        #expect(Policy.menuNotice(for: .secureClient, frontWhenTurnedOn: "Example").isEmpty)
        #expect(Policy.menuNotice(for: .screenLocked, frontWhenTurnedOn: "Example").isEmpty)
        #expect(Policy.menuNotice(for: .secureEventInput, frontWhenTurnedOn: "Example")
                == ["安全输入中，中文已暂停", "离开密码框后自动恢复", "系统记在「Example」名下，也可能是后台程序开的",
                    "这项暂停可以在设置的「中英切换」页关闭"])
        #expect(Policy.menuNotice(for: .secureEventInput, frontWhenTurnedOn: nil)
                == ["安全输入中，中文已暂停", "离开密码框后自动恢复", "这项暂停可以在设置的「中英切换」页关闭"])
        #expect(Policy.menuNotice(for: .unknownClient, frontWhenTurnedOn: nil) == ["无法识别当前应用，中文已暂停"])
    }
}
