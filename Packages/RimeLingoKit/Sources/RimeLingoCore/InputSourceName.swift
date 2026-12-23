public import Foundation

/// What the input menu and System Settings call the input source: the input method carries
/// a Chinese and an English name (InfoPlist.strings), and the system picks by its languages.
public enum InputSourceName {
    public static func shown(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        // English only when it is listed with Simplified Chinese not ahead of it; Chinese is
        // the development language, so it is also what every other list gets.
        let first = preferredLanguages.first { $0.hasPrefix("en") || $0.hasPrefix("zh-Hans") }
        return first?.hasPrefix("en") == true ? "RimeLingo" : "灵译输入法"
    }
}
