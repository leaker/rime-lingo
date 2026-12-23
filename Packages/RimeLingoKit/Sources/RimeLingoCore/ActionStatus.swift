/// Where the things Settings asks to be done stand: applying settings, importing from
/// 鼠须管, syncing. Each has its own result, so one succeeding never hides that another
/// failed, and what failed is what gets tried again.
public struct ActionStatus: Equatable, Sendable {
    /// In the order a failure is shown.
    public enum Action: CaseIterable, Equatable, Sendable {
        case apply, importSetup, sync
    }

    public enum Shown: Equatable, Sendable {
        case idle
        case running(Action)
        case failed(Action, String)
        case done(Action)
    }

    private var running: Set<Action> = []
    /// Running for longer than expected; the answer is still awaited.
    private var slow: Set<Action> = []
    private var failures: [Action: String] = [:]
    private var succeeded: Set<Action> = []
    private var latest: Action?

    public init() {}

    public func isRunning(_ action: Action) -> Bool { running.contains(action) }
    public var isBusy: Bool { !running.isEmpty }
    public func failure(_ action: Action) -> String? { failures[action] }
    public func hasSucceeded(_ action: Action) -> Bool { succeeded.contains(action) }

    public mutating func begin(_ action: Action) {
        running.insert(action)
        slow.remove(action)
        failures[action] = nil
    }

    public mutating func markSlow(_ action: Action) {
        if running.contains(action) { slow.insert(action) }
    }

    /// `failure` nil means it worked.
    public mutating func finish(_ action: Action, failure: String? = nil) {
        running.remove(action)
        slow.remove(action)
        if let failure {
            failures[action] = failure
            succeeded.remove(action)
            return
        }
        failures[action] = nil
        succeeded.insert(action)
        latest = action
        // An import that worked has applied everything on the way.
        if action == .importSetup {
            failures[.apply] = nil
            succeeded.insert(.apply)
        }
    }

    public var shown: Shown {
        if let action = Action.allCases.first(where: running.contains) { return .running(action) }
        for action in Action.allCases {
            if let message = failures[action] { return .failed(action, message) }
        }
        return latest.map(Shown.done) ?? .idle
    }

    public func runningText(_ action: Action) -> String {
        let verb = switch action {
        case .apply: "应用"
        case .importSetup: "导入"
        case .sync: "同步"
        }
        return slow.contains(action) ? "仍在\(verb)，请稍候…" : "正在\(verb)…"
    }

    public static func failureTitle(_ action: Action) -> String {
        switch action {
        case .apply: "应用失败"
        case .importSetup: "导入失败"
        case .sync: "同步失败"
        }
    }

    public static func doneTitle(_ action: Action) -> String {
        switch action {
        case .apply: "已生效"
        case .importSetup: "已导入"
        case .sync: "已同步"
        }
    }
}

/// What Settings does when the input method has not answered a request in the usual time.
public enum UnansweredRequest: Equatable, Sendable {
    /// It reported that it has the request: it is still working, the answer will come.
    case keepWaiting
    /// Not a word from it: the request may never have arrived, so it can be asked again.
    case giveUp

    public init(acknowledged: Bool) { self = acknowledged ? .keepWaiting : .giveUp }
}
