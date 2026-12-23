import Foundation
@testable import RimeLingoCore
import Testing

struct SnippetsTests {
    @Test func savesOwnerOnlyAndFeedsTheMenu() throws {
        let paths = RimeLingoPaths(userDataDir: FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-snip-\(UUID().uuidString)"))
        #expect(Snippets.load(paths).categories.isEmpty)
        var snippets = Snippets()
        snippets.categories = [.init(name: "手机号", items: [" 138 0000 0000 ", ""]), .init(name: "", items: ["x"])]
        try snippets.save(paths)
        let loaded = Snippets.load(paths)
        #expect(loaded == snippets)
        let attributes = try FileManager.default.attributesOfItem(atPath: paths.rimelingoDir.appendingPathComponent("snippets.json").path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        // Blank items are dropped and an unnamed category still gets a tab title.
        #expect(loaded.menuCategories.map(\.items) == [["138 0000 0000"], ["x"]])
        #expect(loaded.menuCategories.map(\.title) == ["手机号", "未命名"])
    }

    @Test func digitsCountOnlyTheCategoriesTheMenuShows() {
        let empty = Snippets.Category(name: "证件", items: ["  "])
        let mail = Snippets.Category(name: "邮箱", items: ["someone@example.com"])
        let replies = Snippets.Category(name: "常用回复", items: ["好的"])
        let snippets = Snippets(categories: [empty, mail, replies])
        #expect(snippets.menuPosition(of: empty.id) == nil)
        #expect(snippets.menuPosition(of: mail.id) == 1)
        #expect(snippets.menuPosition(of: replies.id) == 2)
    }

    @Test func aFileThatCannotBeReadIsNeverSavedOver() throws {
        let paths = RimeLingoPaths(userDataDir: FileManager.default.temporaryDirectory
            .appendingPathComponent("rimelingo-snippets-\(UUID().uuidString)"), sharedDataDir: nil)
        defer { try? FileManager.default.removeItem(at: paths.userDataDir) }
        #expect(try Snippets.read(paths).categories.isEmpty)
        try FileManager.default.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
        let file = paths.rimelingoDir.appendingPathComponent("snippets.json")
        try "{ broken".write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: Snippets.UnreadableFile.self) { try Snippets.read(paths) }
        #expect(Snippets.load(paths).categories.isEmpty)
        #expect(throws: Snippets.UnreadableFile.self) { try Snippets(categories: [.init(name: "邮箱")]).save(paths) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{ broken")
    }
}

struct SnippetsCategoryUndoTests {
    @Test func aDeletedCategoryComesBackWhereItWas() throws {
        let first = Snippets.Category(name: "a", items: ["1"]), second = Snippets.Category(name: "b", items: ["2", "3"])
        var snippets = Snippets(categories: [first, second])
        let taken = snippets.removeCategory(first.id)
        let removed = try #require(taken)
        #expect(snippets.categories == [second])
        snippets.restore(removed)
        snippets.restore(removed)
        #expect(snippets.categories == [first, second])
        #expect(snippets.removeCategory(UUID()) == nil)
    }
}
