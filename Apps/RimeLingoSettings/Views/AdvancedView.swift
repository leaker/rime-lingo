import AppKit
import RimeLingoCore
import SwiftUI

/// Raw YAML editing of the hand-written (imported) layers, validated by a dry-run deploy.
struct AdvancedView: View {
    @Environment(SettingsModel.self) private var model
    @State private var target = "default"
    @State private var text = ""
    @State private var loadedText = ""
    @State private var validation: String?
    @State private var validating = false
    @State private var confirmsRevert = false
    /// Text not saved yet, by layer: kept when another layer or page is opened and after quitting.
    @AppStorage("advanced.drafts") private var draftData = Data()

    private var targets: [(id: String, title: String)] {
        [("default", "default · 全局")] + model.enabledSchemas.map { ($0, "\($0) · 方案") } + [("rimelingo", "rimelingo · 外观与应用")]
    }

    private var configTarget: ConfigTarget { ConfigTarget(customName: target) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PaneHeader(title: "高级", subtitle: "给熟悉 RIME 的人：直接编写 custom.yaml 补丁，用来改设置里没有的选项。平常打字用不到这一页。", symbol: "wrench.and.screwdriver")
            HStack {
                Picker("配置", selection: $target) {
                    ForEach(targets, id: \.id) { Text(drafts[$0.id] == nil ? $0.title : "\($0.title)（未保存）").tag($0.id) }
                }
                .frame(width: 280)
                .disabled(validating)
                Spacer()
                Button { NSWorkspace.shared.open(model.paths.userDataDir) } label: { Label("打开配置文件夹", systemImage: "folder") }
                Button { NSWorkspace.shared.open(model.paths.logDir) } label: { Label("日志", systemImage: "doc.text.magnifyingglass") }
            }
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.quaternary))
            HStack(alignment: .top) {
                if let validation {
                    Text(validation.hasPrefix("✓") ? "\(validation) · \(model.applyOutcome.phrase)" : validation)
                        .font(.caption.monospaced()).foregroundStyle(validation.hasPrefix("✓") ? .green : .orange)
                        .textSelection(.enabled).lineLimit(4)
                }
                if validation == nil, text != loadedText {
                    Text("还没有保存。切换页面或退出后，这些修改会留在这里。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("还原…") { confirmsRevert = true }.disabled(text == loadedText)
                Button {
                    Task { await save() }
                } label: {
                    validating ? AnyView(ProgressView().controlSize(.small)) : AnyView(Text("校验并保存"))
                }
                .buttonStyle(.borderedProminent)
                .disabled(text == loadedText || validating)
            }
        }
        .paneColumn()
        .confirmationDialog("放弃没有保存的修改？", isPresented: $confirmsRevert) {
            Button("放弃修改", role: .destructive) { text = loadedText }
        } message: {
            Text("编辑框会回到上次保存的内容，这次写的无法找回。")
        }
        .onAppear(perform: load)
        .onChange(of: target) { load() }
        .onChange(of: text) { drafts[target] = text == loadedText ? nil : text }
    }

    private var drafts: [String: String] {
        get { (try? JSONDecoder().decode([String: String].self, from: draftData)) ?? [:] }
        nonmutating set { draftData = newValue.isEmpty ? Data() : (try? JSONEncoder().encode(newValue)) ?? draftData }
    }

    private func load() {
        let url = model.store.layers.importedURL(configTarget)
        loadedText = (try? String(contentsOf: url, encoding: .utf8)) ?? "# \(target).custom.yaml\npatch:\n"
        text = drafts[target] ?? loadedText
        validation = nil
    }

    private func save() async {
        guard !validating else { return }
        let savedTarget = configTarget
        let submittedText = text
        let importedURL = model.store.layers.importedURL(savedTarget)
        let existed = FileManager.default.fileExists(atPath: importedURL.path)
        let backup: String
        do {
            _ = try ConfigValue.parse(yaml: submittedText)
        } catch {
            validation = "YAML 语法错误：\(userText(error))"
            return
        }
        do {
            backup = existed ? try String(contentsOf: importedURL, encoding: .utf8) : ""
        } catch {
            validation = "读取原配置失败，未保存：\(userText(error))"
            return
        }
        validating = true
        // Nothing reaches the input method until the dry run has passed.
        let putBack = {
            if existed {
                try model.store.layers.writeImported(savedTarget, yaml: backup)
            } else {
                try FileManager.default.removeItem(at: importedURL)
                try model.store.layers.installShim(savedTarget)
            }
        }
        model.pauseAutoDeploy { try? putBack() }
        defer {
            validating = false
            model.resumeAutoDeploy()
        }
        model.perform { try model.store.layers.writeImported(savedTarget, yaml: submittedText) }
        if let error = model.lastError {
            validation = "保存失败：\(error)"
            return
        }
        let result = await model.deployer.dryRun()
        guard !model.validationAbandoned else { return }
        if result.ok {
            loadedText = submittedText
            drafts[savedTarget.customName] = text == submittedText ? nil : text
            validation = "✓ 校验通过，已保存"
        } else {
            // Roll back so a broken patch never reaches the input method. A layer that did
            // not exist before is removed rather than replaced by the editor placeholder.
            model.perform(putBack)
            if let error = model.lastError {
                validation = "改动没有通过检查，撤销也没有成功：\(error)"
                return
            }
            validation = "改动没有通过检查，已撤销：\n" + DeployService.summarize(result.output)
        }
    }
}
