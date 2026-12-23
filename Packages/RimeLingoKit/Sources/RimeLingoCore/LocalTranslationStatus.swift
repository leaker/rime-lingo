public import Foundation

/// What the process that holds a local translation model is doing. The input method owns
/// that process; Settings shows this and may ask for a change.
public struct LocalTranslationStatus: Sendable, Equatable {
    public enum Phase: String, Sendable {
        /// There is no process and nothing in memory: the next translation loads the model first.
        case stopped
        /// The model is read from the disk, or makes its first translation, which is slower
        /// than every later one.
        case loading
        case ready
    }

    public var phase: Phase
    /// `LocalTranslationModel.id`; empty when stopped.
    public var model: String
    /// Stopped because `model` did not get loaded, not because anyone asked.
    public var failed: Bool

    public init(phase: Phase, model: String, failed: Bool = false) {
        self.phase = phase
        self.model = model
        self.failed = failed
    }

    public static let stopped = LocalTranslationStatus(phase: .stopped, model: "")

    // MARK: - Between the input method and Settings

    /// Posted by the input method after every change, and as the answer to a request.
    public static let changedNotification = Notification.Name("com.leelib.rimelingo.translationModel.changed")
    /// Posted by Settings.
    public static let requestNotification = Notification.Name("com.leelib.rimelingo.translationModel.request")

    /// What Settings may ask for. The status is reported after each of them.
    public enum Request: String, Sendable {
        case report, load, stop

        public var userInfo: [String: String] { ["request": rawValue] }

        public init?(userInfo: [AnyHashable: Any]?) {
            guard let value = userInfo?["request"] as? String else { return nil }
            self.init(rawValue: value)
        }
    }

    public var userInfo: [String: String] { ["phase": phase.rawValue, "model": model, "failed": failed ? "1" : ""] }

    public init?(userInfo: [AnyHashable: Any]?) {
        guard let phase = (userInfo?["phase"] as? String).flatMap(Phase.init), let model = userInfo?["model"] as? String else { return nil }
        self.init(phase: phase, model: model, failed: userInfo?["failed"] as? String == "1")
    }
}
