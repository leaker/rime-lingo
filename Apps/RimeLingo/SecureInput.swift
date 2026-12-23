import AppKit
import Carbon
import RimeLingoCore

/// Secure Event Input as it concerns one application. The system-wide flag alone would
/// pause Chinese input everywhere while any process keeps it on; see
/// `SecureContextPolicy.secureEventInputApplies`. Sampled at every call, never cached.
@MainActor
enum SecureInput {
    /// On, and it concerns the application with this bundle identifier.
    static func applies(to bundleID: String?) -> Bool {
        guard IsSecureEventInputEnabled() else { return false }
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
