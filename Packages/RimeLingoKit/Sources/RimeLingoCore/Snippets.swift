public import Foundation

/// 常用语: the user's own text snippets in named categories (证件, 手机号, 地址…), picked
/// from the quick menu. Stored locally in `rimelingo/snippets.json` (owner-only), never sent
/// anywhere and not part of the engine's dictionaries.
public struct Snippets: Sendable, Codable, Equatable {
    public struct Category: Sendable, Codable, Equatable, Identifiable {
        public var id: UUID
        public var name: String
        public var items: [String]

        public init(id: UUID = UUID(), name: String, items: [String] = []) {
            self.id = id
            self.name = name
            self.items = items
        }
    }

    public var categories: [Category]

    public init(categories: [Category] = []) { self.categories = categories }

    /// A category taken out, with what undoing it needs.
    public struct RemovedCategory: Sendable, Equatable {
        public var category: Category
        public var index: Int
    }

    public mutating func removeCategory(_ id: Category.ID) -> RemovedCategory? {
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return nil }
        return RemovedCategory(category: categories.remove(at: index), index: index)
    }

    /// Back where it was, or at the end of a list that got shorter.
    public mutating func restore(_ removed: RemovedCategory) {
        guard !categories.contains(where: { $0.id == removed.category.id }) else { return }
        categories.insert(removed.category, at: min(removed.index, categories.count))
    }

    /// Names offered when adding a category.
    public static let presetNames = ["证件", "手机号", "地址", "邮箱", "银行卡", "公司信息", "常用回复"]

    static func url(_ paths: RimeLingoPaths) -> URL { paths.rimelingoDir.appendingPathComponent("snippets.json") }

    /// The saved snippets; empty ones when the file cannot be read, for showing and picking.
    public static func load(_ paths: RimeLingoPaths) -> Snippets {
        (try? read(paths)) ?? Snippets()
    }

    /// The saved snippets; empty ones when there is no file. Throws when the file is there and
    /// cannot be read, so that nothing saves an empty list over it.
    public static func read(_ paths: RimeLingoPaths) throws -> Snippets {
        guard FileManager.default.fileExists(atPath: url(paths).path) else { return Snippets() }
        do {
            return try JSONDecoder().decode(Snippets.self, from: Data(contentsOf: url(paths)))
        } catch {
            throw UnreadableFile()
        }
    }

    public struct UnreadableFile: Error, CustomStringConvertible {
        public var description: String { "读不了 snippets.json，为免覆盖原来的内容，常用语没有保存" }
    }

    /// Throws without writing when the file there cannot be read.
    public func save(_ paths: RimeLingoPaths) throws {
        _ = try Self.read(paths)
        try FileManager.default.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = Self.url(paths)
        try encoder.encode(self).write(to: url, options: .atomic)
        // May hold ID numbers, phone numbers, addresses: owner-only.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Where a category's tab is in the quick menu (1 for the first), which is the digit
    /// that opens it. The menu leaves out categories with nothing in them: nil for those.
    public func menuPosition(of id: Category.ID) -> Int? {
        menuCategories.filter { !$0.items.isEmpty }.firstIndex { $0.id == id.uuidString }.map { $0 + 1 }
    }

    /// Categories for the quick menu (blank items dropped).
    public var menuCategories: [QuickMenu.Symbols.Category] {
        categories.map { category in
            .init(id: category.id.uuidString, title: category.name.isEmpty ? "未命名" : category.name, symbol: nil,
                  items: category.items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        }
    }
}
