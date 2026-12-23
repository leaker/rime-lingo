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

extension UpdateState {
    /// How long after a check its answer still counts as today's: automatic checks run once
    /// a day, and one that finds no network leaves no trace but the age of the last one.
    static let checkStaysCurrent: TimeInterval = 48 * 3600

    /// What Settings says about the updater while nothing it was asked for is going on.
    /// `developmentBuild`: only installs what the user fetches by hand.
    public func statusText(developmentBuild: Bool, now: Date = Date()) -> String? {
        let version = release?.version ?? "新版本"
        return switch phase {
        case .downloading:
            // Without a number nothing is being transferred: the last try was cut off, or
            // the download is still to come.
            progress.map { "正在下载 \(version)（\(Int(($0 * 100).rounded(.down)))%）" }
                ?? (automaticUpdates && !developmentBuild
                    ? "\(version) 还没有下载完，稍后自动重试；也可以点「检查更新」马上下载"
                    : "发现 \(version)，点「检查更新」开始下载")
        case .ready where developmentBuild: "正式版 \(version) 已就绪，点「立即安装」"
        case .ready where automaticUpdates: "\(version) 已就绪，空闲时自动安装"
        case .ready: "\(version) 已就绪，点「立即安装」"
        case .installing: "正在安装…"
        case .restartPending: "\(installed?.version ?? "新版本") 已安装，等待输入法重新启动"
        case .idle, .failed:
            if let lastCheck, !developmentBuild {
                now.timeIntervalSince(lastCheck) < Self.checkStaysCurrent
                    ? "已是最新版本"
                    : automaticUpdates ? "之后没有连上更新服务器，请检查网络后点「检查更新」" : "自动更新已关闭，点「检查更新」看有没有新版本"
            } else {
                nil
            }
        }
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
