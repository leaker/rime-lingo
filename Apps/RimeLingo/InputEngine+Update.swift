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
    private let coordinator: UpdateCoordinator
    private var started = false
    private var running = false
    private var installTimer: Timer?
    /// "Install now" from Settings: waives the 30 s idle rule until that install is over.
    private var installRequest = UserInstallRequest()
    private var announcedInstall = false
    /// Whether this build updates itself by itself (a release build).
    private(set) var isEligible = false
    /// A development build in an Input Methods folder: only "check" and "install now"
    /// from Settings do anything, and what they install is the latest release.
    private(set) var isManualOnly = false
    private var canUpdate: Bool { isEligible || isManualOnly }

    private init() {
        coordinator = UpdateCoordinator(paths: paths, bundle: Bundle.main.bundleURL,
                                        bundleID: Bundle.main.bundleIdentifier ?? RimeLingoInstallations.bundleID,
                                        current: .current())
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
            case .notConfigured, .developmentBuild, .unsupportedLocation: break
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
            // However it got here: the updater, Settings or a disk image.
            if let version = relaunched ?? upgraded { say("灵译输入法已更新到 \(version)") }
            await reportFailure()
            scheduleInstall()
        }
    }

    /// Hourly and shortly after launch; the coordinator checks at most once a day.
    func pass(force: Bool = false) {
        guard started, isEligible || (isManualOnly && force), !running else { return }
        running = true
        Task {
            defer { running = false }
            await Task.detached(priority: .utility) { [coordinator] in
                await coordinator.check(force: force)
                await coordinator.downloadIfNeeded(userRequested: force)
            }.value
            await reportFailure()
            scheduleInstall()
        }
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
            defer { running = false }
            let outcome = await Task.detached(priority: .utility) { [coordinator] in
                await coordinator.installIfReady(idle: idle, userRequested: userRequested)
            }.value
            installRequest.settle(outcome)
            switch outcome {
            case let .installed(version):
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
                NSApp.terminate(nil)
            case .failed:
                await reportFailure()
                scheduleInstall()
            case .notReady:
                scheduleInstall()
            case .deferred:
                break
            }
        }
    }

    private func reportFailure() async {
        guard let failure = await coordinator.takeFailureNotice() else { return }
        InputEngine.shared.logger.error("update failed: \(failure.code, privacy: .public)")
        Task { await notify(title: "灵译输入法更新失败", body: failure.errorDescription) }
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

    /// The input menu entry, shown only when there is something to see in Settings.
    var menuTitle: String? {
        guard isEligible else { return nil }
        let state = UpdateState.load(paths)
        if state.phase == .ready, let release = state.release {
            return String(localized: "更新 \(release.version) 已就绪，空闲时自动安装")
        }
        if state.phase == .failed, let failure = state.failure?.failure, failure.notificationThreshold > 0 {
            return String(localized: "更新失败，查看详情…")
        }
        return nil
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
