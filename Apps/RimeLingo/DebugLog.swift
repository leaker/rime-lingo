import Foundation
import RimeLingoCore

/// Diagnostics for the input path, kept for seven days in ~/Library/Logs/RimeLingo
/// (`DebugLogFiles`) so that a problem can be looked into after it happened. Records event
/// kinds, flags, application identifiers and text *lengths* only — never the characters
/// typed. Nothing leaves the Mac unless the user sends it from Settings. To turn it off:
///   defaults write com.leelib.inputmethod.rimelingo RimeLingoDebugLog -bool NO
/// and restart the input method; what was recorded before is then removed.
@MainActor
enum DebugLog {
    /// Read once per launch, at the first event.
    private static let isOn: Bool = {
        let isOn = UserDefaults.standard.object(forKey: "RimeLingoDebugLog") as? Bool ?? true
        if !isOn {
            let files = DebugLogFiles(directory: RimeLingoPaths.standard.logDir)
            DispatchQueue.global(qos: .utility).async { files.removeAll() }
        }
        return isOn
    }()
    private static let writer: Writer = {
        let writer = Writer(directory: RimeLingoPaths.standard.logDir)
        let system = ProcessInfo.processInfo.operatingSystemVersion
        writer.append("launch version=\(AppVersion.current()) macOS=\(system.majorVersion).\(system.minorVersion).\(system.patchVersion) utcOffset=\(TimeZone.current.secondsFromGMT())")
        return writer
    }()

    static func write(_ message: @autoclosure () -> String) {
        guard isOn else { return }
        writer.append(message())
    }

    /// Off the main thread: a key press never waits for the disk. One serial queue keeps the order.
    private final class Writer: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.leelib.rimelingo.debug-log", qos: .utility)
        /// Touched on `queue` only.
        private var files: DebugLogFiles

        init(directory: URL) { files = DebugLogFiles(directory: directory) }

        func append(_ message: String) {
            let now = Date()
            queue.async { self.files.append(message, at: now) }
        }
    }
}
