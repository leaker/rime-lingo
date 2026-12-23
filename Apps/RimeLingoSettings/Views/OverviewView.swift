import RimeLingoCore
import RimeLingoPanel
import SwiftUI
import UniformTypeIdentifiers

struct OverviewView: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: Pane?
    @State private var showingImport = false

    var body: some View {
        PaneColumn {
            VStack(alignment: .leading, spacing: 20) {
                hero
                statusGrid
                applyFailure
                importCard
                quickLinks
                VersionFooter().id("version")
            }
        }
        .task { await model.refreshUpdates() }
        .scrollTargetForScreenshots()
    }

    private var hero: some View {
        // Side by side when there is room; the preview drops below the copy otherwise,
        // so the text column is never squeezed into a few characters per line.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 28) {
                heroCopy
                Spacer(minLength: 12)
                heroPreview
            }
            VStack(alignment: .leading, spacing: 20) {
                heroCopy
                heroPreview
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardBorder))
    }

    private var heroCopy: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image("BrandLockup")
                .resizable().scaledToFit().frame(width: 240, height: 89)
                .accessibilityLabel("RimeLingo 灵译输入法")
            Text("中文常新，自在表达。")
                .font(.title3.weight(.medium)).foregroundStyle(Theme.secondaryText)
            Text("在这里设置翻译、词库和外观")
                .font(.title3).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 8) {
                Tag(text: "RIME 引擎 1.17", symbol: "cpu")
                // A scheme whose file is gone has no name to show: say that instead of its id.
                // An empty list means discovery found nothing to judge by.
                Tag(text: model.enabledSchemas.first.map { id in
                    model.availableSchemas.isEmpty || model.availableSchemas.contains { $0.id == id }
                        ? "主方案：\(model.schemaName(id))" : "主方案的文件不在了，请到「输入方案」页处理"
                } ?? "还没有输入方案", symbol: "character.book.closed")
            }
        }
        .fixedSize()
    }

    private var heroPreview: some View {
        PanelPreview(theme: model.theme(dark: colorScheme == .dark))
            .fixedSize()
            .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
    }

    private var applyFailed: Bool {
        if case .failed = model.deployState { return true }
        return false
    }

    /// Why the settings did not take effect, and the retry: the input method sends people here.
    @ViewBuilder private var applyFailure: some View {
        if case let .failed(reason) = model.deployState {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                Text(reason).font(.callout).lineLimit(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("重试") { Task { await model.deploy() } }
            }
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private static let openKeyboardSettings = StatusCard.Action(title: "打开键盘设置") { KeyboardSettings.open() }

    private var statusGrid: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            GridRow {
                let state = model.inputSourceState
                StatusCard(
                    title: "输入法",
                    value: !model.isInstalled ? "未安装" : state == .ready ? "已启用" : state == .needsRelogin ? "还差一步" : "已安装",
                    detail: !model.isInstalled ? "从 rimelingo.top 下载安装包，打开后双击安装"
                        : state == .ready ? "按 ⌃空格 切换到「\(InputSourceName.shown())」即可输入"
                        : state == .needsRelogin ? "系统还没有把「\(InputSourceName.shown())」放进输入法列表：注销或重启一次 Mac 就会出现"
                        : "系统设置 › 键盘 › 输入法 中添加「\(InputSourceName.shown())」",
                    symbol: "keyboard.badge.ellipsis", ok: model.isInstalled && state == .ready,
                    action: model.isInstalled && state == .notAdded ? Self.openKeyboardSettings : nil
                )
                StatusCard(
                    title: "设置", value: applyFailed ? "应用失败" : !model.isDeployed ? "等待首次应用" : model.hasPendingChanges ? "正在应用…" : "已生效",
                    detail: applyFailed ? "输入法仍在用之前的设置，原因见下方" : "改动会自动应用到输入法",
                    symbol: "checkmark.seal", ok: model.isDeployed && !model.hasPendingChanges && !applyFailed
                )
                StatusCard(
                    title: "输入方案", value: "\(model.enabledSchemas.count) 个启用",
                    detail: model.enabledSchemas.prefix(3).map(model.schemaName).joined(separator: " · "),
                    symbol: "character.book.closed", ok: !model.enabledSchemas.isEmpty
                )
            }
        }
    }

    private var importCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "square.and.arrow.down.on.square").font(.title).foregroundStyle(Theme.accentText)
            VStack(alignment: .leading, spacing: 4) {
                Text("从其他输入法搬过来").font(.headline)
                Text("鼠须管和其他 RIME 输入法：导入方案、词库、自定义短语和词频，原来的文件不会被改动。")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                Text("搜狗：先在搜狗设置里导出自定义短语。微信、系统拼音等：把常用的词写进文本文件，一行一个。")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                ForEach(model.importWarnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            VStack(spacing: 8) {
                Button { showingImport = true } label: {
                    Text(model.hasImported ? "再次导入鼠须管 / RIME…" : "导入鼠须管 / RIME…").frame(maxWidth: .infinity)
                }
                .disabled(model.actions.isBusy)
                Button { selection = .phrases } label: { Text("导入搜狗短语或词表…").frame(maxWidth: .infinity) }
                    .help("在「自定义短语」页点「导入与导出」")
            }
            .fixedSize()
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .sheet(isPresented: $showingImport) { ImportSheet() }
        .task {
            // Screenshot automation: scripts can open the sheet with --import-sheet.
            if ProcessInfo.processInfo.arguments.contains("--import-sheet") {
                try? await Task.sleep(for: .milliseconds(400))
                showingImport = true
            }
        }
    }

    private var quickLinks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("常用").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                ForEach([Pane.translation, .appearance, .schemas, .spelling, .dictionaries, .phrases]) { pane in
                    Button { selection = pane } label: {
                        HStack(spacing: 10) {
                            Image(systemName: pane.symbol).frame(width: 22).foregroundStyle(Theme.accentText)
                            Text(pane.title).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(14)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct StatusCard: View {
    let title: LocalizedStringKey
    let value: String
    let detail: String
    let symbol: String
    let ok: Bool
    /// What to do about it, when that is one click away.
    var action: Action?

    struct Action {
        let title: String
        let run: @MainActor () -> Void
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: symbol).foregroundStyle(Theme.secondaryText)
                Text(title).font(.subheadline).foregroundStyle(Theme.secondaryText)
                Spacer()
                Circle().fill(ok ? Color.green : Color.orange).frame(width: 8, height: 8)
            }
            Text(value).font(.title3.weight(.semibold))
            Text(detail.isEmpty ? " " : detail).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
            if let action { Button(action.title, action: action.run).controlSize(.small) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct Tag: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .lineLimit(1)
            .fixedSize()
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.thinMaterial, in: Capsule())
    }
}

/// Shown when the input method was updated underneath this running settings app.
struct UpdateCard: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        if let version = model.reopenForVersion {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill").font(.title).foregroundStyle(Theme.accentText)
                VStack(alignment: .leading, spacing: 4) {
                    Text("输入法已更新到 \(version)").font(.headline)
                    Text(model.reopenFailed ? "没能自动重新打开：请退出设置后再打开一次"
                        : model.isTransferring ? "等正在进行的下载完成后，再重新打开设置" : "重新打开设置以使用新版本")
                        .font(.callout).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Button("重新打开") { Task { await model.reopenSettings() } }
                    .buttonStyle(.borderedProminent)
            }
            .padding(18)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent.opacity(0.45)))
        }
    }
}

/// Version, automatic updates, their status and the manual controls, at the bottom of the overview.
struct VersionFooter: View {
    @Environment(SettingsModel.self) private var model

    @State private var exporting = false
    @State private var exportNotice: String?
    @State private var showsSend = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // One row when it fits; the update controls wrap under the version otherwise.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    version
                    Spacer(minLength: 12)
                    updateControls
                }
                VStack(alignment: .leading, spacing: 8) {
                    version
                    HStack(spacing: 12) { updateControls }
                }
            }
            if let status { Text(status).font(.caption).foregroundStyle(Theme.secondaryText) }
            HStack(spacing: 12) {
                Button("发送诊断信息…") { showsSend = true }
                    .controlSize(.small)
                    .help("把诊断信息发给开发者，用来排查问题")
                Button("导出诊断信息…") { exportDiagnostics() }
                    .disabled(exporting)
                    .controlSize(.small)
                    .help(Diagnostics(paths: model.paths).disclosure)
                if let exportNotice { Text(exportNotice).font(.caption).foregroundStyle(Theme.secondaryText) }
            }
            Toggle("保留最近 7 天的诊断日志", isOn: Binding(
                get: { model.features.debugLog }, set: { on in model.updateFeatures { $0.debugLog = on } }))
                .toggleStyle(.checkbox).font(.caption)
                .help("只记录按键种类、应用标识和文字长度，不记录打了什么字，也不会自动发送。关闭后立即删除已有的诊断日志；输入引擎的运行日志照常记录，保留 7 天。")
        }
        .padding(.top, 4)
        .sheet(isPresented: $showsSend) { SendDiagnosticsSheet() }
    }

    private var version: some View {
        Text("灵译输入法 \(model.currentVersion.description)\(model.isDistributionBuild ? "" : " · 开发版")")
            .font(.caption).foregroundStyle(Theme.secondaryText)
            .fixedSize()
    }

    private var canUpdate: Bool {
        switch model.updateEligibility {
        case .eligible, .manualOnly: true
        case nil, .notConfigured, .developmentBuild, .unsupportedLocation: false
        }
    }

    /// A development build: no automatic updates, but the latest release can be fetched
    /// and installed over it by hand.
    private var isManualOnly: Bool {
        if case .manualOnly = model.updateEligibility { return true }
        return false
    }

    /// Why there are no controls, or what the updater is doing.
    private var status: String? {
        switch model.updateEligibility {
        case nil: return nil
        case .developmentBuild: return "开发版不会自动更新"
        case .notConfigured: return model.isDistributionBuild ? "尚未配置更新签名" : "开发版不会自动更新"
        case .unsupportedLocation: return "当前安装位置不可写，无法自动更新"
        case .eligible, .manualOnly: break
        }
        let state = model.updateState
        var parts: [String] = []
        if isManualOnly { parts.append("开发版不会自动更新，可手动换成最新正式版") }
        if let last = state.lastCheck {
            parts.append("上次检查：\(last.formatted(date: .abbreviated, time: .shortened))")
        }
        if let notice = model.updateNotice {
            parts.append(notice)
        } else if let failure = state.failure?.failure {
            parts.append(failure.statusLine)
        } else if let text = state.statusText(developmentBuild: isManualOnly) {
            parts.append(text)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The app cannot put itself right: the download is the way.
    private var offersDownload: Bool {
        if case .unsupportedLocation = model.updateEligibility { return true }
        return canUpdate && model.updateState.needsManualDownload
    }

    @ViewBuilder private var updateControls: some View {
        if offersDownload {
            Button("下载最新版") { NSWorkspace.shared.open(UpdateState.downloadPage) }
                .controlSize(.small)
        }
        if canUpdate {
            if !isManualOnly {
                Toggle("自动更新", isOn: Binding(get: { model.updateState.automaticUpdates }, set: { model.setAutoUpdate($0) }))
                    .toggleStyle(.checkbox).font(.caption)
                    .help("每天检查一次 GitHub 上公开的版本清单，在后台下载并在输入空闲时安装；不发送任何输入内容")
            }
            Button {
                Task { await model.checkForUpdates() }
            } label: {
                if model.updateChecking { ProgressView().controlSize(.small) } else { Text("检查更新") }
            }
            .controlSize(.small)
            .disabled(model.updateChecking)
            Button("立即安装") { Task { await model.installUpdate() } }
                .controlSize(.small)
                .disabled(model.updateState.phase != .ready)
        }
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = Diagnostics.filename()
        panel.message = Diagnostics(paths: model.paths).disclosure
        panel.begin { response in
            guard response == .OK, let destination = panel.url else { return }
            exporting = true
            exportNotice = nil
            let report = Diagnostics(paths: model.paths)
            Task {
                do {
                    try await Task.detached(priority: .utility) { try report.export(to: destination) }.value
                    exportNotice = "诊断信息已导出"
                } catch { exportNotice = "导出失败，请检查保存位置的写入权限" }
                exporting = false
            }
        }
    }
}
