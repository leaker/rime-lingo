public import Foundation

/// Asks the running input method to do what only it can (it holds the user dictionaries
/// open) and waits for the answer, the way Settings does.
@MainActor
public struct InputMethodRequest {
    public static let reload = Notification.Name("com.leelib.rimelingo.reload")
    public static let result = Notification.Name("com.leelib.rimelingo.deploy.result")
    public static let progress = Notification.Name("com.leelib.rimelingo.deploy.progress")

    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    let center: NotificationCenter
    let acknowledgeWithin: TimeInterval
    let isRunning: () -> Bool

    public init(center: NotificationCenter = DistributedNotificationCenter.default(),
                acknowledgeWithin: TimeInterval = 30, isRunning: @escaping () -> Bool) {
        self.center = center
        self.acknowledgeWithin = acknowledgeWithin
        self.isRunning = isRunning
    }

    /// Posts without waiting: the input method reloads what another process deployed.
    public static func notifyReload() {
        DistributedNotificationCenter.default().postNotificationName(reload, object: nil)
    }

    /// `mode` is "sync" or "import". Once the input method has said it has the request the
    /// wait lasts as long as the work does.
    public func perform(mode: String) throws {
        final class Answer: @unchecked Sendable {
            var received = false
            var ok: Bool?
            var message: String?
        }
        let answer = Answer()
        let request = UUID().uuidString
        let tokens = [
            center.addObserver(forName: Self.progress, object: nil, queue: nil) { note in
                if note.userInfo?["request"] as? String == request { answer.received = true }
            },
            center.addObserver(forName: Self.result, object: nil, queue: nil) { note in
                guard note.userInfo?["request"] as? String == request else { return }
                answer.message = note.userInfo?["message"] as? String
                answer.ok = note.userInfo?["ok"] as? Bool ?? false
            },
        ]
        defer { tokens.forEach(center.removeObserver) }
        let info = ["request": request, "mode": mode]
        if let distributed = center as? DistributedNotificationCenter {
            distributed.postNotificationName(Self.reload, object: nil, userInfo: info, deliverImmediately: true)
        } else {
            center.post(name: Self.reload, object: nil, userInfo: info)
        }
        let asked = Date()
        while answer.ok == nil {
            if !isRunning() { throw Failure(description: "the input method quit before it finished") }
            if !answer.received, Date().timeIntervalSince(asked) > acknowledgeWithin {
                throw Failure(description: "the input method did not answer")
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        if answer.ok != true { throw Failure(description: answer.message ?? "the input method reported a failure") }
    }
}
