import RimeLingoCore
import SwiftUI

enum Pane: String, CaseIterable, Identifiable, Hashable {
    case overview, schemas, general, switching, spelling, keys, appearance, apps, dictionaries, phrases, snippets, sync, stats, ai, translation, advanced, about

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "概览"
        case .schemas: "输入方案"
        case .general: "输入习惯"
        case .switching: "中英切换"
        case .spelling: "模糊音与拼写"
        case .keys: "快捷键"
        case .appearance: "外观"
        case .apps: "应用"
        case .dictionaries: "词库"
        case .phrases: "自定义短语"
        case .snippets: "常用语"
        case .sync: "同步与备份"
        case .stats: "输入统计"
        case .ai: "AI 助手"
        case .translation: "翻译"
        case .advanced: "高级"
        case .about: "关于"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "sparkles.rectangle.stack"
        case .schemas: "character.book.closed"
        case .general: "keyboard"
        case .switching: "globe"
        case .spelling: "ear.badge.waveform"
        case .keys: "command"
        case .appearance: "paintpalette"
        case .apps: "square.grid.2x2"
        case .dictionaries: "books.vertical"
        case .phrases: "text.quote"
        case .snippets: "list.bullet.rectangle"
        case .sync: "arrow.triangle.2.circlepath"
        case .stats: "chart.bar.xaxis"
        case .ai: "wand.and.sparkles"
        case .translation: "translate"
        case .advanced: "wrench.and.screwdriver"
        case .about: "info.circle"
        }
    }

    /// Catalog group rendered generically by this pane, if any.
    var catalogGroup: String? {
        switch self {
        case .general: "general"
        case .switching: "switching"
        case .spelling: "spelling"
        case .keys: "keys"
        default: nil
        }
    }

    @MainActor static let sections: [(LocalizedStringKey, [Pane])] = [
        ("", [.overview]),
        ("智能", [.ai, .translation, .stats]),
        ("输入", [.schemas, .general, .switching, .spelling, .keys]),
        ("个性化", [.appearance, .apps]),
        ("词库", [.dictionaries, .phrases, .snippets]),
        ("系统", [.sync, .advanced, .about])
    ]
}

struct RootView: View {
    @Environment(SettingsModel.self) private var model
    @Binding var selection: Pane?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                // Brand mark instead of a bare system sidebar.
                HStack(spacing: 10) {
                    Image("BrandSquare")
                        .resizable().frame(width: 32, height: 32)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("灵译输入法").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        Text(model.isDistributionBuild ? "RimeLingo · 设置" : "RimeLingo · 开发版").font(.caption2).foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.vertical, 6)
                .listRowSeparator(.hidden)
                .selectionDisabled()
                ForEach(Pane.sections, id: \.1) { title, panes in
                    Section(title) {
                        ForEach(panes) { pane in
                            Label {
                                Text(pane.title)
                            } icon: {
                                Image(systemName: pane.symbol).foregroundStyle(selection == pane ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            }
                            .tag(pane)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background(Theme.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            detail(for: selection ?? .overview)
                // On whichever page is open.
                .safeAreaInset(edge: .top, spacing: 0) {
                    if model.reopenForVersion != nil { UpdateCard().padding([.horizontal, .top], 16) }
                }
                .background(Theme.canvas)
                .overlay(alignment: .top) { DeployProgressBar() }
                .toolbar {
                    if selection != .about {
                        // Status sits outside the button's glass capsule: text on a tinted
                        // (prominent) capsule is unreadable in both light and dark mode.
                        // Before macOS 26 toolbar items have no glass capsule to hide.
                        if #available(macOS 26, *) {
                            ToolbarItem(placement: .primaryAction) { DeployStatus() }
                                .sharedBackgroundVisibility(.hidden)
                        } else {
                            ToolbarItem(placement: .primaryAction) { DeployStatus() }
                        }
                        ToolbarItem(placement: .primaryAction) { DeployButton() }
                    }
                }
        }
        .tint(Theme.accent)
        .onboardingHost(bypassed: selection == .about) { selection = .overview }
        .themeImportHost(model)
        .updatePromptHost(model)
        .overlay(alignment: .bottom) { ErrorBanner() }
        // The input method's quick menu opens a specific pane in a running Settings app.
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.leelib.rimelingo.settings.showPane"))) { note in
            if let raw = note.userInfo?["pane"] as? String, let pane = Pane(rawValue: raw) {
                // What is being typed on the page it replaces is saved first.
                NotificationCenter.default.post(name: .finishEditing, object: nil)
                selection = pane
                NSApp.activate()
            }
        }
    }

    @ViewBuilder
    private func detail(for pane: Pane) -> some View {
        switch pane {
        case .overview: OverviewView(selection: $selection)
        case .schemas: SchemasView(selection: $selection)
        case .appearance: AppearanceView()
        case .apps: AppOptionsView()
        case .dictionaries: DictionariesView()
        case .phrases: PhrasesView()
        case .snippets: SnippetsView()
        case .sync: SyncView()
        case .stats: UsageStatsView()
        case .ai: AIAssistantView()
        case .translation: TranslationView(selection: $selection)
        case .advanced: AdvancedView()
        case .about: AboutView()
        default: CatalogPane(pane: pane)
        }
    }
}

/// Changes apply automatically; the toolbar only reports what is happening.
struct DeployStatus: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        HStack(spacing: 6) {
            switch model.actions.shown {
            case let .running(action):
                ProgressView().controlSize(.small)
                Text(action == .apply && !model.deployStage.isEmpty ? model.deployStage : model.actions.runningText(action))
                    .foregroundStyle(.secondary)
            case let .failed(action, message):
                Label(ActionStatus.failureTitle(action), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                StatusDetails(text: message)
            case let .done(action) where !model.hasPendingChanges:
                if !model.justImported || model.importWarnings.isEmpty {
                    Label(ActionStatus.doneTitle(action), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.success)
                        .labelStyle(.titleAndIcon)
                        .transition(.opacity)
                } else {
                    Label("配置已生效，导入有提醒", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                    StatusDetails(text: model.importWarnings.joined(separator: "\n"))
                }
            default:
                if model.hasPendingChanges {
                    Text("即将应用…").foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
        .fixedSize()
        .padding(.horizontal, 12) // off the window edge
        .animation(.easeOut(duration: 0.2), value: model.actions)
    }
}

/// The reason behind a status line, readable and copyable without hovering.
private struct StatusDetails: View {
    let text: String
    @State private var shown = false

    var body: some View {
        Button("详情") { shown = true }
            .buttonStyle(.link)
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                ScrollView {
                    Text(text).font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                }
                .frame(width: 360)
                .frame(maxHeight: 240)
                .fixedSize(horizontal: false, vertical: true)
            }
    }
}

/// Shown only when something failed, and does that again; ⇧⌘R still forces a full redeploy.
struct DeployButton: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        if case let .failed(action, _) = model.actions.shown {
            Button {
                Task { await model.retry(action) }
            } label: {
                Label("重试", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon)
            }
            .help(action == .apply ? "重新应用全部设置（⇧⌘R）" : action == .importSetup ? "重新导入" : "重新同步")
        }
    }
}

/// Thin progress line under the toolbar while settings are being applied.
struct DeployProgressBar: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        if let progress = model.deployProgress {
            GeometryReader { proxy in
                Capsule()
                    .fill(Theme.accent.gradient)
                    .frame(width: max(8, proxy.size.width * progress), height: 3)
                    .animation(.easeOut(duration: 0.25), value: progress)
            }
            .frame(height: 3)
            .opacity(progress >= 1 ? 0 : 1)
            .animation(.easeOut(duration: 0.35).delay(0.1), value: progress >= 1)
            .allowsHitTesting(false)
            .accessibilityLabel("正在应用设置")
            .accessibilityValue(Text("\(Int(progress * 100))%"))
        }
    }
}

struct ErrorBanner: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        if let error = model.lastError {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
                Text(error).lineLimit(2).textSelection(.enabled)
                Spacer()
                Button("关闭") { model.dismissError() }.buttonStyle(.borderless)
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.red.opacity(0.25)))
            .padding(16)
            .frame(maxWidth: 640)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Launch arguments used by screenshot automation (scripts/ui-shots.sh):
/// `--pane <id>` opens a pane, `--appearance light|dark` forces the appearance,
/// `--import-theme-url <rimelingo-ime://theme…>` opens the theme import sheet.
enum LaunchOptions {
    static func argument(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: name), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static var pane: Pane? { argument("--pane").flatMap(Pane.init(rawValue:)) }
}

extension View {
    /// Prominent when there is something to deploy; a plain bordered button otherwise
    /// (a gray tint reads as "disabled").
    @ViewBuilder
    func adaptiveProminence(_ prominent: Bool) -> some View {
        if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
    }
}
