import RimeLingoCore
import SwiftUI

struct SchemasView: View {
    @Environment(SettingsModel.self) private var model
    @Binding var selection: Pane?

    /// Names the key that opens the scheme menu as it is set now.
    private var subtitle: LocalizedStringKey {
        let hotkey = model.catalog.setting("switcher.hotkeys").flatMap { model.value($0)?.listValue?.first?.stringValue }
        let key = hotkey.map { "（\(HotkeyFormatter.display($0))）" } ?? ""
        return "启用与排序输入方案。第一个是默认方案，其余可在方案选单\(key)中切换。"
    }

    var body: some View {
        let enabled = model.enabledSchemas
        let available = model.availableSchemas
        let extras = model.typingExtras
        let byID = Dictionary(uniqueKeysWithValues: available.map { ($0.id, $0) })
        let idle = available.filter { !enabled.contains($0.id) }
        let helpers = idle.filter { $0.helperNote != nil }
        Form {
            Section { PaneHeader(title: "输入方案", subtitle: subtitle, symbol: "character.book.closed") }

            Section("已启用") {
                if enabled.isEmpty {
                    Text("尚未启用任何方案").foregroundStyle(.secondary)
                }
                ForEach(Array(enabled.enumerated()), id: \.element) { index, id in
                    SchemaRow(info: byID[id], id: id, isDefault: index == 0,
                              // An empty list means discovery found nothing to judge by.
                              problem: byID[id] == nil && !available.isEmpty
                                  ? SchemaInfo.missingFileNote(enabledCount: enabled.count) : nil) {
                        HStack(spacing: 4) {
                            Button { move(id, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(index == 0)
                            Button { move(id, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(index == enabled.count - 1)
                            Button(role: .destructive) {
                                model.setEnabledSchemas(enabled.filter { $0 != id })
                            } label: { Image(systemName: "minus.circle") }
                                .disabled(enabled.count == 1)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }

            if !extras.isEmpty {
                Section {
                    ForEach(extras) { item in
                        LabeledContent {
                            Text(item.example).foregroundStyle(.secondary).textSelection(.enabled)
                        } label: {
                            HStack(spacing: 12) {
                                Text(item.code).font(.body.monospaced()).textSelection(.enabled).frame(width: 96, alignment: .leading)
                                Text(item.title)
                            }
                        }
                    }
                } header: {
                    Text("「\(enabled.first.map(model.schemaName) ?? "")」还能打出这些")
                } footer: {
                    Text("在中文状态下照着左边打，结果会出现在候选里。大写字母按住 ⇧ 输入。")
                }
            }

            Section {
                ForEach(idle.filter { $0.helperNote == nil }) { info in
                    SchemaRow(info: info, id: info.id, isDefault: false) {
                        Button("启用") { model.setEnabledSchemas(enabled + [info.id]) }
                    }
                }
                LabeledContent("万象、白霜等更多方案") {
                    Button("到「词库」下载…") { selection = .dictionaries }
                }
            } header: {
                Text("可用方案")
            } footer: {
                Text("自带和可下载的都是全拼或双拼。五笔、仓颉等方案：把方案文件放进配置文件夹（在「高级」页打开），重新打开设置后就会出现在这里。")
            }

            if !helpers.isEmpty {
                Section("辅助方案") {
                    ForEach(helpers) { info in
                        SchemaRow(info: info, id: info.id, isDefault: false) {
                            Button("启用") { model.setEnabledSchemas(enabled + [info.id]) }
                        }
                    }
                }
            }
        }
        .formStyle(.cards)
    }

    private func move(_ id: String, by offset: Int) {
        var list = model.enabledSchemas
        guard let index = list.firstIndex(of: id), list.indices.contains(index + offset) else { return }
        list.swapAt(index, index + offset)
        model.setEnabledSchemas(list)
    }
}

private struct SchemaRow<Trailing: View>: View {
    let info: SchemaInfo?
    let id: String
    let isDefault: Bool
    var problem: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info?.name ?? id).font(.body.weight(.medium))
                    if isDefault {
                        Text("默认").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.accent.opacity(0.15), in: Capsule()).foregroundStyle(Theme.accentText)
                    }
                    if info?.fromUserDir == true {
                        Text("用户").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
                } else if let note = info?.helperNote {
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else if let author = info?.author, !author.isEmpty {
                    Text(author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .help("方案标识：\(id)")
            Spacer()
            trailing()
        }
        .padding(.vertical, 2)
    }
}
