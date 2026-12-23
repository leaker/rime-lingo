import Foundation
import RimeLingoCore

/// Diagnostics for the input path, kept for seven days in ~/Library/Logs/RimeLingo
/// (`DebugLogFiles`) so that a problem can be looked into after it happened. Records event
/// kinds, flags, application identifiers and text *lengths* only — never the characters
/// typed. Nothing leaves the Mac unless the user sends it from Settings, where it can also be
/// turned off; what was recorded before is then removed. (The defaults key of earlier versions,
/// `RimeLingoDebugLog -bool NO`, still turns it off.)
@MainActor
enum DebugLog {
    private static let isRefused = UserDefaults.standard.object(forKey: "RimeLingoDebugLog") as? Bool == false

    /// From features.json; the first events of a launch come after it was read.
    static var isEnabled = true {
        didSet { if !isOn, oldValue != isEnabled || isRefused { writer.removeAll() } }
    }
    private static var isOn: Bool { isEnabled && !isRefused }
    private static let writer: Writer = {
        let writer = Writer(directory: RimeLingoPaths.standard.logDir)
        guard isOn else { return writer }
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

        func removeAll() { queue.async { self.files.removeAll() } }
    }
}
