import AppKit
import RimeLingoCore
import SwiftUI

/// 常用语: snippets in the user's own categories (证件, 手机号, 地址…), picked from the
/// quick menu with a digit for the category and a letter for the item.
struct SnippetsView: View {
    @Environment(SettingsModel.self) private var model
    /// The category asked about before it is deleted with its contents.
    @State private var deleting: Snippets.Category?
    /// The item deleted last, until something else is changed or the page is left.
    /// Counts moves, so that rows start anew after one.
    @State private var moves = 0
    @State private var removed: (category: UUID, index: Int, text: String)?
    /// The category deleted last, until another one is or the page is left.
    @State private var removedCategory: Snippets.RemovedCategory?

    var body: some View {
        let snippets = model.snippets
        Form {
            Section {
                PaneHeader(title: "常用语", subtitle: "从菜单里挑的内容，不用记编码，可以多行：证件号、地址、常用回复……打字时\(model.menuGesture) → 1 常用语，数字切换分类，字母直接上屏。打几个字母就想出来的，放到「自定义短语」。",
                           symbol: "list.bullet.rectangle")
            }

            if !model.snippetsReadable {
                Section {
                    Label("读不了 snippets.json，为免覆盖原来的内容，这里暂时不能修改。请修好或移走这个文件，再重新打开设置。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(Theme.warning)
                    Button("打开文件夹") { NSWorkspace.shared.open(model.paths.rimelingoDir) }
                }
            } else if snippets.categories.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("还没有分类").font(.body.weight(.medium))
                        Text("从下面选一个常见分类开始，或者新建自己的。").font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            ForEach(Snippets.presetNames.prefix(5), id: \.self) { name in
                                Button(name) { model.updateSnippets { $0.categories.append(.init(name: name, items: [""])) } }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            ForEach(Array(snippets.categories.enumerated()), id: \.element.id) { index, category in
                Section {
                    ForEach(Array(category.items.enumerated()), id: \.offset) { itemIndex, item in
                        HStack(spacing: 10) {
                            CommitTextField(value: item, placeholder: "内容（⌥↩ 换行）", maxWidth: .infinity, multiline: true) { text in
                                model.updateSnippets { snippets in
                                    guard let c = snippets.categories.firstIndex(where: { $0.id == category.id }),
                                          snippets.categories[c].items.indices.contains(itemIndex) else { return }
                                    snippets.categories[c].items[itemIndex] = text
                                }
                            }
                            Button { moveUp(itemIndex, in: category.id) } label: { Image(systemName: "arrow.up") }
                                .buttonStyle(.borderless)
                                .help("上移（菜单里的字母顺序随之变化）")
                                .disabled(itemIndex == 0)
                            Button(role: .destructive) { remove(at: itemIndex, from: category.id) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .help("删除这一条")
                        }
                        // A row is known by its position: when rows come or go they start anew,
                        // so that no field keeps the text of the item that was there before.
                        .id("\(category.id)-\(category.items.count)-\(moves)-\(itemIndex)")
                    }
                    HStack(spacing: 12) {
                        Button {
                            finishTyping()
                            model.updateSnippets { snippets in
                                if let c = snippets.categories.firstIndex(where: { $0.id == category.id }) { snippets.categories[c].items.append("") }
                            }
                        } label: { Label("添加一条", systemImage: "plus") }
                            .buttonStyle(.borderless)
                        if let removed, removed.category == category.id {
                            Spacer()
                            Text("已删除「\(removed.text)」").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Button("撤销") { restoreRemoved() }.buttonStyle(.link).font(.caption)
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        // The digit that switches to this category in the quick menu.
                        let position = snippets.menuPosition(of: category.id)
                        Text(position.map { $0 < 10 ? "\($0)" : $0 == 10 ? "0" : "·" } ?? "–")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .frame(width: 18, height: 18)
                            .background(Theme.divider, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        CommitTextField(value: category.name, placeholder: "分类名称") { name in
                            model.updateSnippets { snippets in
                                if let c = snippets.categories.firstIndex(where: { $0.id == category.id }) { snippets.categories[c].name = name }
                            }
                        }
                        .frame(width: 180)
                        if position == nil {
                            Text("添加内容后才会出现在菜单里").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if index > 0 {
                            Button {
                                model.updateSnippets { $0.categories.swapAt(index, index - 1) }
                            } label: { Image(systemName: "arrow.up") }
                                .buttonStyle(.borderless).help("上移（数字键顺序随之变化）")
                        }
                        Button(role: .destructive) {
                            finishTyping()
                            if category.items.contains(where: { !$0.isEmpty }) { deleting = category } else { delete(category.id) }
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("删除分类")
                    }
                }
            }

            Section {
                if let removedCategory {
                    HStack(spacing: 12) {
                        Text("已删除分类「\(removedCategory.category.name)」").foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button("撤销", action: restoreCategory).buttonStyle(.link)
                    }
                    .font(.caption)
                }
                Menu {
                    ForEach(Snippets.presetNames.filter { name in !snippets.categories.contains { $0.name == name } }, id: \.self) { name in
                        Button(name) { model.updateSnippets { $0.categories.append(.init(name: name, items: [""])) } }
                    }
                    Divider()
                    Button("自定义分类…") { model.updateSnippets { $0.categories.append(.init(name: "新分类", items: [""])) } }
                } label: {
                    Label("添加分类", systemImage: "folder.badge.plus")
                }
                .fixedSize()
                .disabled(!model.snippetsReadable)
            } footer: {
                Text("常用语只保存在这台 Mac 上（rimelingo/snippets.json，仅本人可读），不上传、不进词库、不提供给 AI。「自定义短语」里的内容会作为最后一个分类「短语」一起显示。")
            }
        }
        .formStyle(.cards)
        .alert("删除「\(deleting?.name ?? "")」分类？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { category in
            Button("删除", role: .destructive) { delete(category.id) }
            Button("取消", role: .cancel) {}
        } message: { category in
            Text("里面的 \(category.items.count { !$0.isEmpty }) 条内容会一起删除。离开这一页之前可以撤销。")
        }
    }

    /// What is being typed is saved before rows move.
    private func finishTyping() { NotificationCenter.default.post(name: .finishEditing, object: nil) }

    private func delete(_ category: UUID) {
        var taken: Snippets.RemovedCategory?
        model.updateSnippets { taken = $0.removeCategory(category) }
        removedCategory = taken
        removed = nil
    }

    private func restoreCategory() {
        guard let removedCategory else { return }
        finishTyping()
        model.updateSnippets { $0.restore(removedCategory) }
        self.removedCategory = nil
    }

    private func moveUp(_ index: Int, in category: UUID) {
        finishTyping()
        removed = nil
        moves += 1
        model.updateSnippets { snippets in
            guard let c = snippets.categories.firstIndex(where: { $0.id == category }), index > 0,
                  snippets.categories[c].items.indices.contains(index) else { return }
            snippets.categories[c].items.swapAt(index, index - 1)
        }
    }

    private func remove(at index: Int, from category: UUID) {
        finishTyping()
        removed = nil
        model.updateSnippets { snippets in
            guard let c = snippets.categories.firstIndex(where: { $0.id == category }), snippets.categories[c].items.indices.contains(index) else { return }
            let text = snippets.categories[c].items.remove(at: index)
            if !text.isEmpty { removed = (category, index, text) }
        }
    }

    private func restoreRemoved() {
        guard let removed else { return }
        finishTyping()
        model.updateSnippets { snippets in
            guard let c = snippets.categories.firstIndex(where: { $0.id == removed.category }) else { return }
            snippets.categories[c].items.insert(removed.text, at: min(removed.index, snippets.categories[c].items.count))
        }
        self.removed = nil
    }
}
