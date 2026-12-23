import AppKit
import RimeLingoAI
import RimeLingoCore
import RimeLingoPanel
import SwiftUI

/// First-run guide: enable the input method, pick 全拼 / 双拼, three habits, the optional
/// smart features, then try it out on sample phrases. Every step starts from the current
/// configuration, and only what the user changed is written.
struct OnboardingView: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var step: Step
    @State private var forward = true
    @Binding var choices: Choices
    @Binding var initial: Choices
    @Binding var loaded: Bool
    @Binding var applying: Bool
    /// Set while the guide is being run again: how to leave it with nothing changed.
    @Binding var undo: GuideUndo?
    let finish: () -> Void

    enum Step: Int, CaseIterable {
        case welcome, enable, scheme, habits, apps, smart, practice, done

        var title: String {
            switch self {
            case .welcome: ""
            case .enable: "启用灵译输入法"
            case .scheme: "你平时怎么打字？"
            case .habits: "候选词怎么显示"
            case .apps: "按应用自动切换中英文"
            case .smart: "智能功能"
            case .practice: "试一试"
            case .done: "准备好了"
            }
        }

        var subtitle: String {
            switch self {
            case .welcome: ""
            case .enable: "在系统设置里添加一次，之后用 ⌃空格 或菜单栏切换。"
            case .scheme: "选你习惯的方式，之后随时可以在「输入方案」里改。"
            case .habits: "三个最常调整的选项，下面是实时预览。"
            case .apps: "看看你装了哪些应用：写代码时默认英文，聊天和写作时默认中文。每个都可以改。"
            case .smart: "都是可选的，之后可以随时在设置里改。默认都在这台 Mac 上处理；填了自己的接口，翻译和润色的文字才会发给它。"
            case .practice: "切换到灵译输入法，在下面的输入框里跟着做。"
            case .done: "常用的操作记在这里。"
            }
        }
    }

    /// What the guide will write. Seeded from the current configuration.
    typealias Choices = SetupChoices

    /// Sample phrases the practice step teaches with (in the phrase table until the guide ends).
    static let samples: [(code: String, text: String, title: String)] = [
        ("ly", "灵译输入法", "产品名"),
        ("wz", "https://example.com", "网址"),
        ("yx", "me@example.com", "邮箱")
    ]

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            AmbientGlow().opacity(step == .welcome || step == .done ? 1 : 0.35)
            VStack(spacing: 0) {
                if step != .welcome { progress.padding(.top, 44) } // clear of the window controls
                ZStack {
                    content(for: step)
                        .id(step)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: 640, maxHeight: .infinity)
                .clipped()
                if step != .welcome { footer.padding(.bottom, 26) }
            }
            .padding(.horizontal, 32)
        }
        // A setting that could not be written is said here as in the panes.
        .overlay(alignment: .bottom) { ErrorBanner() }
        // A sheet does not inherit the window's tint.
        .tint(Theme.accent)
        .background(WindowReader { OnboardingWindow.window = $0 })
        .onChange(of: step) {
            OnboardingWindow.fit(preferredSize, animated: !reduceMotion)
            remember()
        }
        .onChange(of: choices) { remember() }
        .onChange(of: model.appScanPhase) { if step == .apps { OnboardingWindow.fit(preferredSize, animated: !reduceMotion) } }
        .task {
            try? await Task.sleep(for: .milliseconds(80))
            OnboardingWindow.fit(preferredSize, animated: false)
        }
        .onAppear {
            load()
            // Screenshot automation: `--onboarding-step=<n>` opens a given step. One token: a bare
            // number would make AppKit treat it as a document to open and skip the window.
            if let raw = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--onboarding-step=") })?.split(separator: "=").last,
               let n = Int(raw), let target = Step(rawValue: n) { step = target }
        }
    }

    /// The window size each step wants; the window animates between them.
    private var preferredSize: CGSize {
        switch step {
        case .welcome: CGSize(width: 820, height: 600)
        case .enable: CGSize(width: 820, height: 620)
        case .scheme: CGSize(width: 840, height: 660)
        case .habits: CGSize(width: 840, height: 720)
        case .apps: model.appScanPhase == .review && !model.appSuggestions.isEmpty
            ? CGSize(width: 900, height: 780) : CGSize(width: 900, height: 740)
        case .smart: CGSize(width: 840, height: 700)
        case .practice: CGSize(width: 840, height: 700)
        case .done: CGSize(width: 820, height: 660)
        }
    }

    // MARK: - Chrome

    private var progress: some View {
        let steps = Step.allCases.filter { $0 != .welcome }
        return HStack(spacing: 6) {
            ForEach(steps, id: \.self) { item in
                Capsule()
                    .fill(item.rawValue <= step.rawValue ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.12)))
                    .frame(width: item == step ? 26 : 14, height: 5)
            }
        }
        .animation(.snappy, value: step)
        .accessibilityLabel("第 \(step.rawValue) 步，共 \(steps.count) 步")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let kept = undo?.kept {
                Text("\(step.rawValue > Step.smart.rawValue ? "还原并退出" : "退出引导")时：\(kept)")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .frame(maxWidth: 640)
    }

    private var buttons: some View {
        HStack {
            if let undo {
                // Once the choices are applied, leaving takes them back.
                Button(step.rawValue > Step.smart.rawValue ? "还原并退出" : "退出引导") { leave() }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help(undo.explanation)
                    .disabled(applying)
            }
            if step != .done {
                Button("返回") { go(-1) }.buttonStyle(.borderless).disabled(step == .enable)
            }
            Spacer()
            if step == .enable, !model.isInputSourceEnabled {
                Button("稍后再说") { go(1) }.buttonStyle(.borderless).foregroundStyle(.secondary)
            }
            if step == .practice || step == .apps { Button("跳过") { go(1) }.buttonStyle(.borderless).foregroundStyle(.secondary) }
            Button(primaryTitle) { primaryAction() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                // In the practice field Return belongs to the input method.
                .keyboardShortcut(step == .practice ? nil : .defaultAction)
                .disabled(applying)
        }
    }

    private var primaryTitle: String {
        switch step {
        case .apps: model.appScanPhase == .review && !model.appSuggestions.filter(\.selected).isEmpty ? "应用并继续" : "继续"
        case .smart: applying ? "正在应用…" : "应用并继续"
        case .done: "开始使用"
        default: "继续"
        }
    }

    private func primaryAction() {
        switch step {
        case .apps:
            if model.appScanPhase == .review {
                undo?.addedApps += model.appSuggestions.filter(\.selected).map(\.option.bundleID)
                model.applyAppSuggestions()
            }
            go(1)
        case .smart: Task { await apply() }
        case .done: end()
        default: go(1)
        }
    }

    /// Someone coming from another Mac brings everything in a backup file. The guide goes on:
    /// the input method still has to be added in System Settings.
    private func restore() {
        guard !applying, let url = BackupPanel.choose(prompt: "恢复"), let backup = model.openBackup(url) else { return }
        Task {
            applying = true
            defer { applying = false }
            guard await model.restoreBackup(backup) else { return }
            // The steps ahead show what came with the backup.
            GuideProgress.clear()
            loaded = false
            undo = nil
            load()
            undo?.restoredBackup = true
            // The scheme list is the one of the install the backup came from.
            choices.restoredBackup = true
            // Squirrel's files on this Mac would replace what was just restored.
            choices.importSquirrel = false
            initial.importSquirrel = false
            go(1)
        }
    }

    private func end() {
        model.removeSamplePhrases()
        finish()
    }

    /// Leaves a guide that is being run again, with everything as it was before.
    private func leave() {
        if let undo { model.undoGuide(undo) }
        end()
    }

    private func remember() {
        guard loaded else { return }
        GuideProgress(step: step.rawValue, choices: choices, initial: initial, undo: undo).save()
    }

    private func go(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        forward = delta > 0
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.5, bounce: 0.14)) { step = next }
    }

    @ViewBuilder private func content(for step: Step) -> some View {
        switch step {
        case .welcome: WelcomeStep(start: { go(1) }, restore: restore, skip: undo == nil ? end : leave, rerun: undo != nil, activity: applying ? model.backupActivity ?? "正在恢复…" : nil)
        default:
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(step.title).font(.system(size: 26, weight: .bold))
                    Text(step.subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Group {
                    switch step {
                    case .enable: EnableStep()
                    case .scheme: SchemeStep(choices: $choices, initial: initial, replacesShippedList: replacesShippedList)
                    case .habits: HabitsStep(choices: $choices, savedPageSize: initial.pageSize)
                    case .apps: AppsStep()
                    case .smart: SmartStep(choices: $choices)
                    case .practice: PracticeStep(samples: choices.samplePhrases ? Self.samples : [])
                    default: DoneStep(importWanted: choices.importSquirrel)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 30)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Reading and writing

    /// A new install going through the guide for the first time: the scheme list is the
    /// one that ships, and the guide leaves only what was chosen in it.
    private var replacesShippedList: Bool { undo == nil && (choices.replacedShippedList || model.usesShippedSchemeList) }

    private func load() {
        guard !loaded else { return }
        loaded = true
        var current = Choices()
        current.schema = model.enabledSchemas.first ?? "rime_ice"
        if let setting = model.setting("menu.page_size"), case let .int(value)? = model.value(setting) { current.pageSize = value }
        if let setting = model.setting("appearance.candidate_list_layout"), case let .string(value)? = model.value(setting) { current.layout = value }
        let features = model.features
        current.traditional = features.traditional
        current.aiActions = features.aiPolish
        current.stats = features.usageStats
        current.importSquirrel = model.squirrelDirExists && !model.hasImported
        choices = current
        initial = current
        guard let saved = GuideProgress.load() else {
            if UserDefaults.standard.bool(forKey: RerunOnboardingButton.key) { undo = model.guideUndo() }
            return
        }
        choices = .resumed(saved: saved.choices, savedInitial: saved.initial, current: current)
        undo = saved.undo
        step = Step(rawValue: saved.step) ?? .welcome
        // The phrases to practise with were taken out when the guide was left.
        if step == .practice, choices.samplePhrases { model.addSamplePhrases(Self.samples) }
    }

    /// Writes what changed, then lets auto-deploy apply it while the user practises.
    private func apply() async {
        applying = true
        defer { applying = false }
        if choices.importSquirrel, !model.hasImported {
            await model.importSquirrel()
            undo?.importedSquirrel = model.hasImported
        }
        let fresh = replacesShippedList
        if let schemes = choices.schemesToWrite(initial: initial, enabled: model.enabledSchemas, shippedList: fresh,
                                                inUse: model.schemeInUse, importPending: choices.importSquirrel && !model.hasImported) {
            model.setEnabledSchemas(schemes)
            if fresh { choices.replacedShippedList = true }
        }
        if let pageSize = choices.pageSizeToWrite(initial: initial), let setting = model.setting("menu.page_size") {
            model.set(.int(pageSize), for: setting)
        }
        if let layout = choices.layoutToWrite(initial: initial), let setting = model.setting("appearance.candidate_list_layout") {
            model.set(.string(layout), for: setting)
        }
        let wanted = choices
        model.updateFeatures {
            $0.traditional = wanted.traditional
            $0.aiPolish = wanted.aiActions
            $0.usageStats = wanted.stats
        }
        if choices.samplePhrases { model.addSamplePhrases(Self.samples) }
        go(1)
    }
}

// MARK: - Steps

private struct WelcomeStep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    let start: () -> Void
    let restore: () -> Void
    let skip: () -> Void
    let rerun: Bool
    /// Said while a backup is being restored.
    var activity: String?

    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            ZStack {
                GlowRing(size: 132, lineWidth: 3, blur: 14).opacity(shown ? 1 : 0)
                Image("BrandSquare")
                    .resizable()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
                    .scaleEffect(shown ? 1 : 0.86)
            }
            VStack(spacing: 10) {
                Text("欢迎使用灵译输入法").font(.system(size: 30, weight: .bold))
                Text("打中文，也能边打边译成外语。花一分钟，按你的习惯设置好。")
                    .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 12)
            Button(action: start) {
                Text("开始设置").frame(width: 180)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .opacity(shown ? 1 : 0)
            VStack(spacing: 10) {
                if let activity {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(activity) }
                } else {
                    Button("有备份文件？从备份恢复", action: restore)
                        .help("选一个备份文件，恢复后接着设置")
                }
                Button(rerun ? "退出引导" : "跳过引导，直接打开设置", action: skip)
                    .help(rerun ? "设置保持原样" : "之后可以在「关于」里重新运行")
            }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .opacity(shown ? 1 : 0)
            Spacer()
        }
        .disabled(activity != nil)
        .frame(maxWidth: .infinity)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.9, bounce: 0.2).delay(0.1)) { shown = true }
        }
    }
}

enum KeyboardSettings {
    static func open() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

private struct EnableStep: View {
    @Environment(SettingsModel.self) private var model
    @State private var tick = 0

    var body: some View {
        let state = { _ = tick; return model.inputSourceState }()
        let enabled = state == .ready
        VStack(alignment: .leading, spacing: 16) {
            EnableStatusCard(done: enabled,
                       title: enabled ? "已添加到输入法" : state == .needsRelogin ? "还差一步：注销或重启" : "还没有添加",
                       detail: enabled ? "可以用 ⌃空格 或菜单栏的输入法图标切换到「\(InputSourceName.shown())」。原来就开着的应用里如果打不出中文，从菜单栏再选一次，或重新打开那个应用。"
                           : state == .needsRelogin ? "这台 Mac 还没有把「\(InputSourceName.shown())」放进输入法列表，多数时候装完就有；这次注销或重启一次后就会出现。可以先完成后面的设置，重新登录后再切换。"
                           : "打开 系统设置 › 键盘 › 输入法 › 编辑…，点左下角 +，在「简体中文」里选「\(InputSourceName.shown())」。")
            if !enabled {
                // Kept for the relogin state too: the heuristic behind it could be wrong, and
                // adding RimeLingo by hand is the next step either way.
                Button {
                    KeyboardSettings.open()
                } label: {
                    Label("打开键盘设置", systemImage: "keyboard")
                }
                .controlSize(.large)
                Text(state == .needsRelogin ? "重新登录后列表里仍没有「\(InputSourceName.shown())」，再到这里手动添加。"
                                            : "添加后这里会自动变成已完成。第一次添加后，个别应用可能需要重新打开。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        // The system has no change notification for enabled input sources: look again every second.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                tick += 1
            }
        }
        .animation(.snappy, value: enabled)
    }
}

private struct SchemeStep: View {
    @Environment(SettingsModel.self) private var model
    @Binding var choices: OnboardingView.Choices
    let initial: OnboardingView.Choices
    /// The list is still the one that ships: only what is chosen here stays enabled.
    let replacesShippedList: Bool

    private static let doublePinyin: [(id: String, title: String)] = [
        ("double_pinyin_flypy", "小鹤双拼"), ("double_pinyin", "自然码"), ("double_pinyin_mspy", "微软双拼"),
        ("double_pinyin_sogou", "搜狗双拼"), ("double_pinyin_abc", "智能 ABC"), ("double_pinyin_ziguang", "紫光双拼"),
        ("double_pinyin_jiajia", "拼音加加")
    ]

    var body: some View {
        let available = Set(model.availableSchemas.map(\.id))
        let variants = Self.doublePinyin.filter { available.contains($0.id) }
        // While an import is on, the scheme it brings is the one that will take effect.
        let brought = choices.importSquirrel && !model.hasImported ? model.schemeFromSquirrel : nil
        let shown = choices.pickedSchema ? choices.schema : brought?.id ?? choices.schema
        let isDouble = shown.hasPrefix("double_pinyin")
        let isFull = !isDouble && (shown == choices.schema || shown.contains("pinyin") || shown.hasPrefix("rime_"))
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ChoiceCard(selected: isFull, symbol: "character.textbox", title: "全拼", detail: "输入完整拼音，例如 nihao") {
                    pick("rime_ice")
                }
                ChoiceCard(selected: isDouble, symbol: "keyboard", title: "双拼", detail: "每个字两键，例如小鹤双拼 nihk") {
                    pick(isDouble ? shown : variants.first?.id ?? "double_pinyin_flypy")
                }
            }
            if let brought {
                Text(choices.pickedSchema
                    ? "以你在这里选的方案为准；鼠须管的其他方案和设置照样导入。"
                    : "会沿用鼠须管里的方案「\(brought.name)」。想换一种，点上面的卡片。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if isDouble {
                VStack(alignment: .leading, spacing: 8) {
                    Text("双拼方案").font(.subheadline.weight(.semibold))
                    FlowChips(items: variants, selected: shown) { pick($0) }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if replacesShippedList, !choices.restoredBackup, brought == nil {
                Text(onlyEnabledNote)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.squirrelDirExists, !model.hasImported {
                if let failure = SquirrelImporter.Report.loadFailure(model.paths) {
                    Label("没能自动导入鼠须管的配置：\(failure)。打开下面的开关可以再试一次。", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: $choices.importSquirrel) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("导入鼠须管的配置")
                        Text("发现 ~/Library/Rime：复制你的方案、短语和词频快照，原目录只读、不会改动。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }
            if let report = SquirrelImporter.Report.load(model.paths) {
                imported(report)
            }
        }
        .animation(.snappy, value: isDouble)
    }

    private func pick(_ schema: String) {
        choices.schema = schema
        choices.pickedSchema = true
    }

    /// What stays enabled after the guide, said before it is applied.
    private var onlyEnabledNote: String {
        let schemes = choices.schemesToWrite(initial: initial, enabled: model.enabledSchemas, shippedList: true, inUse: model.schemeInUse)
        let alsoKept = (schemes ?? []).dropFirst().first.map { "和正在用的「\(model.schemaName($0))」" } ?? ""
        return "只启用这里选的方案\(alsoKept)；其他方案在「输入方案」页随时可以启用。"
    }

    /// What an import brought over, the automatic one of the first launch included.
    private func imported(_ report: SquirrelImporter.Report) -> some View {
        let lines = report.summary(model.paths, schemes: model.enabledSchemas.map(model.schemaName))
        let fromSquirrel = report.source == RimeLingoPaths.squirrelUserDir.path
        return VStack(alignment: .leading, spacing: 4) {
            Label(fromSquirrel ? "鼠须管的配置已经带过来了" : "你的 RIME 配置已经导入", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
            ForEach(lines, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            ForEach(report.warnings, id: \.self) {
                Text($0).font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

private struct HabitsStep: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Binding var choices: OnboardingView.Choices
    /// The page size in effect when the guide opened.
    let savedPageSize: Int

    /// What an import brings, while one is on.
    private var brought: (pageSize: Int?, layout: String?) {
        choices.importSquirrel && !model.hasImported ? model.habitsFromSquirrel : (nil, nil)
    }
    // Shown is what will take effect: the pick made here, else what the import brings.
    private var shownPageSize: Int { choices.pickedPageSize ? choices.pageSize : brought.pageSize ?? choices.pageSize }
    private var shownLayout: String { choices.pickedLayout ? choices.layout : brought.layout ?? choices.layout }

    var body: some View {
        // Controls in one row, the preview below at full width: a horizontal row of nine
        // candidates needs the room (side by side it pushed the controls off the sheet).
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 28) {
                row("排列") {
                    Picker("", selection: Binding(get: { shownLayout }, set: {
                        choices.layout = $0
                        choices.pickedLayout = true
                    })) {
                        Text("横排").tag("linear")
                        Text("竖排").tag("stacked")
                    }
                }
                row("每页候选") {
                    Picker("", selection: Binding(get: { shownPageSize }, set: {
                        choices.pageSize = $0
                        choices.pickedPageSize = true
                    })) {
                        // A page size set elsewhere (6, say) is listed too, so it shows as selected.
                        ForEach(Set([5, 7, 9, savedPageSize, shownPageSize]).sorted(), id: \.self) { Text("\($0) 个").tag($0) }
                    }
                }
                row("默认输出") {
                    Picker("", selection: $choices.traditional) {
                        Text("简体").tag(false)
                        Text("繁体").tag(true)
                    }
                }
                Spacer(minLength: 0)
            }
            preview
            if brought.pageSize != nil || brought.layout != nil {
                Text("这里显示的是导入鼠须管以后的样子。在这里改过的选项，以你选的为准。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("字体、配色等更多外观在「外观」里调整。").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            content().pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    private var preview: some View {
        var theme = model.theme(dark: colorScheme == .dark)
        theme.layout = shownLayout == "stacked" ? .stacked : .linear
        // Preview size: nine stacked candidates must fit the card.
        theme.fontPoint = min(theme.fontPoint, 15)
        theme.labelFontPoint = min(theme.labelFontPoint, 12)
        theme.commentFontPoint = min(theme.commentFontPoint, 12)
        theme.lineSpacing = min(theme.lineSpacing, 3)
        let words = ["你好", "拟好", "泥壕", "尼豪", "逆号", "你", "呢", "妮", "倪"]
        let texts = words.prefix(shownPageSize).map { choices.traditional ? ScriptConverter.traditional($0) : $0 }
        let state = PanelState(preedit: "ni hao", preeditSelection: NSRange(location: 0, length: 6),
                               candidates: texts.enumerated().map { .init(label: "\($0.offset + 1)", text: $0.element) })
        return PanelPreview(theme: theme, state: state)
            .fixedSize()
            .padding(18)
            .frame(maxWidth: .infinity)
            .frame(height: shownLayout == "stacked" ? 300 : 150)
            .clipped()
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.cardBorder))
            .animation(.snappy, value: choices)
    }
}

private struct SmartStep: View {
    @Environment(SettingsModel.self) private var model
    @Binding var choices: OnboardingView.Choices
    /// Why Apple's on-device model cannot run AI actions here; nil while it can.
    @State private var builtInProblem: String?

    var body: some View {
        VStack(spacing: 10) {
            Label("边打边译不用在这里打开，下一步就能试。", systemImage: "character.bubble")
                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            FeatureToggle(isOn: $choices.aiActions, symbol: "sparkles", title: "AI 润色与自定义动作",
                          detail: "打字时\(model.menuGesture) 或按 \(model.keys(.aiActions))，对选中或刚打的文字润色，或运行你自己写的动作。只有你执行时才处理那一段文字；Apple 端侧模型取决于设备与地区，也可以配置自己的接口。翻译是单独的功能，不受这个开关影响。")
            if choices.aiActions, model.features.aiProvider != "openai", let builtInProblem {
                Label("这台 Mac 上的 Apple 端侧模型现在用不了：\(builtInProblem)。引导结束后到「AI 助手」选「OpenAI 兼容接口」，填自己的接口就能用。",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            FeatureToggle(isOn: $choices.stats, symbol: "chart.bar.xaxis", title: "输入统计",
                          detail: "每天打了多少字、在哪些应用、2–8 字的高频词。不记句子，只存在本机，可随时清空。")
            FeatureToggle(isOn: $choices.samplePhrases, symbol: "text.quote", title: "用示例短语练习",
                          detail: "下一步打 ly 出「灵译输入法」、wz 出网址、yx 出邮箱。引导结束后会自动删除，自己的短语在「自定义短语」里添加。")
        }
        // Asked again when the user returns from System Settings.
        .task(id: model.activationRevision) { builtInProblem = await FoundationModelsProvider().problem() }
    }
}

/// Scans installed apps with a little motion (icons drift in while the scan runs), then
/// lists the recommendations with their default input mode; nothing is written until
/// the user continues.
private struct AppsStep: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var seen: [ScannedIcon] = []
    @State private var scannedCount = 0

    /// The icon is loaded once here: the orbit redraws every frame, and asking NSWorkspace
    /// for 14 icons per frame starved the main actor the scan reports progress on.
    struct ScannedIcon: Identifiable, Equatable {
        let id: String
        let image: NSImage
        let slot: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch model.appScanPhase {
            case let .scanning(fraction, name, _):
                scanning(fraction: fraction, name: name)
            case .review:
                review
            default:
                scanning(fraction: 0, name: "")
            }
        }
        .task {
            if model.appScanPhase != .review { await model.scanInstalledApps() }
        }
        .onChange(of: model.appScanPhase) { _, phase in
            if case let .scanning(_, name, path?) = phase, !name.isEmpty, !seen.contains(where: { $0.id == path }) {
                let slot = scannedCount % OrbitScanner.slots
                scannedCount += 1
                withAnimation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.32)) {
                    seen.removeAll { $0.slot == slot }
                    seen.append(ScannedIcon(id: path, image: NSWorkspace.shared.icon(forFile: path), slot: slot))
                }
            }
        }
    }

    private func scanning(fraction: Double, name: String) -> some View {
        VStack(spacing: 18) {
            OrbitScanner(icons: seen, fraction: fraction, reduceMotion: reduceMotion)
                .frame(width: 440, height: 440)
            VStack(spacing: 6) {
                Text(name.isEmpty ? "正在查看已安装的应用…" : "正在查看 \(name)")
                    .font(.headline).contentTransition(.opacity)
                Text("已查看 \(scannedCount) 个应用 · 只读取应用名称与标识，不读取任何内容")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var review: some View {
        let items = model.appSuggestions
        if items.isEmpty {
            Label("没有需要特别设置的应用。之后可以在「应用」里随时添加。", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        } else {
            let recommended = items.filter(\.selected).count
            Text(summary(recommended: recommended, optional: items.count - recommended))
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().opacity(0.5) }
                        // Rows arrive one after another as an insertion transition: their
                        // resting state is visible, so a missed or interrupted animation can
                        // never leave the list blank (it once stayed at opacity 0).
                        SuggestionRow(suggestion: item)
                            .padding(.vertical, 6)
                            .transition(rowTransition(index))
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cardBorder))
            }
            .frame(maxHeight: 360)
        }
    }

    private func summary(recommended: Int, optional: Int) -> String {
        var parts: [String] = []
        if recommended > 0 { parts.append("\(recommended) 个推荐（已勾选）") }
        if optional > 0 { parts.append("\(optional) 个可选（需要时勾选）") }
        let configured = model.configuredAppCount
        let tail = configured > 0 ? "；已设置过的 \(configured) 个应用保持不变" : ""
        return "找到 " + parts.joined(separator: "、") + tail + "。"
    }

    private func rowTransition(_ index: Int) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return .opacity.combined(with: .offset(y: 10))
            .animation(.spring(duration: 0.4, bounce: 0.2).delay(Double(min(index, 12)) * 0.045))
    }
}

/// The RimeLingo mark at the center with the scan progress as a ring; apps found so far sit
/// on two slowly turning orbits, newest replacing oldest.
private struct OrbitScanner: View {
    static let slots = 14
    let icons: [AppsStep.ScannedIcon]
    let fraction: Double
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let turn = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120) / 120
            ZStack {
                ForEach([110.0, 175.0, 214.0], id: \.self) { radius in
                    Circle().strokeBorder(Color.primary.opacity(radius == 214 ? 0.035 : 0.07), lineWidth: 1)
                        .frame(width: radius * 2, height: radius * 2)
                }
                Circle()
                    .trim(from: 0, to: 0.18)
                    .stroke(AngularGradient(colors: [Theme.accent.opacity(0), Theme.accent.opacity(0.35)], center: .center),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 350, height: 350)
                    .rotationEffect(.degrees(turn * 360 * 6))
                ForEach(icons) { icon in
                    let slot = position(icon.slot, turn: turn)
                    Image(nsImage: icon.image)
                        .resizable()
                        .frame(width: slot.size, height: slot.size)
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                        .offset(x: slot.point.x, y: slot.point.y)
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 5)
                    Circle().trim(from: 0, to: max(0.02, fraction))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.3), value: fraction)
                    Image("BrandSquare").resizable().scaledToFit().frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .frame(width: 112, height: 112)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在扫描已安装的应用，已完成 \(Int(fraction * 100))%")
    }

    /// Six slots on the inner orbit, eight on the outer one, each orbit turning its own way.
    private func position(_ index: Int, turn: Double) -> (point: CGPoint, size: CGFloat) {
        // Even slots fill the inner orbit, odd ones the outer, so both rings grow together.
        let n = index % Self.slots
        let inner = n % 2 == 0 && n / 2 < 6
        let count = inner ? 6.0 : 8.0
        let i = Double(inner ? n / 2 : (n % 2 == 1 ? n / 2 : n / 2 - 6 + 7) % 8)
        let radius = inner ? 110.0 : 175.0
        let angle = (i / count + (inner ? turn : -turn * 0.7) + (inner ? 0 : 1 / 16)) * 2 * .pi
        return (CGPoint(x: cos(angle) * radius, y: sin(angle) * radius), inner ? 44 : 50)
    }
}

/// One task at a time, each with its own fresh field; a finished task checks itself
/// off and the next one slides in. Holding ⌥ is reported by the input method (an event
/// without any text) since the settings app cannot see it.
private struct PracticeStep: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var text = ""
    @State private var done: Set<Int> = []
    /// What the input method reported while the current task was shown.
    @State private var reported: Set<Report> = []
    /// Why Apple's model cannot translate on this Mac; nil while it can or is not known yet.
    @State private var builtInProblem: String?
    @State private var usesRimeLingo = SettingsModel.isTypingWithRimeLingo
    @FocusState private var focused: Bool
    let samples: [(code: String, text: String, title: String)]

    /// Things the text in the field does not tell.
    private enum Report { case menuOpened, translationSubmitted }

    private struct Task {
        let keys: String
        let title: String
        let hint: String
        /// Said once it is done, for what is left to do.
        var after: String?
        var translates = false
        let check: (String, Set<Report>) -> Bool
    }

    private var tasks: [Task] {
        // Short phrase codes work the same in 全拼 and every 双拼 layout.
        var list: [Task] = []
        for sample in samples {
            let phrase = PracticePhrase(code: sample.code, sample: sample.text, in: model.phrases)
            list.append(Task(keys: phrase.code,
                             title: "输入 \(phrase.code)，得到\(phrase.isSample ? sample.title : "你自己的短语")",
                             hint: "短语排在第一位，按空格上屏：\(phrase.texts[0])") { text, _ in phrase.isDone(by: text) })
        }
        let holds = model.features.menuHoldKey != .off, menu = model.menuKeys
        list.append(Task(keys: menu, title: "\(holds ? "长按" : "按") \(menu) 打开快捷菜单",
                         hint: "先打几个拼音，再\(holds ? "单独按住 \(menu)，不到半秒菜单就会出现" : "按 \(menu)")。菜单里用数字选常用语、符号等，esc 关闭。") { _, reported in
            reported.contains(.menuOpened)
        })
        let bindings = ShortcutBindings(features: model.features)
        if model.features.liveTranslation, let language = bindings.languages.first(where: { !bindings[.language($0)].isEmpty }) {
            let toggle = HotkeyFormatter.display(bindings[.language(language)]), submit = model.keys(.submit)
            list.append(Task(keys: toggle, title: "边打字边翻译成\(language.displayName)",
                             hint: "按 \(toggle) 开启，打一句中文，译文出现后按 \(submit) 换成译文。"
                                 + "第一次可能要等几秒；提示无法翻译时，可以先跳过这一项，之后在「翻译」里选翻译模型。",
                             after: "再按一次 \(toggle) 关闭翻译", translates: true) { _, reported in reported.contains(.translationSubmitted) })
        }
        return list
    }

    var body: some View {
        let all = tasks
        let task = all[min(index, all.count - 1)]
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 8) {
                ForEach(all.indices, id: \.self) { i in
                    Image(systemName: done.contains(i) ? "checkmark.circle.fill" : i == index ? "circle.inset.filled" : "circle")
                        .foregroundStyle(done.contains(i) ? AnyShapeStyle(Theme.success) : i == index ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }
                Spacer()
                if model.actions.isBusy {
                    Label("正在应用你的设置…", systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text(task.keys).font(.system(.title3, design: .monospaced).weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .foregroundStyle(Theme.accentText)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.title).font(.title3.weight(.semibold))
                        Text(task.hint).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                TextField("在这里打字…", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(done.contains(index) ? Theme.success : Theme.accent.opacity(0.5), lineWidth: done.contains(index) ? 2 : 1))
                if !usesRimeLingo {
                    Label("现在用的是别的输入法。按 ⌃空格，或点菜单栏右侧的输入法图标，换成「\(InputSourceName.shown())」。", systemImage: "keyboard.badge.ellipsis")
                        .font(.callout).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                }
                if task.translates, !done.contains(index), let translationProblem { downloadOffer(translationProblem) }
                if done.contains(index) {
                    Label(index + 1 < all.count ? "完成，下一项…" : task.after.map { "完成。\($0)" } ?? "全部完成", systemImage: "checkmark.seal.fill")
                        .font(.callout.weight(.medium)).foregroundStyle(Theme.success)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .id(index)
            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                               removal: .move(edge: .leading).combined(with: .opacity)))
            HStack {
                Button("上一项") { move(to: index - 1) }.buttonStyle(.borderless).disabled(index == 0)
                Spacer()
                Button(index + 1 < all.count ? "跳过这一项" : "") { move(to: index + 1) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(index + 1 >= all.count)
            }
            .font(.callout)
        }
        .task(id: model.activationRevision) {
            TranslationModelLibrary.shared.refresh()
            builtInProblem = await FoundationModelsProvider().problem()
        }
        // Each task has its own field (`.id(index)`), which exists only after its transition
        // has started: ask for focus once now and once when the field has settled.
        .task(id: index) {
            focused = true
            try? await _Concurrency.Task.sleep(for: .milliseconds(450))
            focused = true
        }
        .onChange(of: text) { _, value in evaluate(value) }
        .onChange(of: reported) { evaluate(text) }
        .onReceive(DistributedNotificationCenter.default().publisher(for: SettingsModel.inputSourceChanged)
            .receive(on: DispatchQueue.main)) { _ in usesRimeLingo = SettingsModel.isTypingWithRimeLingo }
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.leelib.rimelingo.menu.opened"))) { _ in
            reported.insert(.menuOpened)
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("com.leelib.rimelingo.live.submitted"))) { _ in
            reported.insert(.translationSubmitted)
        }
    }

    /// The first translation is made here: a Mac whose system cannot translate gets the model
    /// that can, right away.
    private func downloadOffer(_ problem: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("这台 Mac 现在还不能翻译：\(problem)。下载翻译模型就能用，也可以先跳过，下载会继续。", systemImage: "arrow.down.circle")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            LocalModelRow(translationModel: .recommended())
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Why nothing translates right now; nil while something does.
    private var translationProblem: String? {
        model.features.translationSource == .builtIn ? builtInProblem : nil
    }

    private func evaluate(_ value: String) {
        let all = tasks
        guard all.indices.contains(index), !done.contains(index), all[index].check(value, reported) else { return }
        withAnimation(.snappy) { _ = done.insert(index) }
        let finished = index
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            if index == finished, finished + 1 < all.count { move(to: finished + 1) }
        }
    }

    private func move(to target: Int) {
        guard tasks.indices.contains(target) else { return }
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.45, bounce: 0.12)) {
            index = target
            text = ""
        }
        reported = [] // it has to happen on this task
        DispatchQueue.main.async { focused = true }
    }
}

private struct DoneStep: View {
    @Environment(SettingsModel.self) private var model
    /// The guide was asked to import Squirrel's setup.
    let importWanted: Bool

    private var importMissing: Bool { importWanted && !model.hasImported }

    private var outcome: SetupOutcome {
        var failure: String?
        if case let .failed(message) = model.deployState { failure = message }
        return .resolve(failure: failure, importMissing: importMissing,
                        deploying: model.actions.isBusy, pending: model.hasPendingChanges)
    }

    @ViewBuilder private var result: some View {
        switch outcome {
        case .applying:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在应用设置…").font(.callout).foregroundStyle(.secondary)
            }
        case .applied:
            Label("设置已生效", systemImage: "checkmark.circle.fill").font(.callout.weight(.medium)).foregroundStyle(Theme.success)
        case let .failed(reason):
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(importMissing ? "导入没有完成" : "设置没有应用成功，输入法仍在用之前的设置")
                        .font(.callout.weight(.medium))
                    Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                }
                Spacer(minLength: 0)
                Button("重试") {
                    Task {
                        if importMissing { await model.importSquirrel() }
                        await model.deploy()
                    }
                }
            }
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    var body: some View {
        let bindings = ShortcutBindings(features: model.features)
        let language = bindings.languages.first { !bindings[.language($0)].isEmpty }
        let tips: [(String, String, String)] = [
            (model.modeKeyName.replacingOccurrences(of: " Shift", with: "⇧").replacingOccurrences(of: "Shift", with: "⇧"), "切换中英文", model.modeScopeDetail),
            (model.menuKeys, "快捷菜单", "打字时\(model.features.menuHoldKey == .off ? "按一下" : "长按")：常用语、符号、高频词、翻译"),
            (model.keys(.aiActions), "处理选中或刚打的文字",
             model.features.aiPolish ? "翻译、润色、简繁转换，或你自己写的动作" : "翻译、简繁转换；打开「AI 助手」后还能润色"),
        ] + (model.setting("keys.toggle_traditionalization").flatMap(model.value)?.boolValue == false ? [] : [
            ("⌃⇧4", "简繁切换", "临时切换输出简体或繁体")
        ]) + (model.features.liveTranslation ? language.map {
            [(HotkeyFormatter.display(bindings[.language($0)]), "边打字边翻译", "再按一次关闭；选中文字时按它，翻译选中的部分")]
        } ?? [] : [])
        VStack(spacing: 10) {
            result
            ForEach(tips + [("菜单栏", "打开设置", "用着灵译输入法时，点菜单栏里的输入法图标，选「灵译输入法设置…」")], id: \.0) { key, title, detail in
                HStack(spacing: 14) {
                    Text(key).font(.system(.body, design: .rounded).weight(.semibold))
                        .frame(minWidth: 56)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body.weight(.medium))
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

// MARK: - Pieces

private struct EnableStatusCard: View {
    let done: Bool
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: done ? "checkmark.seal.fill" : "keyboard.badge.ellipsis")
                .font(.system(size: 26))
                .foregroundStyle(done ? AnyShapeStyle(Theme.success) : AnyShapeStyle(Theme.accent))
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(done ? Theme.success.opacity(0.5) : Theme.cardBorder))
    }
}

private struct ChoiceCard: View {
    let selected: Bool
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(selected ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
                Text(title).font(.title3.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? Theme.accent : Theme.cardBorder, lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled() // the selection outline is the only highlight
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct FlowChips: View {
    let items: [(id: String, title: String)]
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.id) { item in
                Button { pick(item.id) } label: {
                    Text(item.title).font(.callout.weight(item.id == selected ? .semibold : .regular))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(item.id == selected ? AnyShapeStyle(Theme.accent.opacity(0.14)) : AnyShapeStyle(Theme.card),
                                    in: Capsule())
                        .overlay(Capsule().strokeBorder(item.id == selected ? Theme.accent : Theme.cardBorder))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct FeatureToggle: View {
    @Binding var isOn: Bool
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
                .frame(width: 34, height: 34)
                .background((isOn ? Theme.accent : Color.primary).opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden()
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.snappy, value: isOn)
    }
}

/// The turning ring of colour the candidate panel wears for AI, as a SwiftUI view.
private struct GlowRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: CGFloat
    let lineWidth: CGFloat
    let blur: CGFloat
    @State private var angle = 0.0

    static let colors: [Color] = [
        Color(red: 0.10, green: 0.60, blue: 1.00), Color(red: 0.13, green: 0.83, blue: 0.93), Color(red: 0.20, green: 0.83, blue: 0.60),
        Color(red: 0.98, green: 0.75, blue: 0.14), Color(red: 0.20, green: 0.83, blue: 0.60), Color(red: 0.13, green: 0.83, blue: 0.93),
        Color(red: 0.10, green: 0.60, blue: 1.00)
    ]

    var body: some View {
        let ring = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .strokeBorder(AngularGradient(colors: Self.colors, center: .center, angle: .degrees(angle)), lineWidth: lineWidth)
            .frame(width: size, height: size)
        ZStack {
            ring.blur(radius: blur).opacity(0.8)
            ring.opacity(0.9)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) { angle = 360 }
        }
    }
}

/// Soft colour washes behind the guide.
private struct AmbientGlow: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.10, green: 0.60, blue: 1.00).opacity(0.10)).frame(width: 420).blur(radius: 90).offset(x: -220, y: -160)
            Circle().fill(Color(red: 0.20, green: 0.83, blue: 0.60).opacity(0.08)).frame(width: 380).blur(radius: 90).offset(x: 240, y: 180)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Presentation

/// On first launch (or with `--onboarding`) the window shows only the guide, the way
/// Mac apps greet a new user; the settings appear once it is done. 「关于」 can run it again.
private struct OnboardingHost: ViewModifier {
    var bypassed = false
    /// Takes the window off 「关于」, which stays in front of the guide.
    var reveal: () -> Void = {}
    // Visiting About may remove the guide view; keep its progress and unsaved choices here.
    @State private var step: OnboardingView.Step = .welcome
    @State private var choices = OnboardingView.Choices()
    @State private var initial = OnboardingView.Choices()
    @State private var loaded = false
    @State private var applying = false
    @State private var undo: GuideUndo?
    @AppStorage("onboarding.completed") private var completed = false
    @State private var presented = OnboardingHost.shouldShow(completed: UserDefaults.standard.bool(forKey: "onboarding.completed"))

    func body(content: Content) -> some View {
        ZStack {
            if presented && !bypassed {
                OnboardingView(step: $step, choices: $choices, initial: $initial, loaded: $loaded, applying: $applying, undo: $undo) {
                    GuideProgress.clear()
                    UserDefaults.standard.removeObject(forKey: RerunOnboardingButton.key)
                    completed = true
                    withAnimation(.easeInOut(duration: 0.35)) { presented = false }
                    OnboardingWindow.restore()
                }
                .frame(minWidth: 700, minHeight: 540)
                // Full-bleed: no title bar band, only the window controls over the guide.
                .ignoresSafeArea()
                .toolbar(removing: .title)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .transition(.opacity)
            } else {
                content.frame(minWidth: 900, minHeight: 620).transition(.opacity)
            }
        }
        .onChange(of: completed) { _, done in
            if !done {
                step = .welcome
                choices = OnboardingView.Choices()
                initial = OnboardingView.Choices()
                loaded = false
                applying = false
                undo = nil
                reveal()
                withAnimation(.easeInOut(duration: 0.35)) { presented = true }
            }
        }
    }

    static func shouldShow(completed: Bool) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--onboarding") { return true }
        // Screenshot automation opens panes directly; never cover them.
        return !completed && LaunchOptions.pane == nil
    }
}

extension View {
    func onboardingHost(bypassed: Bool = false, reveal: @escaping () -> Void = {}) -> some View {
        modifier(OnboardingHost(bypassed: bypassed, reveal: reveal))
    }
}

/// 「新手引导」 in 关于.
struct RerunOnboardingButton: View {
    static let key = "onboarding.rerun"
    @AppStorage("onboarding.completed") private var completed = false

    var body: some View {
        Button("重新运行") {
            GuideProgress.clear()
            UserDefaults.standard.set(true, forKey: Self.key)
            completed = false
        }
    }
}

/// Resizes the settings window for onboarding (kept centered, inside the screen) and
/// puts it back afterwards.
@MainActor
enum OnboardingWindow {
    static weak var window: NSWindow? { didSet { if original == nil, let window { original = window.frame } } }
    private static var original: NSRect?

    static func fit(_ size: CGSize, animated: Bool) {
        guard let window, let screen = window.screen?.visibleFrame else { return }
        let width = min(size.width, screen.width - 40), height = min(size.height, screen.height - 40)
        var frame = NSRect(x: window.frame.midX - width / 2, y: window.frame.maxY - height, width: width, height: height)
        frame.origin.x = min(max(frame.minX, screen.minX + 20), screen.maxX - width - 20)
        frame.origin.y = min(max(frame.minY, screen.minY + 20), screen.maxY - height - 20)
        guard frame.integral != window.frame.integral else { return }
        window.setFrame(frame, display: true, animate: animated)
    }

    static func restore() {
        guard let window, let original else { return }
        let target = NSRect(origin: original.origin,
                            size: CGSize(width: max(original.width, 900), height: max(original.height, 620)))
        window.setFrame(target, display: true, animate: true)
        self.original = nil
    }
}

/// Hands the hosting NSWindow to a closure once the view is in a window.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let window = view.window { found(window) } }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        if let window = view.window { found(window) }
    }
}
