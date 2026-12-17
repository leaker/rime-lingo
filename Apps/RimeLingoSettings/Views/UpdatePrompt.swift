import RimeLingoCore
import SwiftUI

/// What the alert after "check for updates" says.
enum UpdatePrompt: Equatable {
    case result(UpdateCheckResult)
    /// The input method did not answer in time.
    case noAnswer

    var isAvailable: Bool {
        if case .result(.available) = self { return true }
        return false
    }
}

extension View {
    /// Answers the user's "check for updates" in an alert, on whichever page they are by then.
    func updatePromptHost(_ model: SettingsModel) -> some View {
        modifier(UpdatePromptHost(model: model))
    }
}

private struct UpdatePromptHost: ViewModifier {
    let model: SettingsModel

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(get: { model.updatePrompt != nil }, set: { if !$0 { model.dismissUpdatePrompt() } }),
                      presenting: model.updatePrompt) { prompt in
            if prompt.isAvailable {
                Button("立即更新") { model.installWhenReady() }
                    .keyboardShortcut(.defaultAction)
                Button("稍后", role: .cancel) {}
            } else {
                Button("好") {}
                    .keyboardShortcut(.defaultAction)
            }
        } message: { prompt in
            if let message = message(prompt) { Text(message) }
        }
    }

    private var isDevelopmentBuild: Bool { !model.isDistributionBuild }

    private var title: String {
        switch model.updatePrompt {
        case nil: ""
        case .result(.upToDate): "灵译输入法 \(model.currentVersion.string) 已是最新版本"
        case let .result(.available(version)): isDevelopmentBuild ? "可以换成正式版 \(version)" : "发现新版本 \(version)"
        case let .result(.restartPending(version)): "\(version.isEmpty ? "新版本" : version) 已安装"
        case .result(.failed(.unsupportedSystem)): "新版本不支持这台 Mac 的系统"
        case .result(.failed): "更新没有成功"
        case .noAnswer: "没有查到结果"
        }
    }

    private func message(_ prompt: UpdatePrompt) -> String? {
        switch prompt {
        case .result(.upToDate): return nil
        case .result(.available):
            let current = "当前版本是 \(model.currentVersion.string)\(isDevelopmentBuild ? " 开发版" : "")。安装不会打断正在输入的内容。"
            // "Later" does not mean never while automatic updates are on.
            return model.updateState.automaticUpdates && !isDevelopmentBuild ? current + "选「稍后」的话，会在空闲时自动安装。" : current
        case .result(.restartPending): return "输入法会在空闲时重新启动，换到新版本。"
        case let .result(.failed(failure)): return failure.errorDescription ?? failure.code
        case .noAnswer: return "输入法没有回应，请稍后再试。"
        }
    }
}
