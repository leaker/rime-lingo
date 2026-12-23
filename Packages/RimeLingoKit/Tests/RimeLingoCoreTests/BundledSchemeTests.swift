import Foundation
import RimeLingoCore
import Testing

struct BundledSchemeTests {
    @Test func theAppsCopyIsInUseUntilTheUserHasTheirOwnFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-bundled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let user = root.appendingPathComponent("user"), shared = root.appendingPathComponent("shared")
        for folder in [user, shared] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "".write(to: shared.appendingPathComponent("rime_ice.schema.yaml"), atomically: true, encoding: .utf8)
        let paths = RimeLingoPaths(userDataDir: user, sharedDataDir: shared)
        let ice = try #require(DictionaryRegistry.bundled.package("rime-ice"))
        #expect(ice.isBundledCopyInUse(mainScheme: "rime_ice", paths: paths))
        #expect(!ice.isBundledCopyInUse(mainScheme: "luna_pinyin", paths: paths))
        try "".write(to: user.appendingPathComponent("rime_ice.schema.yaml"), atomically: true, encoding: .utf8)
        #expect(!ice.isBundledCopyInUse(mainScheme: "rime_ice", paths: paths))
    }
}
