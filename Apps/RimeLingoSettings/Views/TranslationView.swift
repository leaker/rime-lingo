import RimeLingoAI
import RimeLingoCore
import SwiftUI

/// Live and selected-text translation: the switch, the target languages with a shortcut
/// each, the submit shortcut and the model. Saved through the features channel, so the
/// input method follows without a deploy or a restart.
struct TranslationView: View {
    @Environment(SettingsModel.self) private var model
    @Binding var selection: Pane?
    /// Why the last recording or restore of a shortcut was refused.
    @State private var refusals: [ShortcutAction: String] = [:]

    /// Why Apple's model cannot translate here right now; nil while it can or is not known yet.
    @State private var builtInProblem: String?

    /// FoundationModels ships with macOS 26; older systems need a custom endpoint.
    private var onDeviceModelSupported: Bool {
        if #available(macOS 26, *) { true } else { false }
    }

    var body: some View {
        let features = model.features
        let bindings = ShortcutBindings(features: features)
        let usesHyMT3 = if case .model = features.translationSource { true } else { false }
        Form {
            Section {
                PaneHeader(title: "翻译", subtitle: "边打字边翻译，或把选中的文字翻译后替换。", symbol: Pane.translation.symbol)
            }

            Section {
                Toggle(isOn: Binding(get: { features.liveTranslation }, set: { on in model.updateFeatures { $0.liveTranslation = on } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("实时翻译")
                        Text("按语言快捷键开启，再按一次关闭，也可以从快捷菜单或输入法菜单开关。开启后打出的字先停在光标处，译文显示在光标旁，只在打字时出现。选中了自己能改的文字时，同一个快捷键翻译选中的部分，选中的已经是那种语言时\(features.polishesTranslation ? "就地润色" : "译成简体中文")；网页正文、PDF 这类不能改的文字翻译不了。关掉这个开关后，语言快捷键不再起作用，翻译选中文字也一起停用；快捷菜单里的「翻译」仍然可用。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle(isOn: Binding(get: { features.polishTranslation }, set: { on in model.updateFeatures { $0.polishTranslation = on } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("翻译时同时润色")
                        // Hy-MT3 takes no instructions about style.
                        Text(usesHyMT3
                            ? "Hy-MT3 只按原文翻译，这个开关对它不起作用。"
                            : "译文会更自然通顺，并顺带修正原文里的错别字和标点；仍是一次请求，不会多等。关闭后按原文直译。实时翻译和翻译选中文字都适用；选中的文字已经是要译成的语言时，就地润色，不换语言。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(usesHyMT3)
            } header: {
                Text("实时翻译")
            }

            Section {
                if bindings.languages.isEmpty {
                    Text("还没有目标语言，先添加一种。").foregroundStyle(.secondary)
                }
                ForEach(bindings.languages, id: \.code) { target in
                    languageRow(target, bindings: bindings)
                }
                let available = TranslationTarget.allCases.filter { !bindings.languages.contains($0) }
                Menu {
                    ForEach(available, id: \.code) { target in
                        Button(target.displayName) {
                            model.updateFeatures { $0.addTranslationLanguage(target, others: model.catalogHotkeys) }
                        }
                    }
                } label: {
                    Label("添加语言", systemImage: "plus")
                }
                .fixedSize()
                .disabled(available.isEmpty)
            } header: {
                Text("目标语言")
            } footer: {
                Text("输入法菜单和快捷菜单里，这里的每种语言都能开启实时翻译，没有快捷键也行。快捷菜单还能把一段文字翻译成其中任何一种，关闭了实时翻译也可以。设置快捷键时，请避开其他应用和系统正在用的。")
            }

            Section {
                // Not clearable: it is the way to insert a translation.
                ActionShortcutRow(action: .submit, title: ShortcutAction.submit.title,
                                  detail: "把译文写进应用；翻译失败时再按一次重试。选中文字翻译时用它替换选区。")
                keyNote("上屏原文", "↩")
                keyNote("关闭翻译", "再按一次语言快捷键")
                keyNote("切换语言", "按另一种语言的快捷键")
                keyNote("原文上屏并关闭翻译", "esc")
                keyNote("关闭选区译文", "esc")
            } header: {
                Text("按键")
            } footer: {
                Text("关闭翻译时，还没上屏的原文会先写进应用，不会丢失。没有未上屏的文字时，esc 照常交给应用。一段最多写 300 字；超过 200 字时先不翻译，按 \(model.keys(.submit)) 才翻译。")
            }

            modelSection(features)
        }
        .formStyle(.cards)
        .onAppear { TranslationModelLibrary.shared.refresh() }
        .onChange(of: model.activationRevision) { TranslationModelLibrary.shared.refresh() }
        // Again when the user comes back: Apple Intelligence is turned on in System Settings.
        .task(id: model.activationRevision) {
            builtInProblem = await FoundationModelsProvider().problem()
        }
    }

    // MARK: - Model

    private func modelSection(_ features: RimeLingoFeatures) -> some View {
        let source = features.translationSource
        return Section {
            ForEach(LocalTranslationModel.all) { LocalModelRow(translationModel: $0) }
            ModelServiceRow()
            onDemandToggle(features)
            ModelChoiceRow(
                title: "macOS 内置翻译",
                detail: onDeviceModelSupported
                    ? "Apple 端侧模型 · 不用下载，也在这台 Mac 上运行 · 准确率比 Hy-MT3 低"
                    : "Apple 端侧模型 · 需要 macOS 26",
                isSelected: source == .builtIn, isEnabled: onDeviceModelSupported
            ) { select(RimeLingoFeatures.builtInTranslation) } trailing: { EmptyView() }
            if onDeviceModelSupported, source == .builtIn, let builtInProblem {
                Label("现在无法翻译：\(builtInProblem)。也可以在上面下载 Hy-MT3。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true).padding(.leading, 26)
            }
            VStack(alignment: .leading, spacing: 10) {
                ModelChoiceRow(
                    title: "自备接口",
                    detail: "OpenAI 兼容接口 · 要翻译的文字会发送到 \(URL(string: features.aiBaseURL)?.host() ?? features.aiBaseURL)",
                    isSelected: source == .endpoint
                ) { select(RimeLingoFeatures.endpointTranslation) } trailing: {
                    Button("配置…") { selection = .ai }.controlSize(.small).fixedSize()
                        .help("在「AI 助手」里填写接口地址、模型和 Key")
                }
                if source == .endpoint {
                    if let missing = TranslationSetup.endpointMissing(features) {
                        HStack(spacing: 8) {
                            Label("现在无法用自备接口翻译：\(missing)。", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                            Button("去填写") { selection = .ai }.controlSize(.small).fixedSize()
                        }
                        .padding(.leading, 26)
                    }
                    Toggle(isOn: Binding(
                        get: { features.aiRemoteAllowed }, set: { on in model.updateFeatures { $0.aiRemoteAllowed = on } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("允许把文字发送到这个接口").font(.callout)
                            Text("和「AI 助手」共用这个开关：润色和自定义动作选用自备接口时，也由它决定能不能发送。")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.leading, 26)
                    if !features.aiRemoteAllowed {
                        Text("没有允许之前，无法用自备接口翻译。").font(.caption).foregroundStyle(Theme.warning).padding(.leading, 26)
                    }
                }
            }
        } header: {
            Text("翻译模型")
        } footer: {
            Text("Hy-MT3 是腾讯开源的翻译模型，在这台 Mac 上运行，要翻译的文字不会离开本机。推荐的是这台 Mac 的内存带得动的最准的一个；下载完成后自动选用，除非你在这期间改选了别的；在那之前仍用现在选中的方式翻译，关闭这个窗口会继续下载。快捷菜单里的「翻译」也用这里选的模型。")
        }
    }

    /// When the model is started. Shown with the first model on this Mac.
    @ViewBuilder
    private func onDemandToggle(_ features: RimeLingoFeatures) -> some View {
        if LocalTranslationModel.all.contains(where: { TranslationModelLibrary.shared.state(of: $0) == .ready }) {
            Toggle(isOn: Binding(
                get: { features.startsTranslationModelOnDemand },
                set: { on in model.updateFeatures { $0.startsTranslationModelOnDemand = on } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("开启翻译功能时才启动翻译服务")
                    Text("打开时，平时只是一个中文输入法：开启翻译才载入 Hy-MT3，要等几秒到二十秒左右；关闭翻译就停止它并释放内存。经常翻译可以关闭这个开关：开机登录后就载入，一直留在内存里，随时可以马上翻译。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func select(_ source: String) {
        TranslationModelLibrary.shared.choiceWasMade()
        model.updateFeatures { $0.translationModel = source }
    }

    // MARK: - Rows

    private func languageRow(_ target: TranslationTarget, bindings: ShortcutBindings) -> some View {
        let action = ShortcutAction.language(target)
        let current = bindings[action]
        let index = bindings.languages.firstIndex(of: target) ?? 0
        return LabeledContent {
            HStack(spacing: 4) {
                KeyRecorder(value: current, placeholder: "未设置") { refusals[action] = model.assign($0, to: action) }
                    .accessibilityLabel("\(action.title)快捷键")
                // Fixed slot so recorders line up whether or not the key is set.
                ZStack {
                    if !current.isEmpty {
                        Button {
                            refusals[action] = nil
                            model.updateFeatures { $0[shortcut: action] = "" }
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("清除快捷键")
                        .accessibilityLabel("清除\(action.title)快捷键")
                    }
                }
                .frame(width: 18)
                Menu {
                    Button("上移") { model.updateFeatures { $0.moveTranslationLanguage(code: target.code, by: -1) } }
                        .disabled(index == 0)
                    Button("下移") { model.updateFeatures { $0.moveTranslationLanguage(code: target.code, by: 1) } }
                        .disabled(index == bindings.languages.count - 1)
                    Divider()
                    Button("移除", role: .destructive) {
                        refusals[action] = nil
                        model.updateFeatures { $0.removeTranslationLanguage(code: target.code) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("更多")
                .accessibilityLabel("更多")
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(target.displayName)
                Text(target.promptName).font(.caption).foregroundStyle(.secondary)
                refusal(for: action)
            }
        }
    }

    @ViewBuilder
    private func refusal(for action: ShortcutAction) -> some View {
        if let refusal = refusals[action] {
            Text(refusal).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A key that is not configurable, shown for reference.
    private func keyNote(_ title: String, _ keys: String) -> some View {
        LabeledContent(title) {
            Text(keys).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Model rows

/// One way to translate, picked like a radio button.
private struct ModelChoiceRow<Trailing: View>: View {
    let title: String
    var badge: String?
    let detail: String
    let isSelected: Bool
    var isEnabled = true
    let select: () -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: select) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isSelected ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
                        .opacity(isEnabled ? 1 : 0.4)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(title)
                            if let badge {
                                Text(badge).font(.caption2.weight(.medium))
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(Theme.success.opacity(0.15), in: Capsule()).foregroundStyle(Theme.success)
                            }
                        }
                        Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ModelChoiceButtonStyle())
            .disabled(!isEnabled)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            trailing
        }
    }
}

/// Keeps the text readable while a row cannot be picked yet: a model is read about before it is downloaded.
private struct ModelChoiceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Whether the selected Hy-MT3 is in memory. Shown as soon as one is on this Mac, also while
/// something else translates: then it says that the model takes no memory any more.
private struct ModelServiceRow: View {
    @Environment(SettingsModel.self) private var model

    private var library: TranslationModelLibrary { .shared }

    var body: some View {
        let ready = LocalTranslationModel.all.filter { library.state(of: $0) == .ready }
        let selected = ready.first { $0.id == model.features.translationModel }
        if !ready.isEmpty {
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Group {
                        if library.service.phase == .loading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Circle().fill(library.service.phase == .ready ? Theme.success : Theme.secondaryText.opacity(0.5))
                                .frame(width: 8, height: 8)
                        }
                    }
                    .frame(width: 16)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                        Text(detail(selected: selected)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if library.service.phase != .stopped {
                    Button("停止") { library.stopService() }.controlSize(.small).fixedSize()
                        .help("结束翻译模型并释放内存。下次翻译时会重新载入。")
                } else if selected != nil {
                    Button("现在载入") { library.loadService() }.controlSize(.small).fixedSize()
                        .disabled(selected?.fits() == false)
                }
            }
        }
    }

    private var title: String {
        switch library.service.phase {
        case .stopped where library.silence == .notRunning: "输入法没有运行"
        case .stopped where library.silence == .busy: "输入法暂时没有回应"
        case .stopped where library.service.failed: "Hy-MT3 翻译服务没有启动成功"
        case .stopped: "Hy-MT3 翻译服务已停止"
        case .loading: "正在载入 \(running?.name ?? "Hy-MT3")…"
        case .ready: "\(running?.name ?? "Hy-MT3") 正在运行"
        }
    }

    private var running: LocalTranslationModel? { LocalTranslationModel.model(id: library.service.model) }

    private func detail(selected: LocalTranslationModel?) -> String {
        switch library.service.phase {
        case .loading: return "载入内存后会先试译一句，通常要几秒到二十秒左右。"
        case .ready:
            let memory = running.map { "已载入内存（模型文件约 \(ByteCountFormatter.string(fromByteCount: $0.byteCount, countStyle: .file))）。" } ?? ""
            return memory + (TranslationModelUpkeep.stopsAfterTranslating(model.features)
                ? "随时可以翻译。关闭翻译后会停止它并释放内存。" : "随时可以翻译。关闭「实时翻译」会停止它并释放内存。")
        case .stopped:
            switch library.silence {
            case .notRunning: return "翻译服务由输入法运行。在任意文本框里切换到灵译输入法，打几个字，再回到这里。"
            case .busy: return "它可能正在应用设置，稍等一会儿再点「现在载入」。"
            case nil: break
            }
            if library.service.failed, library.service.model == selected?.id {
                return "模型没能载入内存。先退出一些占内存的应用，再点「现在载入」；仍然不行就删除这个模型后重新下载。"
            }
            if selected != nil { return "不占用内存。下次翻译时会自动载入，要等几秒到二十秒左右；也可以现在就载入。" }
            let current = switch model.features.translationSource {
            case .builtIn: "现在用 macOS 内置翻译。"
            case .endpoint: "现在用自备接口翻译。"
            case .model: ""
            }
            return "不占用内存。\(current)想再用 Hy-MT3，选中它就行。"
        }
    }
}

struct LocalModelRow: View {
    @Environment(SettingsModel.self) private var model
    let translationModel: LocalTranslationModel
    @State private var confirmsDeletion = false
    /// What the confirmation says will translate afterwards, worked out when it is asked for.
    @State private var afterDeletion = ""

    private var library: TranslationModelLibrary { .shared }
    private var isSelected: Bool { model.features.translationModel == translationModel.id }
    private var isRecommended: Bool { translationModel == .recommended() }

    var body: some View {
        let state = library.state(of: translationModel)
        VStack(alignment: .leading, spacing: 8) {
            ModelChoiceRow(
                title: translationModel.name,
                badge: isRecommended ? "推荐用于这台 Mac" : nil,
                // A model this Mac has too little memory for is not started from anywhere;
                // the detail line says why.
                detail: detail, isSelected: isSelected, isEnabled: state == .ready && (isSelected || translationModel.fits()),
                select: choose
            ) { action(state) }
            if let download = library.downloads[translationModel.id] {
                HStack(spacing: 12) {
                    ProgressView(value: download.fraction).progressViewStyle(.linear).tint(Theme.accent)
                    Text(status(of: download)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                }
                .padding(.leading, 26)
            } else if let failure = library.failures[translationModel.id] {
                Label(failure, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 26)
            } else if library.finishedUnseen.contains(translationModel.id), state == .ready {
                Label("上次的下载已经完成。", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(Theme.success).padding(.leading, 26)
            } else if isSelected, state != .ready {
                // The files were removed: nothing else translates in their place.
                Label("模型文件不在这台 Mac 上，现在无法翻译。请重新下载，或改选其他模型。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true).padding(.leading, 26)
            }
        }
        .confirmationDialog("删除 \(translationModel.name)？", isPresented: $confirmsDeletion) {
            Button("删除", role: .destructive, action: delete)
        } message: {
            Text("会腾出 \(size(translationModel.byteCount))，" + (isSelected ? afterDeletion : "需要时可以重新下载。"))
        }
    }

    private var detail: String {
        var parts = [translationModel.summary, size(translationModel.byteCount)]
        parts.append(translationModel.fits() ? "建议内存 \(translationModel.recommendedMemory) GB 以上" : "至少需要 \(translationModel.minimumMemory) GB 内存，这台 Mac 不够")
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func action(_ state: LocalTranslationModelStore.State) -> some View {
        Group {
            if library.downloads[translationModel.id] != nil {
                Button("停止") { library.stop(translationModel) }
            } else {
                switch state {
                case .ready:
                    Button("删除…", action: askToDelete)
                case let .partial(bytes):
                    HStack(spacing: 8) {
                        Button("继续下载", action: download).help("已下载 \(size(bytes))").disabled(!translationModel.fits())
                        Button { library.delete(translationModel) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("删除已下载的部分").accessibilityLabel("删除已下载的部分")
                    }
                case .absent:
                    // The one to begin with, until the user has chosen.
                    if isRecommended, model.features.translationModel.isEmpty {
                        Button("下载并使用", action: download).buttonStyle(.borderedProminent).disabled(!translationModel.fits())
                    } else {
                        Button("下载", action: download).disabled(!translationModel.fits())
                    }
                }
            }
        }
        .controlSize(.small).fixedSize()
    }

    private func status(of download: TranslationModelLibrary.Download) -> String {
        if download.progress.phase == .checking { return "正在检查已下载的部分…" }
        var text = "\(size(download.progress.completed)) / \(size(download.progress.total))"
        if let seconds = download.secondsLeft {
            text += seconds < 60 ? " · 剩余不到 1 分钟" : " · 剩余约 \(Int((seconds / 60).rounded(.up))) 分钟"
        }
        return text
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func choose() {
        library.choiceWasMade()
        select()
    }

    private func select() { model.updateFeatures { $0.translationModel = translationModel.id } }

    /// Files that were missing under the current choice: choosing it again would change nothing.
    private func download() {
        library.download(translationModel) {
            if !isSelected { select() } else if model.features.liveTranslation, !model.features.startsTranslationModelOnDemand { library.loadService() }
        }
    }

    private func askToDelete() {
        guard isSelected else { return confirmsDeletion = true }
        var without = model.features
        without.translationModel = ""
        Task {
            afterDeletion = await TranslationSetup.afterDeletingModelInUse(
                source: without.translationSource, problem: TranslationSetup.problem(of: without))
            confirmsDeletion = true
        }
    }

    private func delete() {
        // Another model translates only when this one is really gone.
        if library.delete(translationModel), isSelected { model.updateFeatures { $0.translationModel = "" } }
    }
}

extension FoundationModelsProvider {
    /// Why it cannot translate here right now; nil when it can.
    func problem() async -> String? {
        if case let .unavailable(reason) = await availability() { reason } else { nil }
    }
}
