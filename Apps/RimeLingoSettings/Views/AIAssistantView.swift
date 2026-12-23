import RimeLingoAI
import RimeLingoCore
import SwiftUI

/// The user's own AI actions: a name for the menu and a prompt. Presets fill both in.
private struct CustomActionsSection: View {
    @Environment(SettingsModel.self) private var model
    @State private var deleting: RimeLingoFeatures.AIAction?

    static let presets: [(name: String, prompt: String)] = [
        ("更口语", "把这段话改得更口语、自然，像平时聊天那样，保持原意。"),
        ("更礼貌", "把这段话改得更礼貌、得体，适合发给同事或客户，保持原意。"),
        ("总结成一句", "用一句话概括这段话的要点。"),
        ("修正错别字", "只修正错别字、标点和明显的语病，不要改动措辞和语气。"),
        ("扩写", "在保持原意的前提下，把这段话扩写得更完整、更有条理。")
    ]

    var body: some View {
        Section {
            ForEach(model.features.aiActions) { action in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        CommitTextField(value: action.name, placeholder: "名称（显示在快捷菜单里）") { name in
                            model.updateFeatures { features in
                                if let index = features.aiActions.firstIndex(where: { $0.id == action.id }) { features.aiActions[index].name = name }
                            }
                        }
                        .frame(width: 220)
                        Spacer()
                        Button(role: .destructive) {
                            // A prompt the user wrote is gone for good; an empty one is no loss.
                            if action.prompt.isEmpty { delete(action) } else { deleting = action }
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("删除这个动作")
                            .accessibilityLabel("删除动作「\(action.name)」")
                    }
                    CommitTextField(value: action.prompt, placeholder: "提示词：告诉 AI 怎么处理这段文字", maxWidth: .infinity) { prompt in
                        model.updateFeatures { features in
                            if let index = features.aiActions.firstIndex(where: { $0.id == action.id }) { features.aiActions[index].prompt = prompt }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    if let note = model.features.note(for: action) {
                        Label(note, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Menu {
                ForEach(Self.presets, id: \.name) { preset in
                    Button(preset.name) { model.updateFeatures { $0.aiActions.append(.init(name: preset.name, prompt: preset.prompt)) } }
                }
                Divider()
                Button("空白动作…") { model.updateFeatures { $0.aiActions.append(.init(name: "新动作", prompt: "")) } }
            } label: {
                Label("添加动作", systemImage: "plus")
            }
            .fixedSize()
        } header: {
            Text("自定义动作")
        } footer: {
            Text("自定义动作会出现在快捷菜单的「AI 处理」里，排在「翻译」「润色」「简繁转换」之后，用数字键选择。")
        }
        .confirmationDialog("删除动作「\(deleting?.name ?? "")」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { action in
            Button("删除", role: .destructive) { delete(action) }
        } message: { _ in Text("它的提示词会一起删除。") }
    }

    private func delete(_ action: RimeLingoFeatures.AIAction) {
        model.updateFeatures { $0.aiActions.removeAll { $0.id == action.id } }
    }
}

struct AIAssistantView: View {
    @Environment(SettingsModel.self) private var model
    @State private var apiKey = ""
    @State private var availability: AIAvailability?
    /// Outcome of the last connection check (OpenAI-compatible endpoint).
    @State private var check: ConnectionCheck = .idle
    /// Counts what the shown status is about. An answer to an earlier question (another key,
    /// address or model) is dropped.
    @State private var checkNumber = 0

    /// What was typed as the address is no web address; it is not saved.
    @State private var addressIsWrong = false
    @State private var confirmsKeyRemoval = false

    enum ConnectionCheck: Equatable {
        case idle, running
        case passed(OpenAICompatibleProvider.Verification)
        case failed(String)
    }

    private var request: String {
        get { model.drafts.request }
        nonmutating set { model.drafts.request = newValue }
    }
    private var working: PageDrafts.Tool? {
        get { model.drafts.working }
        nonmutating set { model.drafts.working = newValue }
    }
    private var result: ConfigAssistant.Result? {
        get { model.drafts.result }
        nonmutating set { model.drafts.result = newValue }
    }
    private var sourceText: String {
        get { model.drafts.sourceText }
        nonmutating set { model.drafts.sourceText = newValue }
    }
    private var terms: [VocabularyExtractor.Term] {
        get { model.drafts.terms }
        nonmutating set { model.drafts.terms = newValue }
    }
    private var chosen: Set<String> {
        get { model.drafts.chosen }
        nonmutating set { model.drafts.chosen = newValue }
    }
    private var message: String? {
        get { model.drafts.message }
        nonmutating set { model.drafts.message = newValue }
    }
    private var messageFollowsApply: Bool {
        get { model.drafts.messageFollowsApply }
        nonmutating set { model.drafts.messageFollowsApply = newValue }
    }

    // rimelingo/features.json is the only place these are kept: the input method reads it, and
    // a restored backup or a synced file has to show here.
    private var usesEndpoint: Bool { model.features.aiProvider == "openai" }
    /// Translation may use the endpoint while everything else stays with Apple's model.
    private var showsEndpoint: Bool { usesEndpoint || model.features.translationSource == .endpoint }
    private var baseURL: String { model.features.aiBaseURL }
    private var modelName: String { model.features.aiModel }
    private var extraJSON: String { model.features.aiExtraJSON }
    private var endpoint: URL? { OpenAICompatibleProvider.normalizedAddress(baseURL).flatMap { URL(string: $0) } }
    private var host: String { endpoint?.host() ?? baseURL }
    private var keyIsOptional: Bool { endpoint.map(OpenAICompatibleProvider.worksWithoutKey) ?? false }
    private var credentials: CredentialStore { CredentialStore(account: "openai-compatible") }
    private var hasSavedKey: Bool { _ = availability; return endpoint.flatMap { credentials.read(for: $0) } != nil }
    /// The saved key belongs to another address and is not sent to this one.
    private var keyIsForAnotherAddress: Bool { !hasSavedKey && credentials.read() != nil }
    /// Why the tools on this page cannot run now, nil when they can.
    private var blockedReason: String? {
        if usesEndpoint, !model.features.aiRemoteAllowed { return "要先在上面允许把文字发送到 \(host)。" }
        if case let .unavailable(reason) = availability { return reason }
        return nil
    }
    private var canRun: Bool { blockedReason == nil && availability?.isAvailable == true && working == nil }

    /// Result of the last check, in words: which model answered and how fast, or why not.
    @ViewBuilder private var connectionStatus: some View {
        switch check {
        case .running:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在验证…").foregroundStyle(.secondary) }
        case let .passed(result):
            Label("可用 · \(result.model) · \(result.seconds.formatted(.number.precision(.fractionLength(1)))) 秒", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
                .help("模型回复：\(result.reply)")
        case let .failed(reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        case .idle:
            Text(hasSavedKey ? "已保存 Key，尚未验证" : keyIsForAnotherAddress && !keyIsOptional ? "已保存的 Key 属于另一个接口地址，要为这个地址重新填写" : keyIsOptional ? "本机或局域网接口可以不填 Key，尚未验证" : "尚未配置 API Key")
                .foregroundStyle(.secondary)
        }
    }

    /// Each vendor's way of turning the model's thinking off. One click merges
    /// the fields into the custom-JSON box; nothing else is touched.
    struct ThinkingPreset {
        var title: String
        var hint: String
        var fields: [String: Any]
    }

    static let thinkingPresets: [ThinkingPreset] = [
        .init(title: "DeepSeek", hint: "DeepSeek：官方 thinking 参数", fields: ["thinking": ["type": "disabled"]]),
        .init(title: "Gemini", hint: "Gemini（OpenAI 兼容接口）", fields: ["reasoning_effort": "none"]),
        .init(title: "GLM", hint: "智谱 GLM", fields: ["thinking": ["type": "disabled"]]),
        .init(title: "Kimi", hint: "Kimi / Moonshot：官方 thinking 参数", fields: ["thinking": ["type": "disabled"]]),
        .init(title: "OpenAI", hint: "OpenAI：仅 gpt-5.1 及之后的推理模型支持 none；更早的推理模型最低只到 minimal，非推理模型带此字段会报错", fields: ["reasoning_effort": "none"]),
        .init(title: "OpenRouter", hint: "OpenRouter 统一参数，适用于 Claude 等模型", fields: ["reasoning": ["effort": "none"]]),
        .init(title: "Qwen", hint: "通义 Qwen / vLLM 部署", fields: ["enable_thinking": false])
    ]

    /// Parses the box as a JSON object. nil = empty or not a valid JSON object.
    private var extraJSONObject: [String: Any]? {
        let trimmed = extraJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// Live verdict under the box: field count when valid, a hint when not.
    @ViewBuilder private var extraJSONStatus: some View {
        let trimmed = extraJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            EmptyView()
        } else if let object = extraJSONObject {
            Label("JSON 有效，将合并 \(object.keys.filter { !OpenAICompatibleProvider.reservedKeys.contains($0) }.count) 个字段", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.success)
        } else {
            Label("不是合法的 JSON 对象，不会被发送", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
        }
    }

    /// Merges a preset's fields into the box. Merges into the existing object
    /// when it parses; non-empty invalid JSON is left alone so the user does
    /// not lose a half-written object.
    private func mergeFields(_ fields: [String: Any]) {
        let trimmed = extraJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, extraJSONObject == nil { return }
        var object = extraJSONObject ?? [:]
        for (key, value) in fields { object[key] = value }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        model.updateFeatures { $0.aiExtraJSON = text }
    }

    private func saveAddress(_ text: String) {
        guard let address = OpenAICompatibleProvider.normalizedAddress(text) else {
            addressIsWrong = true
            return
        }
        addressIsWrong = false
        model.updateFeatures { $0.aiBaseURL = address }
    }

    private func saveKeyAndVerify() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        NotificationCenter.default.post(name: .finishEditing, object: nil)
        discardCheck()
        guard !addressIsWrong, let endpoint else {
            check = .failed("先填写有效的接口地址，再保存 Key")
            return
        }
        guard credentials.write(key, for: endpoint) else {
            check = .failed("Key 没有保存成功，检查磁盘空间后再试")
            return
        }
        apiKey = ""
        Task {
            await verify()
            availability = await provider.availability()
        }
    }

    /// Forgets the status, and with it any answer still on its way.
    private func discardCheck() {
        checkNumber += 1
        check = .idle
    }

    private func removeKey() {
        discardCheck()
        check = credentials.write(nil) ? .idle : .failed("Key 没有删掉，仍保存在这台 Mac 上。检查磁盘空间后再试")
        Task { availability = await provider.availability() }
    }

    /// One small request with the saved address, model and key.
    private func verify() async {
        // A field still being edited counts as it stands.
        NotificationCenter.default.post(name: .finishEditing, object: nil)
        guard !addressIsWrong, let endpoint else {
            check = .failed("接口地址不是有效的网址")
            return
        }
        checkNumber += 1
        let number = checkNumber
        check = .running
        let outcome: ConnectionCheck
        do {
            outcome = .passed(try await OpenAICompatibleProvider(baseURL: endpoint, model: modelName, extraFieldsJSON: extraJSON).verify())
        } catch let error as AIError {
            outcome = .failed(error.description)
        } catch {
            outcome = .failed(error.localizedDescription)
        }
        // Changed meanwhile: the answer is about something else.
        if number == checkNumber { check = outcome }
    }

    private var provider: any AIProvider {
        if usesEndpoint, let endpoint {
            return OpenAICompatibleProvider(baseURL: endpoint, model: modelName, extraFieldsJSON: extraJSON)
        }
        return FoundationModelsProvider()
    }

    /// FoundationModels ships with macOS 26; older systems need a custom endpoint.
    private var onDeviceModelSupported: Bool {
        if #available(macOS 26, *) { true } else { false }
    }

    var body: some View {
        Form {
            Section {
                PaneHeader(title: "AI 助手",
                           subtitle: onDeviceModelSupported
                               ? "用一句话修改配置、从文章里挑出新词。可选功能，默认使用本机端侧模型。"
                               : "用一句话修改配置、从文章里挑出新词。可选功能；本机端侧模型需要 macOS 26，可改用自备接口。",
                           symbol: "wand.and.sparkles")
            }

            Section {
                Label {
                    Text("AI 只会看到：你在这里输入或粘贴的文字，你主动执行动作时的那段文字（草稿、选中的文字或刚打的字），以及公开的设置目录。不执行动作时，你打的字不会发给 AI；高频词统计和词频数据永远不会。")
                } icon: { Image(systemName: "lock.shield").foregroundStyle(Theme.success) }
                .font(.callout)
            }

            Section("模型") {
                Picker("提供方", selection: Binding(
                    get: { usesEndpoint ? "openai" : "apple" }, set: { value in model.updateFeatures { $0.chooseAIProvider(value) } })) {
                    Text(onDeviceModelSupported ? "Apple 端侧模型（本机，推荐）" : "Apple 端侧模型（需要 macOS 26）").tag("apple")
                    Text("OpenAI 兼容接口（自备 Key）").tag("openai")
                }
                if case .model = model.features.translationSource {
                    Text("Hy-MT3 只用来翻译；润色、自定义动作和本页的工具用这里选的模型。").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("润色、自定义动作和本页的工具用这里选的模型；翻译用哪个，在「翻译」页另外选。").font(.caption).foregroundStyle(.secondary)
                }
                if showsEndpoint {
                    if !usesEndpoint {
                        Text("「翻译」页选了自备接口，在下面填写。").font(.caption).foregroundStyle(.secondary)
                    }
                    LabeledContent("接口地址") {
                        CommitTextField(value: baseURL, placeholder: "https://api.openai.com/v1", maxWidth: 320, commit: saveAddress)
                            .multilineTextAlignment(.trailing).frame(width: 320)
                    }
                    if addressIsWrong {
                        Label("这不是有效的网址，没有保存。应当像 https://api.openai.com/v1，或本机的 http://localhost:11434/v1。",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(Theme.warning)
                    }
                    LabeledContent("模型") {
                        CommitTextField(value: modelName, placeholder: "gpt-5-mini", maxWidth: 320) { name in
                            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                            model.updateFeatures { $0.aiModel = name.isEmpty ? RimeLingoFeatures().aiModel : name }
                        }
                        .multilineTextAlignment(.trailing).frame(width: 320)
                    }
                    HStack {
                        Text("API Key").frame(maxWidth: .infinity, alignment: .leading)
                        SecureField("", text: $apiKey, prompt: Text(hasSavedKey ? "已保存，输入新的可替换" : keyIsOptional ? "可以不填" : "粘贴 API Key"))
                            .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 250)
                            .onSubmit(saveKeyAndVerify)
                        Button("保存并验证", action: saveKeyAndVerify)
                            .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if hasSavedKey || keyIsForAnotherAddress {
                            Button("删除 Key…", role: .destructive) { confirmsKeyRemoval = true }
                        }
                    }
                    .confirmationDialog("删除保存在这台 Mac 上的 API Key？", isPresented: $confirmsKeyRemoval) {
                        Button("删除", role: .destructive, action: removeKey)
                    } message: { Text("之后要用这个接口，需要重新填写。服务商那边的 Key 不受影响。") }
                    Toggle(isOn: Binding(get: { model.features.aiRemoteAllowed }, set: { on in model.updateFeatures { $0.aiRemoteAllowed = on } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("允许把要处理的文字发送到 \(host)")
                            Text("AI 处理、实时翻译（选了自备接口时）和本页的工具都由它决定能不能发送。关闭时，用到这个接口的功能会停用。换到另一台服务器的地址后需要重新打开。")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    DisclosureGroup("高级选项：自定义请求体、关闭思考") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("顶层字段合并进每次请求的 body，可覆盖 temperature、max_tokens 等；model、messages、stream 由程序控制。")
                                .font(.caption).foregroundStyle(.secondary)
                            TextEditor(text: Binding(get: { extraJSON }, set: { text in model.updateFeatures { $0.aiExtraJSON = text } }))
                                .font(.caption.monospaced())
                                .frame(minHeight: 60, maxHeight: 140)
                                .overlay(alignment: .topLeading) {
                                    if extraJSON.isEmpty {
                                        Text("{\"thinking\": {\"type\": \"disabled\"}}")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.tertiary)
                                            .padding(.top, 8).padding(.leading, 5)
                                            .allowsHitTesting(false)
                                    }
                                }
                            HStack(spacing: 6) {
                                extraJSONStatus
                            }
                            .font(.caption)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("关闭思考").foregroundStyle(.secondary)
                                ForEach(Self.thinkingPresets, id: \.title) { preset in
                                    Button(preset.title) { mergeFields(preset.fields) }
                                        .controlSize(.small)
                                        .help(preset.hint)
                                }
                            }
                            Text("点按钮把该厂商官方文档里的关闭思考参数合并进上方 JSON；OpenAI 仅推理模型适用。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
                if showsEndpoint {
                    LabeledContent(usesEndpoint ? "状态" : "接口状态") {
                        HStack(spacing: 10) {
                            connectionStatus
                            if case .passed = check, !model.features.aiRemoteAllowed {
                                Text("还要打开上面的「允许发送」才能使用").foregroundStyle(Theme.warning)
                            }
                            Button("验证") { Task { await verify() } }
                                .disabled(check == .running || !(hasSavedKey || keyIsOptional))
                        }
                    }
                }
                if !usesEndpoint {
                    LabeledContent(showsEndpoint ? "Apple 端侧模型" : "状态") {
                        switch availability {
                        case .available: Label("可用", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.success)
                        case let .unavailable(reason): Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                        case nil: ProgressView().controlSize(.small)
                        }
                    }
                }
            }
            .task(id: [model.features.aiProvider, baseURL]) { availability = await provider.availability() }
            // Address or model changed: the previous check no longer says anything.
            .onChange(of: [baseURL, modelName, extraJSON]) { discardCheck() }
            // So does a new key being typed (an emptied field is the one just saved).
            .onChange(of: apiKey) { if !apiKey.isEmpty { discardCheck() } }

            Section {
                let features = model.features
                Toggle(isOn: Binding(get: { features.aiPolish }, set: { on in model.updateFeatures { $0.aiPolish = on } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("AI 润色和自定义动作")
                            Text(model.keys(.aiActions)).font(.caption.monospaced()).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                        }
                        Text("关闭时，翻译和简繁转换仍然可用。按 \(model.keys(.aiActions))，或打字时\(model.menuGesture) 打开快捷菜单后按空格，进入「AI 处理」，再按数字选择动作：1 翻译、2 润色、3 简繁转换，之后是你的自定义动作。正在选字时执行，会先把高亮的候选上屏再处理它；否则处理对象依次是：还没上屏的草稿、你选中的文字、刚在这个输入框里打的字。结果列在候选窗里，回车或数字应用，C 复制，Esc 取消；替换前会核对原文没有变化。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if features.aiPolish, usesEndpoint, !features.aiRemoteAllowed {
                    Label("还没有允许把文字发送到 \(host)，按 \(model.keys(.aiActions)) 会提示原因；在上面的「模型」里打开。", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
                if features.aiPolish, !usesEndpoint, availability?.isAvailable == false {
                    Label("Apple 端侧模型当前不可用，按 \(model.keys(.aiActions)) 会提示原因；可改用自备接口。", systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(Theme.warning)
                }
            } header: {
                Text("AI 动作")
            }

            if model.features.aiPolish {
                CustomActionsSection()
            }

            Section {
                let features = model.features
                Toggle(isOn: Binding(get: { features.draftLayer }, set: { on in model.updateFeatures { $0.draftLayer = on } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("先写草稿，确认后再上屏")
                        Text("打出的字先停在光标处（带下划线），不立刻进入应用：回车上屏，⌫ 修改，按 \(model.keys(.aiActions)) 选择翻译、润色等动作后再上屏。终端、代码编辑器、启动器和密码管理器中不启用。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if features.draftLayer {
                    LabeledContent {
                        // A negative value commits nothing, like 0.
                        Picker("", selection: Binding(get: { max(0, features.draftAutoCommit) }, set: { value in model.updateFeatures { $0.draftAutoCommit = value } })) {
                            Text("不自动上屏").tag(0)
                            ForEach(features.draftAutoCommitChoices, id: \.self) { Text("\($0) 秒后").tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动上屏")
                            Text("停止打字这么久之后，草稿自动进入应用。正在选词、选择动作或等待 AI 结果时不计时。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("草稿")
            }

            Section("用一句话修改配置") {
                TextField("例如：候选改成 7 个，开启 zh/z 模糊音", text: Bindable(model.drafts).request, axis: .vertical)
                    .lineLimit(2...4)
                HStack {
                    if let blockedReason { Text(blockedReason).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button {
                        Task { await propose() }
                    } label: { working == .propose ? AnyView(ProgressView().controlSize(.small)) : AnyView(Label("生成修改", systemImage: "sparkles")) }
                        .disabled(request.isEmpty || !canRun)
                }
                if let result {
                    if !result.explanation.isEmpty { Text(result.explanation).font(.callout).foregroundStyle(.secondary) }
                    // Hotkeys pass the same check as recording one.
                    let refusals = model.hotkeyRefusals(result.proposals)
                    let accepted = result.proposals.filter { refusals[$0.id] == nil }
                    ForEach(result.proposals) { proposal in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(proposal.setting.title)
                                Spacer()
                                Text(proposal.setting.text(for: proposal.current)).foregroundStyle(.secondary).strikethrough()
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                                Text(proposal.setting.text(for: proposal.proposed)).fontWeight(.medium)
                            }
                            if let refusal = refusals[proposal.id] {
                                Text(refusal).font(.caption).foregroundStyle(Theme.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    ForEach(result.rejected, id: \.self) { Label($0, systemImage: "xmark.circle").font(.caption).foregroundStyle(Theme.warning) }
                    if !result.proposals.isEmpty {
                        HStack {
                            Spacer()
                            Button("放弃") { self.result = nil }
                            if !accepted.isEmpty {
                                Button("应用 \(accepted.count) 项修改") {
                                    for proposal in accepted { model.set(proposal.proposed, for: proposal.setting) }
                                    self.result = nil
                                    request = ""
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                }
            }

            Section("从文本中发现新词") {
                TextEditor(text: Bindable(model.drafts).sourceText)
                    .font(.body)
                    .frame(minHeight: 90)
                    .overlay(alignment: .topLeading) {
                        if sourceText.isEmpty { Text("粘贴一段文章、会议纪要或聊天记录…").foregroundStyle(.tertiary).padding(6).allowsHitTesting(false) }
                    }
                if let note = VocabularyExtractor.lengthNote(for: sourceText) {
                    Text(note).font(.caption).foregroundStyle(Theme.warning)
                }
                HStack {
                    if let message {
                        Text(messageFollowsApply ? "\(message) · \(model.applyOutcome.phrase)" : message).font(.caption).foregroundStyle(.secondary)
                    } else if let blockedReason {
                        Text(blockedReason).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { Task { await extract() } } label: {
                        working == .extract ? AnyView(ProgressView().controlSize(.small)) : AnyView(Label("找出新词", systemImage: "text.magnifyingglass"))
                    }
                        .disabled(sourceText.isEmpty || !canRun)
                }
                ForEach(terms) { term in
                    Toggle(isOn: Binding(get: { chosen.contains(term.id) }, set: { on in
                        if on { chosen.insert(term.id) } else { chosen.remove(term.id) }
                    })) {
                        HStack {
                            Text(term.text)
                            if model.noPinyinCodeReason == nil {
                                Text(model.phraseCode(term.text) ?? term.code).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            if !term.note.isEmpty { Text(term.note).font(.caption2).foregroundStyle(.tertiary) }
                        }
                    }
                    .toggleStyle(.checkbox)
                }
                if !terms.isEmpty {
                    HStack {
                        Spacer()
                        Button("加入自定义短语（\(chosen.count)）") {
                            model.openPrimaryPhraseTable()
                            if let reason = model.noPinyinCodeReason {
                                message = "没有加入：\(reason)"
                                messageFollowsApply = false
                                return
                            }
                            let added = terms.filter { chosen.contains($0.id) }
                                .map { (text: $0.text, code: model.phraseCode($0.text) ?? $0.code) }
                            guard model.updatePhrases({ phrases in
                                for word in added { phrases.add(.init(text: word.text, code: word.code)) }
                            }) else {
                                message = "没有加入：自定义短语表写不进去，请到「自定义短语」页查看"
                                messageFollowsApply = false
                                return
                            }
                            message = if added.count == 1, let word = added.first {
                                "已加入「\(word.text)」，打 \(word.code) 就能出来"
                            } else {
                                "已加入 \(added.count) 个词，打各自的编码就能出来，编码在「自定义短语」页"
                            }
                            messageFollowsApply = true
                            terms = []
                            chosen = []
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(chosen.isEmpty)
                    }
                }
            }
        }
        .formStyle(.cards)
        .onAppear { model.openPrimaryPhraseTable() }
    }

    private func propose() async {
        working = .propose
        defer { working = nil }
        let store = model.store
        do {
            result = try await ConfigAssistant(provider: provider, catalog: model.catalog).propose(request) { store.value(for: $0) }
        } catch {
            model.perform { throw error }
        }
    }

    private func extract() async {
        working = .extract
        defer { working = nil }
        do {
            let existing = Set(model.phrases.phrases.map(\.text))
            terms = try await VocabularyExtractor(provider: provider).extract(from: sourceText, excluding: existing)
            chosen = Set(terms.map(\.id))
            message = terms.isEmpty ? "没有找到新词" : nil
            messageFollowsApply = false
        } catch {
            model.perform { throw error }
        }
    }
}
