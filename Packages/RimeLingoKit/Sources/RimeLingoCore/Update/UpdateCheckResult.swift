public import Foundation

/// What the user is told after "check for updates". The input method does the checking and
/// answers through the shared `UpdateState`; this reads the answer out of it.
public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate
    /// Found; downloading or ready to install.
    case available(version: String)
    /// Being installed or on disk already; the input method still has to restart.
    case restartPending(version: String)
    case failed(UpdateFailure)

    /// Nil while `state` does not yet hold the answer to a check asked for at `asked`.
    public init?(_ state: UpdateState, asked: Date) {
        // The state is stored with whole seconds.
        let asked = Date(timeIntervalSince1970: asked.timeIntervalSince1970.rounded(.down))
        if let failure = Self.failure(in: state, since: asked) {
            self = .failed(failure)
            return
        }
        let checked = state.lastCheck.map { $0 >= asked } ?? false
        switch state.phase {
        case .installing:
            self = .restartPending(version: state.release?.version ?? "")
        case .restartPending:
            self = .restartPending(version: state.installed?.version ?? "")
        // A download that is already running is an answer too: a second check is not started then.
        case .downloading:
            self = .available(version: state.release?.version ?? "")
        case .ready where checked:
            self = .available(version: state.release?.version ?? "")
        case .idle where checked:
            self = .upToDate
        case .ready, .idle, .failed:
            return nil
        }
    }

    /// The failure recorded at or after `date`, nil for an older one.
    public static func failure(in state: UpdateState, since date: Date) -> UpdateFailure? {
        guard let record = state.failure, record.at.timeIntervalSince1970 >= date.timeIntervalSince1970.rounded(.down) else { return nil }
        return record.failure
    }
}

extension UpdateCheckResult {
    /// The headline of the answer, the same in Settings' alert and in the input method's
    /// notification. `developmentBuild`: any release replaces the running build.
    public func title(current: AppVersion, developmentBuild: Bool) -> String {
        switch self {
        case .upToDate: "灵译输入法 \(current.string) 已是最新版本"
        case let .available(version): developmentBuild ? "可以换成正式版 \(version)" : "发现新版本 \(version)"
        case let .restartPending(version): version.isEmpty ? "新版本已安装" : "\(version) 已安装"
        case .failed(.unsupportedSystem): "新版本不支持这台 Mac 的系统"
        case .failed: "更新没有成功"
        }
    }
}
