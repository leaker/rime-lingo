import AppKit
import Carbon
import RimeLingoCore

/// Secure Event Input as it concerns one application, when the user has it followed
/// (`pausesChinese`). The system-wide flag alone would pause Chinese input everywhere
/// while any process keeps it on; see `SecureContextPolicy.secureEventInputApplies`.
/// Sampled at every call, never cached.
@MainActor
enum SecureInput {
    /// `secure_input/pause_chinese`: Secure Event Input pauses Chinese input in the
    /// application it is put down to. Off unless the user turns it on. The flag says
    /// little about the field being typed in: the window server puts it down to whichever
    /// application was in front when any process turned it on (a browser driven in the
    /// background that fills a password field), and an application may keep it long
    /// after its password field lost focus. The lock screen and the authentication
    /// surfaces do not hang on it (`ScreenLock`, `SecureContextPolicy.secureClients`).
    /// Password fields in applications do when RimeLingo is the only enabled input
    /// source: with a Latin keyboard enabled the system switches to it there, without
    /// one their keys arrive here and Chinese mode composes in them unless this is on.
    static var pausesChinese = false

    /// Followed, on, and it concerns the application with this bundle identifier.
    static func applies(to bundleID: String?) -> Bool {
        guard pausesChinese, IsSecureEventInputEnabled() else { return false }
        return SecureContextPolicy.secureEventInputApplies(ownerBundleID: ownerBundleID(), clientBundleID: bundleID)
    }

    /// On, and it concerns the frontmost application: for the moments without an
    /// active field to ask.
    static var appliesToFrontmostApplication: Bool {
        applies(to: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    /// The name, as shown to the user, of the application the window server names for
    /// Secure Event Input; see `ownerDescription` for what that naming means.
    static var ownerName: String? {
        ownerPID().flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName }
    }

    /// For the debug log: the bundle identifier the window server names for Secure Event
    /// Input, "pid <n>" for a process without one, "none" when it names none. It names the
    /// frontmost application, not necessarily the process that turned the flag on (a
    /// headless browser filling a password field shows as whichever app is in front).
    static var ownerDescription: String {
        guard let pid = ownerPID() else { return "none" }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "pid \(pid)"
    }

    /// The application the window server names for Secure Event Input; nil when it names
    /// none or that process has no bundle identifier.
    private static func ownerBundleID() -> String? {
        ownerPID().flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
    }

    private static func ownerPID() -> pid_t? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        return pid
    }
}

/// Whether the screen is locked, from the login session ("CGSSessionScreenIsLocked", an
/// undocumented key that loginwindow sets; absent while unlocked). Every field is a
/// secure context while it is: the lock screen must take the password as typed whichever
/// program draws it, also with RimeLingo as the only enabled input source and Secure
/// Event Input not followed.
@MainActor
enum ScreenLock {
    private static var state = ScreenLockSample()
    private static var observing = false

    static var isLocked: Bool { state.isLocked(now: now, sample: sample) }

    /// A field became active: the lock screen's own field is one such moment.
    static func refresh() { state.refresh(now: now, sample: sample) }

    /// Samples again when loginwindow announces a lock or an unlock. The announcements
    /// only bring the next sample forward; the state itself always comes from the session.
    /// The debug log gets both, so that a report can tell whether the two agree.
    static func observe() {
        guard !observing else { return }
        observing = true
        for (name, word) in [("com.apple.screenIsLocked", "locked"), ("com.apple.screenIsUnlocked", "unlocked")] {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    refresh()
                    DebugLog.write("screen lock announced=\(word) session=\(isLocked ? "locked" : "unlocked")")
                }
            }
        }
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    private static func sample() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
