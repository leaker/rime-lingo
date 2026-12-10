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

    /// The application the window server names for Secure Event Input; nil when it names
    /// none or that process has no bundle identifier.
    private static func ownerBundleID() -> String? {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }
}
