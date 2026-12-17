import Foundation
import RimeLingoCore

/// Opt-in diagnostics for the input path, off by default:
///   defaults write com.leelib.inputmethod.rimelingo RimeLingoDebugLog -bool YES
/// and restart the input method. Writes to ~/Library/Logs/RimeLingo/ime-debug.log. Records
/// event kinds, flags and text *lengths* only — never the characters typed (see docs/privacy.md).
/// Seven days after it was turned on the log turns itself off and its files are removed.
@MainActor
enum DebugLog {
    private static let switchKey = "RimeLingoDebugLog"
    private static let startKey = "RimeLingoDebugLogStart"
    private static let file = DebugLogFile(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/RimeLingo/ime-debug.log"))
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withTime, .withFractionalSeconds, .withColonSeparatorInTime]
        return formatter
    }()

    /// When the log was turned on, nil while it is off. The switch is read once per launch.
    private static var start: Date? = {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: switchKey) else {
            // Turned on again later, the log gets its full time.
            defaults.removeObject(forKey: startKey)
            return nil
        }
        if let start = defaults.object(forKey: startKey) as? Date { return start }
        let now = Date()
        defaults.set(now, forKey: startKey)
        return now
    }()

    static func write(_ message: @autoclosure () -> String) {
        guard let start else { return }
        let now = Date()
        guard !DebugLogFile.hasExpired(since: start, now: now) else { return turnOff() }
        file.append("\(formatter.string(from: now)) \(message())")
    }

    private static func turnOff() {
        start = nil
        UserDefaults.standard.removeObject(forKey: switchKey)
        UserDefaults.standard.removeObject(forKey: startKey)
        file.remove()
    }
}
