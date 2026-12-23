import Foundation
import RimeLingoCore
import Testing

struct SyncFolderTests {
    @Test func aChosenFolderThatIsGoneIsNamed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sync-folder-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let user = root.appendingPathComponent("user"), folder = root.appendingPathComponent("drive")
        for url in [user, folder] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let store = SettingsStore(paths: RimeLingoPaths(userDataDir: user))
        #expect(store.missingSyncDir == nil)
        try store.setSyncDir(folder.path)
        #expect(store.missingSyncDir == nil)
        try FileManager.default.removeItem(at: folder)
        #expect(store.missingSyncDir == folder.path)
        try store.setSyncDir(nil)
        #expect(store.missingSyncDir == nil)
    }
}
