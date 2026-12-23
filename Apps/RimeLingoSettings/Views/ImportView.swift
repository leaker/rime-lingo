import AppKit
import RimeLingoCore
import SwiftUI

/// One-click import of an existing RIME setup (Squirrel, Weasel/fcitx backups…) with a
/// preview of what will happen. Read-only on the source; phrase tables are merged.
struct ImportSheet: View {
    @Environment(SettingsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var source = RimeLingoPaths.squirrelUserDir
    @State private var plan: [SquirrelImporter.Action] = []
    @State private var snapshotCount = 0
    /// Why nothing can be imported from the folder.
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "square.and.arrow.down.on.square")
                    .font(.title2).foregroundStyle(Theme.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text("导入 RIME 配置").font(.title3.weight(.semibold))
                    Text("方案、词库、自定义短语（全拼 / 双拼）、lua 扩展、配色与词频快照。只读取来源目录，不会修改它。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Text(source.path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Button("选择文件夹…") { choose() }
            }
            GroupBox {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if let problem {
                            Text(problem).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Array(plan.enumerated()), id: \.offset) { _, action in
                            row(action)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
                .frame(minHeight: 220, maxHeight: 320)
            } label: {
                Text("导入计划").font(.headline)
            }
            if problem == nil {
                HStack(alignment: .firstTextBaseline) {
                    if snapshotCount > 0 {
                        Label("学习到的词频会一起带过来。", systemImage: "checkmark.circle")
                    } else {
                        Label("这次带不走学习到的词频：这个文件夹里还没有同步记录。想带上的话，先在鼠须管的输入法菜单里点「同步用户数据」，再点「重新检查」。",
                              systemImage: "info.circle")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("重新检查", action: preview)
                    }
                }
                .font(.callout)
            }
            Text("自定义短语表会与 RimeLingo 里已有的词条合并（重复自动跳过）；你在 RimeLingo 设置里改过的选项保持不变；被替换的文件备份到 rimelingo/backup/。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("导入并应用") {
                    let chosen = source
                    dismiss()
                    Task { await model.importSquirrel(from: chosen) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(plan.isEmpty || model.actions.isBusy)
            }
        }
        .padding(24)
        .frame(width: 620)
        .onAppear(perform: preview)
        .onChange(of: source, preview)
    }

    private func preview() {
        switch model.importPlan(from: source) {
        case let .success(found):
            (plan, snapshotCount, problem) = (found.actions, found.snapshotCount, nil)
        case let .failure(error):
            let reason = (error as? SquirrelImporter.ImportError)?.description ?? "读不了这个文件夹：\(error.localizedDescription)"
            (plan, snapshotCount, problem) = ([], 0, reason)
        }
    }

    @ViewBuilder
    private func row(_ action: SquirrelImporter.Action) -> some View {
        switch action {
        case let .copy(path):
            let isPhrase = path.hasPrefix("custom_phrase")
            Label(isPhrase ? "\(path) · 合并短语" : path, systemImage: isPhrase ? "text.quote" : "doc.on.doc")
                .font(.callout)
        case let .importCustom(path, target):
            Label("\(path) → 手写补丁层（\(target.customName)）", systemImage: "square.stack.3d.up")
                .font(.callout).foregroundStyle(Theme.accentText)
        case let .importSnapshots(path):
            Label("\(path)/ 词频快照 → 应用后合并", systemImage: "chart.bar.doc.horizontal").font(.callout)
        case let .skip(path, reason):
            Label("\(path) — 跳过：\(reason)", systemImage: "minus.circle")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = source
        panel.prompt = "选择"
        panel.message = "选择一个 RIME 用户目录（例如 ~/Library/Rime、小狼毫或 fcitx5 的配置备份）"
        if panel.runModal() == .OK, let url = panel.url { source = url }
    }
}
