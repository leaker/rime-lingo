/// Decides whether an input context is secure: in a secure context the input method
/// passes every key through untouched and neither reads from nor writes to the client.
/// Pure logic. It sees only who the client is and the system-wide Secure Event Input
/// flag, never the text, selection or surroundings of the field.
public enum SecureContextPolicy {
    public enum Decision: Sendable, Equatable, CaseIterable {
        /// Ordinary input may proceed.
        case eligible
        /// The client is a system authentication surface (see `secureClients`).
        case secureClient
        /// The screen is locked: whichever program draws the field, it belongs to the unlock.
        case screenLocked
        /// Secure Event Input is on and put down to this client, and the user has it
        /// followed (`secure_input/pause_chinese`); which process holds it is not known.
        case secureEventInput
        /// The client did not identify itself, so eligibility cannot be established.
        case unknownClient

        public var isSecure: Bool { self != .eligible }

        /// Whether the user is told that Chinese input is paused. Never on the system
        /// authentication surfaces: nothing of ours may appear over them.
        public var showsPausedHint: Bool { self == .secureEventInput || self == .unknownClient }
    }

    /// The lines at the top of the input menu while Chinese input is paused: what is going on,
    /// when it ends, where to look, and where the pause the user chose is turned off.
    /// Empty otherwise.
    /// - Parameter frontWhenTurnedOn: name of the application the window server names for
    ///   Secure Event Input. It was in front when the flag went on and need not be the
    ///   process that turned it on, so the line does not say it did.
    public static func menuNotice(for decision: Decision, frontWhenTurnedOn: String?) -> [String] {
        guard decision.showsPausedHint else { return [] }
        guard decision == .secureEventInput else { return ["无法识别当前应用，中文已暂停"] }
        return ["安全输入中，中文已暂停", "离开密码框后自动恢复"]
            + (frontWhenTurnedOn.map { ["系统记在「\($0)」名下，也可能是后台程序开的"] } ?? [])
            + ["这项暂停可以在设置的「中英切换」页关闭"]
    }

    /// Clients that are always secure, whatever the system-wide flag says: the flag may
    /// only turn on after the first keys have arrived, and by default it is not followed
    /// at all. With RimeLingo as the only enabled input source their fields do reach the
    /// input method (seen in the debug log of such a Mac), and a password composed as
    /// pinyin there locks the user out. Lowercased bundle identifiers, read from the
    /// bundles shipped in /System/Library.
    public static let secureClients: Set<String> = [
        // CoreServices/loginwindow.app: lock-screen unlock and the login window.
        "com.apple.loginwindow",
        // Security.framework SecurityAgent.bundle: system authorization dialogs.
        "com.apple.securityagent",
        // Security.framework authorizationhost.bundle: runs the authorization plug-ins
        // (SecurityAgentPlugins) behind those dialogs.
        "com.apple.authorizationhost",
        // LocalAuthentication.framework coreautha.bundle: Touch ID / password sheets.
        "com.apple.localauthentication.uiagent",
        // LocalAuthenticationUI.framework XPC service: the same sheets drawn out of process.
        "com.apple.localauthenticationremoteservice",
        // CoreServices/ScreenSaverEngine.app: keys typed over a screen saver are an unlock.
        "com.apple.screensaver.engine"
    ]

    /// Whether Secure Event Input, which is on, concerns the field of `clientBundleID`.
    ///
    /// The flag is system-wide and stays on for as long as its holder likes: a browser
    /// that keeps it after its password field lost focus would otherwise pause Chinese
    /// input in every other application. `ownerBundleID` is the application the window
    /// server names for it (`kCGSSessionSecureInputPID`): measured on macOS 27, that is
    /// the application that was frontmost when the flag went on, and it stays the same
    /// until the flag goes off, also when a second process turns it on meanwhile.
    ///
    /// It concerns a field of that application (or of a helper of it, or the other way
    /// round), every field while the owner is an authentication surface, and every field
    /// when the owner or the client cannot be named: unknown is treated as secure.
    ///
    /// Not covered: while one application keeps the flag on in the background, a second
    /// one that turns it on too (a terminal's secure keyboard entry) is not seen, and
    /// its fields are ordinary ones. System password fields are unaffected by that: the
    /// system keeps input methods out of them by itself.
    public static func secureEventInputApplies(ownerBundleID: String?, clientBundleID: String?) -> Bool {
        guard let ownerID = ownerBundleID?.lowercased(), !ownerID.isEmpty else { return true }
        if secureClients.contains(ownerID) { return true }
        guard let clientID = clientBundleID?.lowercased(), !clientID.isEmpty else { return true }
        return ownerID == clientID || ownerID.hasPrefix(clientID + ".") || clientID.hasPrefix(ownerID + ".")
    }

    /// - Parameters:
    ///   - bundleID: the client's bundle identifier as it reports it now.
    ///   - secureEventInput: the user has Secure Event Input followed, it is on now and
    ///     it concerns this client (`secureEventInputApplies`).
    ///   - screenLocked: the login session says the screen is locked. Decided before the
    ///     client is looked at, so the unlock does not hang on `secureClients` naming
    ///     the program that draws it.
    public static func decision(bundleID: String?, secureEventInput: Bool, screenLocked: Bool = false) -> Decision {
        if screenLocked { return .screenLocked }
        guard let bundleID, !bundleID.isEmpty else { return .unknownClient }
        if secureClients.contains(bundleID.lowercased()) { return .secureClient }
        return secureEventInput ? .secureEventInput : .eligible
    }

    /// Whether a status bubble may be put on screen at all, from what the system says
    /// about the login session rather than from any client: never over a locked screen,
    /// never while an authentication surface is the frontmost application. A session off
    /// the console (screen sharing into another account) is ordinary input as long as the
    /// frontmost application is known; with none known it forbids the bubble.
    /// - Parameter onConsole: false only when the session reports it explicitly.
    public static func allowsBubble(frontmostBundleID: String?, screenLocked: Bool, onConsole: Bool) -> Bool {
        guard !screenLocked else { return false }
        guard let frontmostBundleID else { return onConsole }
        return !secureClients.contains(frontmostBundleID.lowercased())
    }
}

/// Whether the screen is locked, as the login session last said. Asking costs about
/// 0.6 ms (measured on macOS 27, `CGSessionCopyCurrentDictionary`) and the question comes
/// up several times per key, so "not locked" is kept for a moment; "locked" is asked
/// again every time, so that the first key after an unlock is typed as usual.
public struct ScreenLockSample: Sendable {
    /// How long "not locked" is taken on trust. A lock within that time is still seen:
    /// the lock screen's field becoming active samples again (`refresh`).
    public static let trust = 1.0

    private var locked = false
    private var takenAt: Double?

    public init() {}

    /// - Parameters:
    ///   - now: a monotonic clock, in seconds.
    ///   - sample: asks the login session.
    public mutating func isLocked(now: Double, sample: () -> Bool) -> Bool {
        if !locked, let takenAt, now >= takenAt, now - takenAt < Self.trust { return false }
        return refresh(now: now, sample: sample)
    }

    /// Asks now: a field became active, or the system announced a lock or an unlock.
    @discardableResult
    public mutating func refresh(now: Double, sample: () -> Bool) -> Bool {
        locked = sample()
        takenAt = now
        return locked
    }
}

/// Limits the "Chinese input is paused" hint to one per activation of a text field.
public struct SecureInputHint: Sendable {
    private var shown = false

    public init() {}

    /// The field became active: the next secure key may show the hint again.
    public mutating func activated() { shown = false }

    /// True when the hint should be shown now; counts it as shown.
    public mutating func shouldShow(for decision: SecureContextPolicy.Decision) -> Bool {
        guard decision.showsPausedHint, !shown else { return false }
        shown = true
        return true
    }
}
