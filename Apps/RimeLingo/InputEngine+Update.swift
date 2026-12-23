import AppKit
import Carbon
import RimeLingoCore
@preconcurrency import UserNotifications

/// Automatic updates in the input method: a daily check of the public release manifest,
/// a background download, an in-place install when the user is idle, then a restart.
/// All decisions live in `UpdateCoordinator` (RimeLingoCore); this file only supplies what
/// the input method knows (is the user busy?) and does what only it can do (notify, quit).
/// Nothing typed is ever sent: the manifest and the archive are the only requests.
@MainActor
final class UpdateService {
    static let shared = UpdateService()
    /// One identifier for every update notification: each replaces the one before.
    private static let notificationID = "com.leelib.rimelingo.update"

    private let paths = InputEngine.shared.paths
    private let current = AppVersion.current()
    private let coordinator: UpdateCoordinator
    private var started = false
    private var running = false
    private var installTimer: Timer?
    /// "Install now" from Settings or the input menu: waives the 30 s idle rule until that
    /// install is over.
    private var installRequest = UserInstallRequest()
    private var announcedInstall = false
    /// "检查更新" from the input menu, until it is answered.
    private var menuCheck: MenuCheck?
    /// When the user started an update from the input menu: until it is installed, every
    /// failure since is told, the ones automatic updates keep quiet about included.
    private var menuRequest: Date?
    /// Whether this build updates itself by itself (a release build).
    private(set) var isEligible = false
    /// A development build in an Input Methods folder: only "check" and "install now"
    /// from Settings or the input menu do anything, and what they install is the latest release.
    private(set) var isManualOnly = false
    /// Installed where the updater cannot replace it.
    private var isMisplaced = false
    private var canUpdate: Bool { isEligible || isManualOnly }

    private struct MenuCheck {
        let asked: Date
        var started = false
    }

    private init() {
        coordinator = UpdateCoordinator(paths: paths, bundle: Bundle.main.bundleURL,
                                        bundleID: Bundle.main.bundleIdentifier ?? RimeLingoInstallations.bundleID,
                                        current: current)
    }

    func start() {
        guard !started else { return }
        started = true
        // From the start: a click on a notification posted before a restart lands here too.
        UNUserNotificationCenter.current().delegate = UpdateNotificationDelegate.shared
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init(UpdateNotifications.check), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { UpdateService.shared.pass(force: true) }
        }
        center.addObserver(forName: .init(UpdateNotifications.install), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { UpdateService.shared.installNow() }
        }
        Task {
            await coordinator.setOnChange {
                DistributedNotificationCenter.default().postNotificationName(
                    .init(UpdateNotifications.changed), object: nil, userInfo: nil, deliverImmediately: true)
            }
            switch await coordinator.eligibility() {
            case .eligible: isEligible = true
            case .manualOnly: isManualOnly = true
            case .unsupportedLocation: isMisplaced = true
            case .notConfigured, .developmentBuild: break
            }
            if let name = Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String, InputMenuName.changed(to: name) {
                await Task.detached { try? InputMenuName.restartMenu() }.value
            }
            let relaunched = await coordinator.confirmRelaunch()
            let upgraded = await coordinator.recordLaunch()
            if let relaunched {
                // This process is the new version, started by the relaunch helper. Register
                // the bundle again so the input source keeps pointing at it; this neither
                // enables nor selects anything.
                TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
                InputEngine.shared.logger.info("updated to \(relaunched, privacy: .public)")
            }
            // However it got here: the updater, Settings, the input menu or a disk image.
            if let version = relaunched ?? upgraded { say("灵译输入法已更新到 \(version)") }
            await reportFailure()
            scheduleInstall()
        }
    }

    /// Hourly and shortly after launch; the coordinator checks at most once a day. `force`
    /// is the user's "check now", from Settings or the input menu.
    func pass(force: Bool = false) {
        guard started, isEligible || (isManualOnly && force), !running else { return }
        running = true
        let menu = force ? menuCheck : nil
        if menu != nil { menuCheck?.started = true }
        Task {
            defer {
                running = false
                afterPass()
            }
            let state = await Task.detached(priority: .utility) { [coordinator] in
                await coordinator.check(force: force)
            }.value
            if let menu { await answer(menu, state) }
            _ = await Task.detached(priority: .utility) { [coordinator] in
                await coordinator.downloadIfNeeded(userRequested: force)
            }.value
            await reportFailure()
        }
    }

    private func afterPass() {
        scheduleInstall()
        if resumeMenuCheck() { return }
        // Someone is waiting for this update: install now, not at the next tick.
        if installRequest.isActive { attemptInstall() }
    }

    /// A check asked for from the menu while this process was busy runs once it is free.
    private func resumeMenuCheck() -> Bool {
        guard let menuCheck, !menuCheck.started else { return false }
        pass(force: true)
        return true
    }

    private func installNow() {
        guard started, canUpdate else { return }
        installRequest.make()
        scheduleInstall()
        attemptInstall()
    }

    /// While an update is staged, look every 10 s for a moment in which nothing is interrupted.
    private func scheduleInstall() {
        let phase = UpdateState.load(paths).phase
        // A development build installs only what the user asked it to install; the restart
        // after that install waits for a quiet moment like any other.
        let wanted = isEligible || (isManualOnly && (installRequest.isActive || phase == .restartPending))
        guard wanted, phase == .ready || phase == .restartPending else {
            installTimer?.invalidate()
            installTimer = nil
            return
        }
        guard installTimer == nil else { return }
        let timer = Timer(timeInterval: 10, repeats: true) { _ in
            MainActor.assumeIsolated { UpdateService.shared.attemptInstall() }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        installTimer = timer
    }

    private func attemptInstall() {
        guard !running else { return }
        let userRequested = installRequest.isActive
        let idle = InputEngine.shared.updateIdleSnapshot()
        // Decided here as well, so that a busy user costs no file access at all.
        guard idle.allowsInstall(userRequested: userRequested) else { return }
        running = true
        Task {
            defer {
                running = false
                _ = resumeMenuCheck()
            }
            let outcome = await Task.detached(priority: .utility) { [coordinator] in
                await coordinator.installIfReady(idle: idle, userRequested: userRequested)
            }.value
            installRequest.settle(outcome)
            switch outcome {
            case let .installed(version):
                menuRequest = nil
                if !announcedInstall {
                    announcedInstall = true
                    DistributedNotificationCenter.default().postNotificationName(
                        .init(UpdateNotifications.installed), object: nil, userInfo: ["version": version], deliverImmediately: true)
                }
                // The install took a moment: restart only if the user still is idle by the
                // rule the install started under (30 s without a key unless they asked for
                // it). Otherwise the timer comes back here; the new files stay in place.
                guard InputEngine.shared.updateIdleSnapshot().allowsInstall(userRequested: userRequested) else { return }
                // Quit only once the helper that brings this process back is running.
                guard await coordinator.relaunch(pid: getpid(), background: true) else {
                    InputEngine.shared.logger.error("update installed but the relaunch helper did not start")
                    return
                }
                InputEngine.shared.logger.info("restarting into \(version, privacy: .public)")
                LiveResume.save(InputEngine.shared.liveTarget)
                NSApp.terminate(nil)
            case .failed:
                await reportFailure()
                scheduleInstall()
            case .notReady:
                menuRequest = nil
                scheduleInstall()
            case .deferred:
                break
            }
        }
    }

    // MARK: - Input menu

    /// The update entry of the input menu; nil for a build that has no updates at all.
    var menuEntry: UpdateMenuEntry? {
        guard started else { return nil }
        if isMisplaced { return .manualDownload }
        guard canUpdate else { return nil }
        return UpdateMenuEntry(state: UpdateState.load(paths), checking: menuCheck != nil, working: running)
    }

    /// The entry was chosen. What it does is decided again now: the state may have moved
    /// on while the menu was open.
    func performMenuEntry() {
        switch menuEntry?.action {
        case .check?:
            guard menuCheck == nil else { return }
            menuCheck = MenuCheck(asked: Date())
            // Returns at once while another pass runs; that pass starts this one when it ends.
            pass(force: true)
        case .install?:
            menuRequest = Date()
            installNow()
        case .showDownload?:
            RimeLingoInputController.openSettings(pane: "overview")
        case nil:
            break
        }
    }

    /// Says what the check from the input menu found. A newer release is what the user
    /// asked for: it installs as soon as it is here, without the 30 s idle rule (never
    /// while something is being typed), and the restarted input method says it is updated.
    private func answer(_ check: MenuCheck, _ state: UpdateState) async {
        menuCheck = nil
        guard let result = UpdateCheckResult(state, asked: check.asked) else {
            return say("没有查到结果", body: "请稍后再试。", inline: "没有查到更新结果，请稍后再试")
        }
        switch result {
        case let .available(version):
            menuRequest = check.asked
            installRequest.make()
            say(isManualOnly ? "正在换成正式版 \(version)" : "正在更新到 \(version)",
                body: "下载完成后自动安装并重新启动输入法，不会打断正在输入的内容。")
        case .restartPending:
            // The new version is on disk: the restart follows at once and announces it.
            menuRequest = check.asked
            installRequest.make()
        case .upToDate:
            say(result.title(current: current, developmentBuild: isManualOnly))
        case let .failed(failure):
            await coordinator.acknowledgeFailure()
            let title = result.title(current: current, developmentBuild: isManualOnly)
            let reason = failure.errorDescription ?? failure.code
            say(title, body: reason, inline: "\(title)：\(reason)")
        }
    }

    // MARK: - Notifications

    private func reportFailure() async {
        // An update the user started from the input menu: whatever went wrong since is told.
        if let since = menuRequest, let failure = UpdateCheckResult.failure(in: UpdateState.load(paths), since: since) {
            menuRequest = nil
            installRequest.settle(.failed(failure))
            await coordinator.acknowledgeFailure()
            InputEngine.shared.logger.error("update failed: \(failure.code, privacy: .public)")
            let reason = failure.errorDescription ?? failure.code
            return say(failure.noticeTitle, body: reason, inline: failure.statusLine)
        }
        guard let failure = await coordinator.takeFailureNotice() else { return }
        InputEngine.shared.logger.error("update failed: \(failure.code, privacy: .public)")
        let reason = failure.errorDescription ?? failure.code
        say(failure.noticeTitle, body: reason, inline: failure.statusLine)
    }

    /// Tells the user what they asked about or are waiting for: a banner, or the panel at
    /// the caret when the system will not put one on screen. `inline` is the panel's text.
    private func say(_ title: String, body: String? = nil, inline: String? = nil) {
        Task {
            guard await !notify(title: title, body: body) else { return }
            InputEngine.shared.showNotice(inline ?? title)
        }
    }

    /// Posts a notification and returns whether the system shows it on screen. Asks for
    /// permission the first time: banners need an explicit grant. Builds before 0.2.11 had
    /// only a provisional one, which files notifications quietly in Notification Center.
    @discardableResult
    private func notify(title: String, body: String?) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        if let body { content.body = body }
        do {
            try await center.add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil))
        } catch {
            return false
        }
        let settings = await center.notificationSettings()
        return settings.alertSetting == .enabled && settings.alertStyle != .none
    }
}

extension InputEngine {
    func checkForAppUpdate() { UpdateService.shared.pass() }
}

/// Opens the overview in Settings when a notification is clicked, and shows them as
/// banners in any case (the input method never is the active app, but should it be).
final class UpdateNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = UpdateNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { RimeLingoInputController.openSettings(pane: "overview") }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
