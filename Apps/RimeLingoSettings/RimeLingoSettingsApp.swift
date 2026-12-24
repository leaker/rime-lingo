import AppKit
import RimeLingoAI
import RimeLingoCore
import SwiftUI

@main
struct RimeLingoSettingsApp: App {
    @NSApplicationDelegateAdaptor(SettingsAppDelegate.self) private var appDelegate
    @State private var model = SettingsModel()
    @State private var selection: Pane? = LaunchOptions.pane ?? .overview

    init() {
        // The text areas hold JSON and YAML, where “curly” quotes and long dashes break the file.
        UserDefaults.standard.set(false, forKey: "NSAutomaticQuoteSubstitutionEnabled")
        UserDefaults.standard.set(false, forKey: "NSAutomaticDashSubstitutionEnabled")
        Self.recoverInterruptedUpdate()
        // The API key used to live in the login Keychain, which made macOS ask for the
        // password when the input method read it. It now lives in an owner-only file.
        let credentials = CredentialStore(account: "openai-compatible")
        credentials.migrateFromKeychain()
        credentials.bind(toAddress: RimeLingoFeatures.load(.standard).aiBaseURL)
        switch LaunchOptions.argument("--appearance") {
        case "dark": NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApplication.shared.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }

    var body: some Scene {
        Window(model.isDistributionBuild ? "灵译输入法设置" : "灵译输入法设置（开发版）", id: "main") {
            // The settings layout needs 900 × 620; onboarding sizes the window per step.
            RootView(selection: $selection)
                .environment(model)
                .task { appDelegate.model = model }
        }
        .defaultSize(width: 1080, height: 720)
        // A settings app must always open its window: never restore a "closed" state.
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .windowToolbarStyle(.unified)
        .commands {
            AboutCommands(selection: $selection)
            CommandGroup(replacing: .newItem) {}
            CommandMenu("输入法") {
                Button("重新应用全部设置") { Task { await model.deploy() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

/// The standard app menu and sidebar share navigation state, including a newly opened window.
private struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Binding var selection: Pane?

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于灵译输入法") {
                selection = .about
                openWindow(id: "main")
                NSApp.activate()
            }
        }
    }
}

extension RimeLingoSettingsApp {
    /// An update interrupted while replacing files may have left an input method that can
    /// no longer start and repair itself; this app then restores the previous version.
    /// The files it runs from are part of that bundle, so it starts over afterwards.
    static func recoverInterruptedUpdate() {
        guard let app = Locations.inputMethodApp, Bundle.main.bundleURL.path.hasPrefix(app.path + "/"),
              case .rolledBack = UpdateCoordinator.recoverAtLaunch(paths: .standard, bundle: app),
              (try? SystemProcessControl().relaunchAfterExit(pid: getpid(), bundle: Bundle.main.bundleURL, background: false)) != nil
        else { return }
        exit(0)
    }
}

/// Reopens the settings window when the Dock icon is clicked with no window open,
/// and quits when the last window closes (it is a single-window utility), or when the
/// downloads of translation models going on then are done.
final class SettingsAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: SettingsModel?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { sender.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !TranslationModelLibrary.shared.isDownloading
    }

    /// Closing the window right after a change must not lose it: text still being typed is
    /// saved, and what waits to be applied is handed over first. The input method goes on by
    /// itself once it was asked, so a few seconds are enough.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if TranslationModelLibrary.shared.isDownloading {
            switch askAboutDownload() {
            case .alertFirstButtonReturn:
                // Without a window the app goes on and quits when the download is over.
                sender.windows.filter { $0.isVisible || $0.isMiniaturized }.forEach { $0.close() }
                return .terminateCancel
            case .alertSecondButtonReturn: TranslationModelLibrary.shared.stopAll()
            default: return .terminateCancel
            }
        }
        NotificationCenter.default.post(name: .finishEditing, object: nil)
        model?.abandonValidation()
        guard let model, model.hasPendingChanges else { return .terminateNow }
        var answered = false
        let answer = {
            guard !answered else { return }
            answered = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task { await model.deploy(automatic: true); answer() }
        Task { try? await Task.sleep(for: .seconds(5)); answer() }
        return .terminateLater
    }

    @MainActor private func askAboutDownload() -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = "翻译模型还在下载"
        alert.informativeText = "可以关闭窗口让它继续下载，下载完会自动退出。现在停止的话，已下载的部分会保留，下次接着下载。"
        alert.addButton(withTitle: "关闭窗口，继续下载")
        alert.addButton(withTitle: "停止下载并退出")
        alert.addButton(withTitle: "取消")
        return alert.runModal()
    }
}

extension Notification.Name {
    /// Fields save what is typed in them now: the app is about to quit, or the page they are
    /// on is about to change.
    static let finishEditing = Notification.Name("com.leelib.rimelingo.settings.finishEditing")
}

extension View {
    /// Runs `body` when the window closes or the app quits. A field keeps the keyboard then,
    /// so waiting for it to lose the focus would drop what was typed last.
    func onClosing(_ body: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .finishEditing)) { _ in body() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in body() }
    }
}
