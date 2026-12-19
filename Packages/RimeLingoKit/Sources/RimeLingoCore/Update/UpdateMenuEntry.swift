/// The update entry of the input menu. Its title follows the shared state, and choosing it
/// checks for an update or installs the one that is there, without opening Settings.
public struct UpdateMenuEntry: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Check now; a newer release is downloaded and installed right away.
        case check
        /// Install the staged release, or restart into the installed one, now.
        case install
    }

    public var title: String
    /// Nil while the entry only shows what is going on.
    public var action: Action?

    public init(title: String, action: Action?) {
        self.title = title
        self.action = action
    }

    /// `checking`: a check asked for from this menu has no answer yet. `working`: this
    /// process is checking, downloading or installing right now.
    public init(state: UpdateState, checking: Bool, working: Bool) {
        if checking {
            self.init(title: "正在检查更新…", action: nil)
            return
        }
        let release = state.release?.version
        switch state.phase {
        case .downloading where working:
            let percent = state.progress.map { "（\(Int(($0 * 100).rounded(.down)))%）" } ?? ""
            self.init(title: "正在下载更新\(release.map { " \($0)" } ?? "")…\(percent)", action: nil)
        // Waiting for the next pass (a download that failed, or automatic updates are
        // off): checking again picks the download up and installs once it is done.
        case .downloading:
            self.init(title: Self.updateNow(release), action: .check)
        case .ready:
            self.init(title: Self.updateNow(release), action: .install)
        case .installing where working:
            self.init(title: "正在安装更新\(release.map { " \($0)" } ?? "")…", action: nil)
        case .restartPending:
            self.init(title: Self.updateNow(state.installed?.version ?? release), action: .install)
        // An install no process is working on is a leftover; the next launch clears it.
        case .idle, .failed, .installing:
            self.init(title: "检查更新", action: .check)
        }
    }

    private static func updateNow(_ version: String?) -> String {
        version.map { "立即更新到 \($0)" } ?? "立即更新"
    }
}
