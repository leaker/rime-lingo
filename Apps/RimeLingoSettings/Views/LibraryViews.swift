import AppKit
import RimeLingoCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Apps

struct AppOptionsView: View {
    @Environment(SettingsModel.self) private var model
    /// The app just chosen that was in the list before.
    @State private var alreadyListed: String?
    @State private var lastRemoved: SettingsStore.AppOption?

    var body: some View {
        Form {
            Section { PaneHeader(title: "应用", subtitle: "为编程类等应用设置默认英文（首次进入为英文，之后记住你在该应用里的选择，不影响其他应用）、使用英文标点、让拼音留在候选窗，或启用 Vim 模式。", symbol: "square.grid.2x2") }

            Section { SmartSetupCard() }

            Section(model.appOptions.isEmpty ? "" : "已配置的应用") {
                ForEach(model.appOptions) { option in
                    AppOptionRow(option: option) { removed in
                        model.removeAppOption(removed.bundleID)
                        lastRemoved = removed
                    }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if let lastRemoved, !model.appOptions.contains(where: { $0.bundleID == lastRemoved.bundleID }) {
                    HStack(spacing: 10) {
                        Text("已移除「\(appName(lastRemoved.bundleID))」的设置。").foregroundStyle(.secondary)
                        Button("撤销") { model.setAppOption(lastRemoved); self.lastRemoved = nil }.buttonStyle(.link)
                    }
                    .font(.callout)
                }
                Button {
                    chooseApp()
                } label: {
                    Label("手动添加应用…", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                if let alreadyListed {
                    Text("「\(alreadyListed)」已经在上面的列表里，原来的设置没有变。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.cards)
        .animation(.snappy(duration: 0.3), value: model.appOptions)
        // `--smart-setup` (UI acceptance): run the scan right away.
        .task { if ProcessInfo.processInfo.arguments.contains("--smart-setup") { await model.scanInstalledApps() } }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "添加"
        guard panel.runModal() == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        // Chosen once more: what was set for it before stays.
        guard !model.appOptions.contains(where: { $0.bundleID == bundleID }) else {
            alreadyListed = url.deletingPathExtension().lastPathComponent
            return
        }
        alreadyListed = nil
        model.setAppOption(.init(bundleID: bundleID, initialMode: .english))
    }
}

/// 智能配置: scan installed apps → review the recommended options → apply.
private struct SmartSetupCard: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.appScanPhase {
            case .idle:
                header(title: "智能配置", detail: "扫描已安装的应用，按推荐方案配好：终端、代码编辑器和启动器默认英文，Vim 类编辑器开启 Vim 模式。确认后才会写入，不会改动已有设置。") {
                    Button("开始扫描") { Task { await model.scanInstalledApps() } }.buttonStyle(.borderedProminent)
                }
            case let .scanning(fraction, name, path):
                header(title: "正在扫描已安装的应用…", detail: name.isEmpty ? "准备中" : name) { EmptyView() }
                HStack(spacing: 12) {
                    Group {
                        if let path { Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable() } else { Image(systemName: "app.dashed").resizable().foregroundStyle(.tertiary) }
                    }
                    .frame(width: 28, height: 28)
                    .id(path)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 0.7).combined(with: .opacity), removal: .opacity))
                    ProgressView(value: fraction).progressViewStyle(.linear).tint(Theme.accent)
                    Text("\(Int(fraction * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                }
                .animation(.easeOut(duration: 0.12), value: path)
                .animation(.linear(duration: 0.08), value: fraction)
            case .review:
                review
            case let .applied(count):
                header(title: count == 0 ? "没有需要新增的配置" : "已配置 \(count) 个应用",
                       detail: count == 0 ? "" : "\(model.applyOutcome.phrase)。可在下方逐个调整。", symbol: "checkmark.circle.fill", tint: Theme.success) {
                    Button("重新扫描") { Task { await model.scanInstalledApps() } }
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: phaseKey)
    }

    /// Animates phase changes, not every progress tick.
    private var phaseKey: Int {
        switch model.appScanPhase {
        case .idle: 0
        case .scanning: 1
        case .review: 2
        case .applied: 3
        }
    }

    private func header<Trailing: View>(title: String, detail: String, symbol: String = "wand.and.stars", tint: Color = Theme.accent,
                                        @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .transition(.opacity)
    }

    @ViewBuilder private var review: some View {
        let suggestions = model.appSuggestions
        let selected = suggestions.filter(\.selected).count
        if suggestions.isEmpty {
            header(title: "没有新的推荐", detail: "已安装的应用都已按推荐配置，或不需要特殊处理。", symbol: "checkmark.circle.fill", tint: Theme.success) {
                Button("完成") { model.dismissAppScan() }
            }
        } else {
            let confident = suggestions.filter { $0.rule.selectedByDefault != false }.count
            let optional = suggestions.count - confident
            header(title: "找到 \(confident) 个推荐配置" + (optional > 0 ? "，另有 \(optional) 个可选" : ""),
                   detail: "已按推荐预先选好中文或英文，可以逐个修改；只应用勾选的项。") {
                Button("取消") { model.dismissAppScan() }
                Button("应用 \(selected) 项") { model.applyAppSuggestions() }.buttonStyle(.borderedProminent).disabled(selected == 0)
            }
            let rules = suggestions.reduce(into: [AppRecommendations.Rule]()) { list, item in
                if !list.contains(where: { $0.id == item.rule.id }) { list.append(item.rule) }
            }
            ForEach(rules) { rule in
                let items = suggestions.filter { $0.rule.id == rule.id }
                Group {
                    if rule.selectedByDefault == false {
                        // Broad, opt-in matches stay folded so the confident ones lead.
                        DisclosureGroup {
                            SuggestionList(items: items).padding(.top, 6)
                        } label: {
                            HStack(spacing: 6) {
                                Text("\(rule.title)（\(items.count) 个，可选）").font(.caption.weight(.semibold))
                                Text(rule.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text(rule.title).font(.caption.weight(.semibold))
                                Text(rule.reason).font(.caption).foregroundStyle(.secondary)
                            }
                            SuggestionList(items: items)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// One scanned app: tick, icon, name, and the mode it will start in — prefilled with the
/// recommendation and editable before applying.
struct SuggestionRow: View {
    @Environment(SettingsModel.self) private var model
    let suggestion: AppRecommendations.Suggestion

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { suggestion.selected }, set: { _ in model.toggleAppSuggestion(suggestion.id) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityLabel("应用到 \(suggestion.app.name)")
            Group {
                if let url = suggestion.app.url { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable() } else { Image(systemName: "magnifyingglass.circle.fill").resizable().foregroundStyle(.secondary) }
            }
            .frame(width: 24, height: 24)
            Text(suggestion.app.name).lineLimit(1)
            if !extras.isEmpty { Text(extras).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            Picker("", selection: Binding(get: { suggestion.initialMode }, set: { model.setAppSuggestionMode(suggestion.id, $0) })) {
                Text("中文").tag(SettingsStore.AppOption.InitialMode.chinese)
                Text("英文").tag(SettingsStore.AppOption.InitialMode.english)
                Text("跟随全局").tag(SettingsStore.AppOption.InitialMode.shared)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("\(suggestion.app.name) 进入时的输入状态")
        }
        .labeledContentStyle(.automatic)
        .padding(.vertical, 5)
        .opacity(suggestion.selected ? 1 : 0.62)
    }

    private var extras: String {
        var parts: [String] = []
        if suggestion.option.vimMode { parts.append("Vim 模式") }
        if suggestion.option.noInline { parts.append("拼音留在候选窗") }
        if suggestion.option.asciiPunct { parts.append("英文标点") }
        return parts.joined(separator: " · ")
    }
}

/// Rows of one rule as a list with hairlines between them.
private struct SuggestionList: View {
    let items: [AppRecommendations.Suggestion]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("应用").padding(.leading, 62)
                Spacer()
                Text("进入时默认")
            }
            .font(.caption2).foregroundStyle(.tertiary)
            .padding(.bottom, 2)
            ForEach(items) { item in
                Divider().opacity(0.5)
                SuggestionRow(suggestion: item)
            }
        }
    }
}

/// The name an app goes by here; its identifier when it is not installed.
@MainActor private func appName(_ bundleID: String) -> String {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
}

private struct AppOptionRow: View {
    @Environment(SettingsModel.self) private var model
    let option: SettingsStore.AppOption
    let remove: (SettingsStore.AppOption) -> Void

    var body: some View {
        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: option.bundleID)
        HStack(spacing: 12) {
            Image(nsImage: appURL.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!)
                .resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(appName(option.bundleID))
                Text(option.bundleID).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            // Compact checkboxes keep their own layout (not the card's label/content rows).
            Group {
                Picker("", selection: Binding(get: { option.initialMode }, set: { value in
                    var updated = option
                    updated.initialMode = value
                    model.setAppOption(updated)
                })) {
                    Text("默认英文").tag(SettingsStore.AppOption.InitialMode.english)
                    Text("默认中文").tag(SettingsStore.AppOption.InitialMode.chinese)
                    Text("跟随全局").tag(SettingsStore.AppOption.InitialMode.shared)
                }
                .labelsHidden()
                .fixedSize()
                Toggle("英文标点", isOn: binding(\.asciiPunct))
                    .help("在这个 App 里打中文时也输出英文标点")
                Toggle("拼音留在候选窗", isOn: binding(\.noInline))
                    .help("拼音不写进这个 App 的输入框，只显示在候选窗里。打字时输入框会闪动或错位的 App 适合打开。")
                Toggle("Vim 模式", isOn: binding(\.vimMode))
                    .help("按 esc 回到命令状态时自动切到英文")
            }
            .toggleStyle(.checkbox)
            .labeledContentStyle(.automatic)
            .fixedSize()
            Button(role: .destructive) { remove(option) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("移除，恢复成和其他应用一样")
                .accessibilityLabel("移除")
        }
    }

    private func binding(_ keyPath: WritableKeyPath<SettingsStore.AppOption, Bool>) -> Binding<Bool> {
        Binding(get: { option[keyPath: keyPath] }, set: { value in
            var updated = option
            updated[keyPath: keyPath] = value
            model.setAppOption(updated)
        })
    }
}

// MARK: - Dictionaries

struct DictionariesView: View {
    @Environment(SettingsModel.self) private var model

    var body: some View {
        Form {
            Section { PaneHeader(title: "词库", subtitle: "内置雾凇拼音；在线词库粘贴链接即可订阅；其他输入方案一键安装。", symbol: "books.vertical") }

            Section("内置") {
                LabeledContent {
                    Text(model.baseDictionaryVersion ?? "随 RimeLingo 安装").font(.caption.monospaced()).foregroundStyle(.secondary)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("雾凇拼音 · 基础词库").font(.body.weight(.medium))
                        Text("常用字词、全拼与双拼方案 · GPL-3.0").font(.caption).foregroundStyle(.secondary)
                        if let metadata = model.baseDictionaryMetadata {
                            Text("\(metadata.rawRows.formatted()) 条词")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                LabeledContent {
                    Text("⇧ fn ⌫").font(.body.monospaced())
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("删除学到的词").font(.body.weight(.medium))
                        Text("常打的词会自动记住。记错了的，用方向键选中它，再按这组键删除；带独立 ⌦ 键的键盘按 ⇧⌦。删除后仍会出现的，是词库里原有的词。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } header: { Text("自动学词") }
            // Nothing to show until a model is offered or put there by hand.
            if model.hasLanguageModels { LanguageModelsSection() }
            SubscriptionsSection()
            SchemeCatalogSection()
        }
        .formStyle(.cards)
        .scrollTargetForScreenshots()
    }
}

private struct LanguageModelsSection: View {
    @Environment(SettingsModel.self) private var model
    @State private var removing: String?

    var body: some View {
        let packages = model.registry.packages.filter { $0.kind == .model }
        let found = model.gramModels
        Section {
            ForEach(packages) { package in
                AddonRow(package: package)
            }
            // Installed earlier and no longer offered: still removable from here.
            ForEach(model.unlistedModelPackages, id: \.id) { record in
                LabeledContent {
                    Button("卸载…", role: .destructive) { removing = record.id }.controlSize(.small)
                        .confirmationDialog("卸载这个语言模型？", isPresented: Binding(
                            get: { removing == record.id }, set: { if !$0 { removing = nil } })) {
                            Button("卸载", role: .destructive) { model.uninstall(id: record.id) }
                        } message: {
                            Text("它已不再提供下载，卸载后不能从这里重新安装。")
                        }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.languageModelNames.joined(separator: "、")).font(.body.weight(.medium))
                        Text("此前下载安装的语言模型，已不再提供下载；卸载会删除文件并停用引用它的方案设置。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            // No model is offered for download: say what is on disk and where a file goes.
            if packages.isEmpty {
                LabeledContent {
                    Button { NSWorkspace.shared.open(model.paths.userDataDir) } label: { Label("打开配置文件夹", systemImage: "folder") }
                        .controlSize(.small)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(found.isEmpty ? "尚未放入语言模型" : "已找到 \(found.count) 个语言模型").font(.body.weight(.medium))
                        Text(found.isEmpty ? "灵译不提供下载；可以自己找 RIME 用的 .gram 语言模型文件。" : found.joined(separator: "、"))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } header: {
            Text("整句语言模型 · 可选")
        } footer: {
            Text(packages.isEmpty
                 ? "把 .gram 文件放进配置文件夹后，在「输入习惯 → 整句语言模型」中选用。整句选词在本机完成；默认关闭。"
                 : "下载后在「输入习惯 → 整句语言模型」中选用。整句选词在本机完成；默认关闭。")
        }
    }
}

/// Online vocabularies (e.g. a raw GitHub file), checked at each feed's chosen interval.
private struct SubscriptionsSection: View {
    @Environment(SettingsModel.self) private var model
    private var adding: Bool {
        get { model.drafts.isAddingSubscription }
        nonmutating set { model.drafts.isAddingSubscription = newValue }
    }
    private var url: String {
        get { model.drafts.subscriptionURL }
        nonmutating set { model.drafts.subscriptionURL = newValue }
    }

    var body: some View {
        Section {
            if let setting = model.setting("vocabulary.subscription_priority") {
                SettingRow(setting: setting)
            }
            if !model.subscriptionsReadable {
                Label("读不了 subscriptions.json，为免覆盖原来的内容，词库订阅暂时不能修改。请修好或移走这个文件，再重新打开设置。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.warning)
                Button("打开文件夹") { NSWorkspace.shared.open(model.paths.rimelingoDir) }
            }
            ForEach(model.subscriptions) { item in SubscriptionRow(item: item) }
            if adding {
                HStack {
                    TextField("词库地址", text: Bindable(model.drafts).subscriptionURL, prompt: Text("https://github.com/…/words.txt"))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button("粘贴") { url = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? url }
                    Button("取消") { adding = false; url = "" }
                    Button("订阅", action: add).buttonStyle(.borderedProminent).disabled(url.isEmpty || !model.canAddSubscription)
                }
                .controlSize(.small)
                Text("支持 RIME dict.yaml、「词条⇥编码⇥权重」表格或每行一个词；拼音自动生成，全拼和自带的七种双拼都能打出。文件最大 20 MB，超过 32 个字的词条会跳过。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let activity = model.subscriptionActivity {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(activity).font(.caption).foregroundStyle(.secondary) }
            }
            if let notice = model.subscriptionNotice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            HStack {
                Text("已添加词库")
                Spacer()
                if !model.subscriptions.isEmpty {
                    Button { Task { await model.refreshSubscriptions() } } label: { Label("立即检查", systemImage: "arrow.clockwise") }
                        .buttonStyle(.borderless).controlSize(.small)
                        .disabled(model.subscriptionActivity != nil)
                }
                if !adding {
                    Button {
                        // Prefill from the clipboard when it already holds a link.
                        let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        url = SubscriptionManager.normalize(clip) != nil ? clip : ""
                        adding = true
                    } label: { Label("添加", systemImage: "plus") }
                        .buttonStyle(.borderless).controlSize(.small)
                        .disabled(!model.canAddSubscription)
                }
            }
        } footer: {
            if model.subscriptionsReadable && model.subscriptions.isEmpty && !adding {
                Text("粘贴词库文件的链接即可添加词库（文件最大 20 MB）。每个词库可设为每天、每周自动更新或仅手动；新词在你停止打字后自动生效。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.subscriptions.count >= SubscriptionManager.maxSubscriptions {
                Text("最多添加 \(SubscriptionManager.maxSubscriptions) 个在线词库；移除旧订阅后可以继续添加。已有订阅仍会保留，每次最多检查 \(SubscriptionManager.maxBatchSize) 个。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func add() {
        let value = url
        Task {
            if await model.addSubscription(url: value, name: nil) {
                adding = false
                url = ""
            }
        }
    }
}

private struct SubscriptionRow: View {
    @Environment(SettingsModel.self) private var model
    let item: VocabularySubscription
    @State private var confirmsRemoval = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .foregroundStyle(Theme.accentText).font(.title3).frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name).font(.body.weight(.medium))
                    Text("\(item.entryCount) 条补充词").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if item.newEntries > 0 {
                        Text("+\(item.newEntries) 新词").font(.caption.weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Theme.success.opacity(0.15), in: Capsule()).foregroundStyle(Theme.success)
                    }
                }
                Text(item.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 10) {
                    if let updated = item.remoteUpdated {
                        Label("词库更新于 \(updated.formatted(.relative(presentation: .named)))", systemImage: "clock")
                            .help(updated.formatted(date: .complete, time: .standard))
                    }
                    if let checked = item.lastChecked {
                        Text("检查于 \(checked.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
                .font(.caption2).foregroundStyle(.secondary)
                if !item.recentWords.isEmpty {
                    Text("最近新增：" + item.recentWords.prefix(8).joined(separator: "、"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if let tooLong = item.tooLongCount, tooLong > 0 {
                    Text("跳过了 \(tooLong) 条超过 \(VocabularyParser.maxWordLength) 个字的词条")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let error = item.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Picker("", selection: Binding(get: { item.updateInterval }, set: { model.setSubscriptionInterval(item.id, $0) })) {
                    ForEach(VocabularySubscription.UpdateInterval.allCases, id: \.self) { Text($0 == .manual ? "仅手动更新" : "\($0.title)自动更新").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                .help("自动检查新版本的频率")
                Button("移除…", role: .destructive) { confirmsRemoval = true }
                    .controlSize(.small)
                    .disabled(model.subscriptionActivity != nil)
                    .confirmationDialog("移除「\(item.name)」？", isPresented: $confirmsRemoval) {
                        Button("移除", role: .destructive) { Task { await model.removeSubscription(item.id) } }
                    } message: { Text("它的 \(item.entryCount) 条词会从候选里消失。以后可以用同一个链接重新订阅。") }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 输入方案: one card per scheme (editions of one scheme share a card), saying who it
/// suits, whether it is the one in use, and what installing it replaces. Dictionary
/// add-ons sit on their scheme's card; rarely needed packages fold away under 高级.
private struct SchemeCatalogSection: View {
    @Environment(SettingsModel.self) private var model
    @State private var editions: [String: String] = [:]
    @State private var confirm: DictionaryPackage?

    private struct Card: Identifiable {
        let id: String
        let packages: [DictionaryPackage]
    }

    var body: some View {
        let packages = model.registry.packages
        let schemes = packages.filter { $0.kind == .schema }
        var cards: [Card] = []
        for package in schemes {
            let key = package.family ?? package.id
            if let index = cards.firstIndex(where: { $0.id == key }) {
                cards[index] = Card(id: key, packages: cards[index].packages + [package])
            } else {
                cards.append(Card(id: key, packages: [package]))
            }
        }
        let advanced = packages.filter { $0.kind == .dictionary && $0.addonFor == nil }
        return Group {
            Section {
                ForEach(cards) { card in SchemeCard(card: card.packages, edition: binding(for: card), confirm: $confirm) }
            } header: {
                Text("输入方案").id("schemes")
            } footer: {
                Text("日常用一个方案就够了。装好后点「设为主方案」，或在「输入方案」里调整顺序。安装时下载上游发布满 3 天的最新正式版本；已装的方案不会自动更新，有新版本时在「管理」里选择更新。安装或卸载后自动生效；被替换的同名文件会备份到 rimelingo/backup/。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !advanced.isEmpty {
                Section {
                    DisclosureGroup("其他词库（一般用不到）") {
                        ForEach(advanced) { package in AddonRow(package: package).padding(.top, 6) }
                    }
                }
            }
        }
        .task { await model.refreshLatestPackages() }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            if let package = confirm {
                Button("替换并安装") { Task { await model.installReplacing(package) } }
                Button("取消", role: .cancel) {}
            }
        } message: {
            Text("下载完成后才会替换，下载失败时仍用原来的方案。你改过的同名文件会先备份到 rimelingo/backup/。")
        }
    }

    private var confirmTitle: String {
        guard let package = confirm else { return "" }
        let names = (package.conflicts ?? []).compactMap { id in model.registry.package(id).flatMap { model.installed(id) != nil ? $0.title : nil } }
        return "安装「\(package.title)」会替换已安装的「\(names.joined(separator: "、"))」"
    }

    private func binding(for card: Card) -> Binding<String> {
        Binding(get: {
            editions[card.id] ?? card.packages.first { model.installed($0.id) != nil }?.id ?? card.packages[0].id
        }, set: { editions[card.id] = $0 })
    }
}

private struct SchemeCard: View {
    @Environment(SettingsModel.self) private var model
    let card: [DictionaryPackage]
    @Binding var edition: String
    @Binding var confirm: DictionaryPackage?
    @State private var confirmsUninstall = false

    var body: some View {
        let package = card.first { $0.id == edition } ?? card[0]
        let installed = model.installed(package.id)
        // What 安装 gets: the newest upstream version when GitHub has told it.
        let offered = model.latestPackages[package.id] ?? package
        let update = model.update(for: package)
        let primary = model.enabledSchemas.first
        let bundled = installed == nil && package.isBundledCopyInUse(mainScheme: primary, paths: model.paths)
        let inUse = bundled || (installed != nil && package.schemas.contains { $0 == primary })
        let activity = model.packageActivity[package.id]
        let addon = model.registry.packages.first { $0.addonFor == package.id }
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "character.book.closed.fill")
                .font(.title3).foregroundStyle(inUse ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(card.count > 1 ? package.title.components(separatedBy: " · ").first ?? package.title : package.title)
                        .font(.body.weight(.semibold))
                    if inUse {
                        Text("正在使用").font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Theme.accent, in: Capsule()).foregroundStyle(Theme.onAccent)
                    } else if installed != nil {
                        Text("已安装").font(.caption2.weight(.medium))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Theme.success.opacity(0.15), in: Capsule()).foregroundStyle(Theme.success)
                    }
                    if bundled {
                        Text("应用自带 \(model.baseDictionaryVersion ?? package.version)").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(installed?.version ?? offered.version).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    if let update {
                        Text("有新版本 \(update.version)").font(.caption2.weight(.medium)).foregroundStyle(Theme.accentText)
                    }
                }
                if card.count > 1 {
                    Picker("", selection: $edition) {
                        ForEach(card) { item in Text(item.edition ?? item.title).tag(item.id) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Text(package.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
                if let audience = package.audience {
                    Label(audience, systemImage: "person.crop.circle").font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    if let size = offered.size { Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
                    Text(package.license)
                    Link(destination: URL(string: package.homepage)!) { Label("主页", systemImage: "arrow.up.right.square") }
                    if let others = conflictNames(package), !others.isEmpty {
                        Label("与\(others)互相替换", systemImage: "arrow.left.arrow.right").foregroundStyle(Theme.warning)
                    }
                }
                .font(.caption2).foregroundStyle(.secondary)
                if let activity { Text(activity).font(.caption).foregroundStyle(Theme.accentText) }
                if let notice = model.packageNotices[package.id] {
                    Label(notice, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 6) {
                if activity != nil {
                    ProgressView().controlSize(.small)
                } else if bundled {
                    Button("下载最新版") { install(package) }
                        .help("现在用的是应用里带的版本；下载最新版后改用下载的这一份")
                } else if installed == nil {
                    Button("安装") { install(package) }.buttonStyle(.borderedProminent)
                } else {
                    if !inUse, let schema = package.schemas.first {
                        Button("设为主方案") { model.makePrimary(schema) }.buttonStyle(.borderedProminent)
                    }
                    Menu {
                        if let update { Button("更新到 \(update.version)") { Task { await model.install(package) } } }
                        // The way back when the newest version does not work here.
                        if installed?.version != package.version {
                            Button("改用灵译测试过的 \(package.version)") { Task { await model.install(package, tested: true) } }
                        }
                        if let addon { addonButton(addon) }
                        Button("卸载…", role: .destructive) { confirmsUninstall = true }
                    } label: { Text("管理") }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 6)
        .confirmationDialog("卸载「\(package.title)」？", isPresented: $confirmsUninstall) {
            Button("卸载", role: .destructive) { model.uninstall(package) }
        } message: {
            Text((inUse ? "它是现在的主方案，卸载后改用已启用的下一个方案，没有别的就用自带的雾凇拼音。" : "")
                + "你改过的文件会保留，以后可以重新下载安装。")
        }
    }

    private func addonButton(_ addon: DictionaryPackage) -> some View {
        let title = if model.installed(addon.id) == nil {
            "只更新词库（\((model.latestPackages[addon.id] ?? addon).version)）"
        } else if let update = model.update(for: addon) {
            "更新词库到 \(update.version)"
        } else {
            "重新安装词库"
        }
        return Button(title) { Task { await model.install(addon) } }
    }

    private func conflictNames(_ package: DictionaryPackage) -> String? {
        let names = (package.conflicts ?? []).compactMap { model.registry.package($0)?.title }
            .filter { !card.map(\.title).contains($0) }
        return names.isEmpty ? nil : "「" + names.joined(separator: "」「") + "」"
    }

    private func install(_ package: DictionaryPackage) {
        if (package.conflicts ?? []).contains(where: { model.installed($0) != nil }) { confirm = package } else { Task { await model.install(package) } }
    }
}

private struct AddonRow: View {
    @Environment(SettingsModel.self) private var model
    @State private var confirmsUninstall = false
    let package: DictionaryPackage

    var body: some View {
        let installed = model.installed(package.id)
        let update = model.update(for: package)
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(package.title).font(.body.weight(.medium))
                    if package.kind != .model {
                        Text(installed?.version ?? (model.latestPackages[package.id] ?? package).version)
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                if let notice = model.packageNotices[package.id] {
                    Label(notice, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(package.audience ?? package.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if package.kind == .model {
                    HStack(spacing: 10) {
                        if let size = package.size { Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
                        Text(package.license)
                        if installed != nil { Label("已安装", systemImage: "checkmark.circle") }
                    }.font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.packageActivity[package.id] != nil {
                ProgressView().controlSize(.small)
            } else if installed == nil {
                Button(package.kind == .model ? "下载并安装" : "安装") { Task { await model.install(package) } }.controlSize(.small)
            } else {
                if package.kind == .model && installed?.version != package.version {
                    Button("更新") { Task { await model.install(package) } }.controlSize(.small)
                }
                if let update {
                    Button("更新到 \(update.version)") { Task { await model.install(package) } }.controlSize(.small)
                }
                Button("卸载…", role: .destructive) { confirmsUninstall = true }.controlSize(.small)
            }
        }
        .confirmationDialog("卸载「\(package.title)」？", isPresented: $confirmsUninstall) {
            Button("卸载", role: .destructive) { model.uninstall(package) }
        } message: { Text("以后可以重新下载安装。") }
    }
}

// MARK: - Phrases

struct PhrasesView: View {
    @Environment(SettingsModel.self) private var model
    @State private var search = ""
    private var newText: String {
        get { model.drafts.phraseText }
        nonmutating set { model.drafts.phraseText = newValue }
    }
    private var newCode: String {
        get { model.drafts.phraseCode }
        nonmutating set { model.drafts.phraseCode = newValue }
    }
    /// Why the last change in the table was not taken.
    @State private var editProblem: String?
    /// The phrase added last, to be scrolled to.
    @State private var newest: CustomPhrases.Phrase.ID?
    @State private var selection = Set<CustomPhrases.Phrase.ID>()

    var body: some View {
        let filtered = model.phrases.phrases.filter {
            search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) || $0.code.contains(search.lowercased())
        }
        VStack(alignment: .leading, spacing: 14) {
            PaneHeader(title: "自定义短语", subtitle: "打几个字母就出整段内容：打 yx 出邮箱、打 dz 出地址，编码随你定。多行的、想从菜单里挑的，放到「常用语」。", symbol: "text.quote")
            HStack(spacing: 10) {
                if model.phraseTables.count > 1 {
                    Picker("短语表", selection: Binding(
                        get: { model.phraseTable },
                        set: { model.selectPhraseTable($0) }
                    )) {
                        ForEach(model.phraseTables) { table in
                            Text(tableTitle(table)).tag(table)
                        }
                    }
                    .frame(maxWidth: 360)
                }
                Spacer()
                Menu {
                    Button("从鼠须管导入（合并）") {
                        model.importPhrases(from: RimeLingoPaths.squirrelUserDir.appendingPathComponent(model.phraseTable.fileName))
                    }
                    .disabled(!FileManager.default.fileExists(atPath: RimeLingoPaths.squirrelUserDir.appendingPathComponent(model.phraseTable.fileName).path))
                    Button("从文件导入…") { choosePhraseFile() }
                    Divider()
                    Button("导出…") { exportPhraseFile() }
                        .disabled(model.phrases.phrases.isEmpty)
                } label: {
                    Label("导入与导出", systemImage: "arrow.up.arrow.down")
                }
                .fixedSize()
            }
            Text(model.phraseTable.schemas.isEmpty
                 ? "启用的方案都不读这张表，这里的短语打不出来。"
                 : "「\(model.phraseTable.schemas.map(model.schemaName).joined(separator: "」「"))」读这张表。")
                .font(.caption).foregroundStyle(.secondary)
            let elsewhere = model.phrasesToCopy.count
            if elsewhere > 0 {
                HStack(spacing: 10) {
                    Label("另外的短语表里有 \(elsewhere) 条短语，这张表还是空的。", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                    Button("复制过来") { model.copyPhrases() }
                }
                .font(.callout)
            }
            if !model.phrasesReadable {
                Label("读不了 \(model.phraseTable.fileName)，为免覆盖原来的内容，这里暂时不能修改。请把它另存为 UTF-8 编码，再重新打开设置。",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.warning)
            }
            if let notice = model.phraseNotice {
                HStack(spacing: 10) {
                    Label(notice.text, systemImage: notice.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle")
                        .foregroundStyle(notice.isWarning ? Theme.warning : Theme.success)
                    if model.deletedPhrases != nil || model.addedPhrases != nil {
                        Button("撤销") { model.undoPhraseChange() }.buttonStyle(.link)
                    }
                }
                .font(.callout)
            }
            if let editProblem {
                Label(editProblem, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(Theme.warning)
            }
            Group { editor(filtered) }.disabled(!model.phrasesReadable)
        }
        .paneColumn()
        .onAppear { model.openPrimaryPhraseTable() }
        // What just happened replaces an older complaint about the table.
        .onChange(of: model.phraseNotice) { _, notice in if notice != nil { editProblem = nil } }
    }

    @ViewBuilder private func editor(_ filtered: [CustomPhrases.Phrase]) -> some View {
        HStack(spacing: 8) {
            TextField("词条", text: Bindable(model.drafts).phraseText).textFieldStyle(.roundedBorder).frame(minWidth: 200).onSubmit(add)
            TextField("编码", text: Bindable(model.drafts).phraseCode, prompt: Text(suggestedCode ?? "编码")).textFieldStyle(.roundedBorder).frame(width: 140).onSubmit(add)
            Button(action: add) { Label("添加", systemImage: "plus") }
                .disabled(!canAdd)
                .help(newText.isEmpty || canAdd ? "" : "还要填编码：打哪几个字母时出现它")
            Spacer()
            TextField("搜索", text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
        }
        if newText.contains(where: \.isNewline) || newText.contains("\t") {
            Text("词条只能是一行文字；多行内容请放到「常用语」。").font(.caption).foregroundStyle(Theme.warning)
        } else if !newText.isEmpty, newCode.isEmpty {
            Text(suggestedCode.map { "编码留空就用拼音 \($0)。" } ?? "再填一个编码：打哪几个字母时出现它，例如邮箱填 yx。")
                .font(.caption).foregroundStyle(.secondary)
        }
        ScrollViewReader { table in
        Table(filtered, selection: $selection) {
            TableColumn("词条") { phrase in
                PhraseCell(value: phrase.text) { text in edit(phrase) { $0.text = text } }
            }
            TableColumn("编码") { phrase in
                PhraseCell(value: phrase.code, monospaced: true) { code in edit(phrase) { $0.code = CustomPhrases.normalizedCode(code) } }
            }
            .width(140)
            TableColumn("优先级") { phrase in
                PhraseCell(value: phrase.weight.map(String.init) ?? "", prompt: "—") { weight in
                    let digits = weight.trimmingCharacters(in: .whitespaces)
                    if digits.isEmpty || Int(digits) != nil {
                        edit(phrase) { $0.weight = Int(digits) }
                    } else {
                        editProblem = "优先级只能填整数，这次没有改。"
                    }
                }
            }
            .width(60)
        }
        .contextMenu(forSelectionType: CustomPhrases.Phrase.ID.self) { ids in
            Button("删除", role: .destructive) { model.deletePhrases(ids) }
        }
        .onDeleteCommand { deleteSelection() }
        // An empty table is only stripes: say what goes here, or that nothing matched.
        .overlay {
            if filtered.isEmpty {
                Text(search.isEmpty ? "这张表还没有短语。在上面填词条和编码，按回车添加。" : "没有符合「\(search)」的短语。")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.background, in: Capsule())
                    .allowsHitTesting(false)
            }
        }
        // After the row is there to scroll to.
        .onChange(of: newest) { _, id in if let id { Task { table.scrollTo(id) } } }
        }
        HStack {
            Text("\(model.phrases.phrases.count) 条 · 点词条、编码或优先级可以直接修改，改动自动保存。编码相同时，优先级数字大的在前。")
                .font(.caption).foregroundStyle(.secondary)
                .help(model.store.phraseTableURL(model.phraseTable).path)
            Spacer()
            Button("删除所选", role: .destructive) { deleteSelection() }
                .disabled(selection.isEmpty)
        }
    }
}

/// A cell of the phrase table that can be typed into.
private struct PhraseCell: View {
    let value: String
    var prompt = ""
    var monospaced = false
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: prompt.isEmpty ? nil : Text(prompt))
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(monospaced ? .body.monospaced() : .body)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, new in text = new }
            .onSubmit(finish)
            .onChange(of: focused) { _, isFocused in if !isFocused { finish() } }
            .onClosing(finish)
    }

    /// What cannot be used is put back.
    private func finish() {
        guard text != value else { return }
        commit(text)
        text = value
    }
}

extension PhrasesView {
    /// The pinyin of what was typed, for whoever leaves the code empty; nil for an address or a number.
    private var suggestedCode: String? {
        newText.contains { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } } ? model.phraseCode(newText) : nil
    }
    private var code: String {
        let typed = CustomPhrases.normalizedCode(newCode)
        return typed.isEmpty ? suggestedCode ?? "" : typed
    }
    private var canAdd: Bool { CustomPhrases.Phrase(text: newText, code: code).isValid }

    /// The fields keep what was typed when it could not be added. What was added is shown:
    /// selected, and no search left hiding it.
    private func add() {
        guard canAdd, let added = model.addPhrase(text: newText, code: code) else { return }
        newText = ""; newCode = ""
        if !search.isEmpty, !added.text.localizedCaseInsensitiveContains(search), !added.code.contains(search.lowercased()) {
            search = ""
        }
        selection = [added.id]
        newest = added.id
    }

    private func edit(_ phrase: CustomPhrases.Phrase, _ body: (inout CustomPhrases.Phrase) -> Void) {
        editProblem = nil
        var outcome: CustomPhrases.EditOutcome?
        guard model.updatePhrases({ outcome = $0.edit(phrase.id, body) }) else { return }
        editProblem = switch outcome {
        case .saved, nil: nil
        case .invalid: "没有保存这次修改：词条和编码都要填，词条只能是一行。要去掉这一条，请选中后点「删除所选」。"
        case .duplicate: "没有保存这次修改：表里已经有一条词条和编码都相同的短语。"
        case .gone: "没有保存这次修改：这一条刚被别的程序改过或删掉了，列表已经更新。"
        }
    }

    private func deleteSelection() {
        model.deletePhrases(selection)
        selection.removeAll()
    }

    func exportPhraseFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = model.phraseTable.fileName
        if panel.runModal() == .OK, let url = panel.url { model.exportPhrases(to: url) }
    }

    func tableTitle(_ table: PhraseTable) -> String {
        let kind = table.name.contains("double") ? "双拼" : table.name == "custom_phrase" ? "全拼" : table.name
        let schemas = table.schemas.isEmpty ? "" : " · \(table.schemas.map(model.schemaName).joined(separator: "、"))"
        return kind + schemas
    }

    func choosePhraseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .tabSeparatedText]
        panel.prompt = "导入"
        panel.message = "可以是搜狗导出的自定义短语、Rime 短语表，或一行一个词的文本。重复的会跳过，"
            + (model.noPinyinCodeReason == nil ? "没有编码的词自动配上拼音。" : "当前方案不是拼音方案，请在文件里写上每个词的编码。")
        if panel.runModal() == .OK, let url = panel.url { model.importPhrases(from: url) }
    }
}

// MARK: - Sync

struct SyncView: View {
    @Environment(SettingsModel.self) private var model
    @State private var noDrive = false

    var body: some View {
        Form {
            Section { PaneHeader(title: "同步与备份", subtitle: "换电脑或重装：把全部配置备份成一个文件，到新电脑上恢复。同时用几台 Mac：合并它们学到的词频。", symbol: "arrow.triangle.2.circlepath") }

            BackupSection()

            Section("合并词频：同步目录") {
                LabeledContent("位置") {
                    Text(model.syncDir ?? "默认（配置文件夹里的 sync）").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                if model.missingSyncDir != nil {
                    Label("找不到这个文件夹，可能移动或改名了，或者所在的硬盘没有接上。现在同步不了：接上硬盘，或重新选择文件夹。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("选择文件夹…") { choose() }
                    Button("使用 iCloud 云盘") {
                        let drive = FileManager.default.homeDirectoryForCurrentUser
                            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
                        // Making the folder here would look like syncing and stay on this Mac.
                        noDrive = !FileManager.default.fileExists(atPath: drive.path)
                        guard !noDrive else { return }
                        let folder = drive.appendingPathComponent("RimeLingo/sync")
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        model.setSyncDir(folder.path)
                    }
                    Button("恢复默认") { model.setSyncDir(nil) }.disabled(model.syncDir == nil)
                }
                if noDrive {
                    Label("这台 Mac 还没有打开 iCloud 云盘。先在系统设置点你的名字 › iCloud 里打开它，再回来选。", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                }
                if let id = model.installationID {
                    LabeledContent("本机标识") { Text(id).font(.caption.monospaced()).textSelection(.enabled) }
                }
            }
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("立即同步").font(.body.weight(.medium))
                        Text("把这台 Mac 学到的词频写进同步目录，并合并其他 Mac 写进去的。不会自动同步：每台 Mac 都点一次，再回到第一台点一次，几台就都有了；短语、常用语和设置用上面的备份带过去。").font(.caption).foregroundStyle(.secondary)
                        if let date = model.lastSync {
                            Text("上次同步：\(date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("同步") { Task { await model.syncNow() } }.disabled(model.actions.isBusy)
                }
            }
        }
        .formStyle(.cards)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择"
        if panel.runModal() == .OK, let url = panel.url { model.setSyncDir(url.path) }
    }
}

/// 备份与恢复: one local file with everything the user made; restore asks first and keeps
/// a safety copy of the current state.
private struct BackupSection: View {
    @Environment(SettingsModel.self) private var model
    @State private var includeStats = false
    @State private var pending: BackupManager.Opened?

    var body: some View {
        Section {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("备份到文件").font(.body.weight(.medium))
                    Text("设置与手写配置、常用语与短语、词库订阅、自己的方案与词典、学到的词频。").font(.caption).foregroundStyle(.secondary)
                    Text("翻译模型和接口密钥不在里面，换电脑后要重新下载、重新填写。").font(.caption).foregroundStyle(.secondary)
                    Toggle("同时备份输入统计", isOn: $includeStats).toggleStyle(.checkbox).font(.caption).labeledContentStyle(.automatic)
                }
                Spacer()
                Button("备份…", action: backup).disabled(model.backupActivity != nil)
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("从备份恢复").font(.body.weight(.medium))
                    Text("恢复前会先把当前配置自动备份一份，随时可以退回；已经合并进来的词频会留下。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("恢复…", action: chooseBackup).disabled(model.backupActivity != nil)
            }
            if let activity = model.backupActivity {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(activity).font(.caption).foregroundStyle(.secondary) }
            } else if let notice = model.backupNotice {
                HStack {
                    Label(notice, systemImage: model.backupNoticeIsWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(model.backupNoticeIsWarning ? Theme.warning : Theme.success)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.backupBeforeRestore != nil {
                        Spacer()
                        Button("退回恢复前") { Task { await model.undoRestore() } }.controlSize(.small)
                    }
                }
            }
        } header: {
            HStack {
                Text("备份与恢复")
                Spacer()
                if FileManager.default.fileExists(atPath: model.backupManager.safetyDirectory.path) {
                    Button { NSWorkspace.shared.open(model.backupManager.safetyDirectory) } label: { Label("自动备份", systemImage: "folder") }
                        .buttonStyle(.borderless).controlSize(.small)
                        .help("恢复前自动保存的备份")
                }
            }
        } footer: {
            Text("备份只写到你选择的位置，不上传任何地方。不包含 API Key、可重新生成的编译文件和随 App 附带的词库。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: Binding(get: { pending.map(PendingBackup.init) }, set: { if $0 == nil { pending = nil } })) { item in
            RestoreConfirmation(manifest: item.opened.manifest) {
                let opened = item.opened
                pending = nil
                Task { await model.restoreBackup(opened) }
            } cancel: {
                model.closeBackup(item.opened)
                pending = nil
            }
        }
    }

    private struct PendingBackup: Identifiable {
        let opened: BackupManager.Opened
        var id: Date { opened.manifest.created }
    }

    private func backup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = BackupManager.suggestedName()
        if let type = UTType(filenameExtension: BackupManager.fileExtension) { panel.allowedContentTypes = [type] }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let stats = includeStats
        Task { await model.createBackup(to: url, includeStats: stats) }
    }

    private func chooseBackup() {
        guard let url = BackupPanel.choose() else { return }
        pending = model.openBackup(url)
    }
}

@MainActor
enum BackupPanel {
    static func choose(prompt: String = "检查备份") -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let type = UTType(filenameExtension: BackupManager.fileExtension) { panel.allowedContentTypes = [type, .zip] }
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// What a backup holds, before anything is replaced.
private struct RestoreConfirmation: View {
    let manifest: BackupManager.Manifest
    let restore: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("从备份恢复", systemImage: "clock.arrow.circlepath").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                row("备份时间", manifest.created.formatted(date: .long, time: .shortened))
                if let version = manifest.appVersion { row("来自版本", version) }
                row("设置与订阅", "\(manifest.settingsCount) 个文件")
                row("短语表", "\(manifest.phraseCount) 个")
                row("词频快照", manifest.frequencyCount > 0 ? "\(manifest.frequencyCount) 个（恢复后自动合并）" : "无")
                row("输入统计", manifest.includesStats ? "\(manifest.statsCount) 个文件" : "未包含")
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text("当前的设置、短语和订阅会被替换。恢复前会自动备份当前配置，放在「自动备份」文件夹里。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", action: cancel).keyboardShortcut(.cancelAction)
                Button("恢复", action: restore).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
        .font(.callout)
    }
}

extension View {
    /// Screenshot automation: `--scroll-to <id>` scrolls the pane to that anchor.
    func scrollTargetForScreenshots() -> some View {
        modifier(ScreenshotScroll())
    }
}

private struct ScreenshotScroll: ViewModifier {
    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.onAppear {
                guard let target = LaunchOptions.argument("--scroll-to") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }
}
