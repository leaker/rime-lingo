public import Foundation

/// Live translation carried over the restart that finishes an update. The mode is memory
/// only; without this it would be off all of a sudden, and the next words would go into the
/// app untranslated. Any other restart starts with the mode off, as before.
public struct LiveResume: Codable, Equatable, Sendable {
    /// A restart takes seconds: an older note belongs to a restart that never came.
    public static let validity: TimeInterval = 120
    static let key = "live.resume"

    public var target: TranslationTarget
    public var at: Date

    /// Leaves the note for the next launch, or takes back an earlier one when the mode is off.
    public static func save(_ target: TranslationTarget?, in defaults: UserDefaults = .standard, now: Date = Date()) {
        guard let target, let data = try? JSONEncoder().encode(LiveResume(target: target, at: now)) else {
            return defaults.removeObject(forKey: key)
        }
        defaults.set(data, forKey: key)
    }

    /// The language to go on with. The note is used up by this, whatever it says.
    public static func take(from defaults: UserDefaults = .standard, now: Date = Date()) -> TranslationTarget? {
        guard let data = defaults.data(forKey: key) else { return nil }
        defaults.removeObject(forKey: key)
        guard let note = try? JSONDecoder().decode(LiveResume.self, from: data),
              (0...validity).contains(now.timeIntervalSince(note.at)) else { return nil }
        return note.target
    }
}
