import AppKit
import RimeLingoCore
import SwiftUI

/// Sends the diagnostic report to the developer. It says what is in it, lets the user
/// describe the problem and, once sent, shows the code to pass on.
struct SendDiagnosticsSheet: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sending: Task<Void, Never>?
    @State private var code: String?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let code { sent(code) } else { form }
        }
        .padding(24)
        .frame(width: 480)
        .interactiveDismissDisabled(sending != nil)
        .onDisappear { sending?.cancel() }
    }

    private func header(_ title: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Theme.accentText)
            Text(title).font(.title3.weight(.semibold))
        }
    }

    /// Kept by the model until it is sent: closing the sheet must not lose it.
    private var note: String {
        get { model.diagnosticsNote }
        nonmutating set { model.diagnosticsNote = String(newValue.prefix(Diagnostics.maximumNoteLength)) }
    }

    @ViewBuilder private var form: some View {
        // Read the switch so that the list follows it.
        let logging = model.features.debugLog
        header("发送诊断信息给开发者", symbol: "paperplane.fill")
        VStack(alignment: .leading, spacing: 6) {
            Text("遇到了什么问题？（可选）").font(.callout)
            TextField("", text: Binding(get: { note }, set: { note = $0 }), prompt: Text("大概几点、在哪个应用、做了什么；需要回复的话请留下联系方式"), axis: .vertical)
                .lineLimit(4...8)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("问题描述")
                .disabled(sending != nil)
        }
        Text(Diagnostics(paths: model.paths).disclosure + (logging ? "" : "想带上日志，先在「概览」页底部打开「保留最近 7 天的诊断日志」，再重现一次问题。") + "服务器保存 30 天后自动删除；上面写的问题描述会同时通过 Telegram 通知开发者。想先看看内容，可以用「概览」页底部的「导出诊断信息…」。")
            .font(.callout).foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        if let failure {
            Label(failure, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            if sending != nil { ProgressView().controlSize(.small) }
            Spacer()
            Button("取消", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(sending == nil ? "发送" : "正在发送…") { send() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(sending != nil)
        }
    }

    @ViewBuilder private func sent(_ code: String) -> some View {
        header("已发送", symbol: "checkmark.circle.fill")
        Text("把这个编号告诉开发者，就能找到你发送的内容：").font(.callout)
        HStack(spacing: 12) {
            Text(code).font(.title2.monospaced().weight(.semibold)).textSelection(.enabled)
            Button("拷贝") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
            }
        }
        HStack {
            Spacer()
            Button("完成") { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    private func send() {
        failure = nil
        let report = Diagnostics(paths: model.paths), note = note
        sending = Task {
            defer { sending = nil }
            do {
                let zip = try await Task.detached(priority: .userInitiated) {
                    let file = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-report-\(UUID().uuidString).zip")
                    defer { try? FileManager.default.removeItem(at: file) }
                    try report.export(to: file, note: note)
                    return try Data(contentsOf: file)
                }.value
                try Task.checkCancellation()
                code = try await DiagnosticsUpload().send(zip)
                model.diagnosticsNote = ""
            } catch is CancellationError {
            } catch let error as DiagnosticsUpload.Failure {
                failure = error.errorDescription
            } catch {
                failure = "整理诊断信息时出错，请重试"
            }
        }
    }
}
