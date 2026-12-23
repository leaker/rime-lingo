import Foundation
@testable import RimeLingoCore
import Testing

struct BackupTests {
    let root: URL
    let paths: RimeLingoPaths
    let stats: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-backup-test-\(UUID().uuidString)")
        paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("Rime"), sharedDataDir: nil)
        stats = root.appendingPathComponent("Stats")
        let fm = FileManager.default
        for dir in ["rimelingo/generated", "rimelingo/imported", "rimelingo/cache", "build", "cn_dicts", "lua", "rime_ice.userdb", "sync/dev-1", "my_dicts"] {
            try fm.createDirectory(at: paths.userDataDir.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try fm.createDirectory(at: stats, withIntermediateDirectories: true)
        let files: [(String, String)] = [
            ("rimelingo/generated/default.yaml", "patch:\n  menu/page_size: 9\n"),
            ("rimelingo/imported/default.custom.yaml", "patch: {}\n"),
            ("rimelingo/features.json", "{\"usageStats\":true}"),
            ("rimelingo/snippets.json", "{\"categories\":[]}"),
            ("rimelingo/cache/big.bin", "cache"),
            ("custom_phrase_double.txt", "灵译输入法\tam\n"),
            ("my.schema.yaml", "schema: {}\n"),
            ("pinyin.yaml", "abbreviation: []\n"),
            ("essay.txt", "啊\t1\n"),
            ("installation.yaml", "installation_id: x\n"),
            ("my_dicts/words.dict.yaml", "---\n"),
            ("lua/helper.lua", "-- lua\n"),
            ("default.custom.yaml", "# composed by RimeLingo\n"),
            ("build/default.yaml", "built"),
            ("cn_dicts/8105.dict.yaml", "shipped"),
            ("rime_ice.userdb/000001.ldb", "live"),
            ("sync/dev-1/rime_ice.userdb.txt", "你好\tni hao\tc=3\n")
        ]
        for (path, text) in files { try text.write(to: paths.userDataDir.appendingPathComponent(path), atomically: true, encoding: .utf8) }
        try "{\"智能体\":3}".write(to: stats.appendingPathComponent("2026-10-01.json"), atomically: true, encoding: .utf8)
    }

    var manager: BackupManager { BackupManager(paths: paths, statsDirectory: stats, safetyDirectory: root.appendingPathComponent("Backups")) }

    @Test func backsUpTheUsersOwnFilesOnly() throws {
        let included = Set(manager.plan(includeStats: false).map(\.0))
        #expect(included.isSuperset(of: ["rime/rimelingo/generated/default.yaml", "rime/rimelingo/imported/default.custom.yaml",
                                          "rime/rimelingo/features.json", "rime/rimelingo/snippets.json", "rime/custom_phrase_double.txt",
                                          "rime/my.schema.yaml", "rime/my_dicts/words.dict.yaml", "rime/lua/helper.lua",
                                          "rime/sync/dev-1/rime_ice.userdb.txt",
                                          // Plain configs and vocabulary that copied schemas include.
                                          "rime/pinyin.yaml", "rime/essay.txt"]))
        #expect(!included.contains("rime/installation.yaml"))
        // Rebuilt, shipped or live data stays out.
        #expect(!included.contains { $0.contains("cache") || $0.contains("build/") || $0.contains("cn_dicts") || $0.contains(".userdb/") })
        #expect(!included.contains("rime/default.custom.yaml"))
        #expect(!included.contains { $0.hasPrefix("stats/") })
        #expect(manager.plan(includeStats: true).contains { $0.0 == "stats/2026-10-01.json" })
    }

    @Test func roundTripRestoresAndKeepsASafetyCopy() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent(BackupManager.suggestedName())
        let manifest = try manager.create(at: archive, includeStats: true, appVersion: "0.1.0")
        #expect(manifest.version == 2)
        #expect(Set(manifest.directories ?? []) == Set(BackupManager.replacementDirectories))
        #expect(manifest.settingsCount >= 4 && manifest.phraseCount == 1 && manifest.frequencyCount == 1 && manifest.statsCount == 1)

        // Change things after the backup.
        let fm = FileManager.default
        try "patch:\n  menu/page_size: 5\n".write(to: paths.userDataDir.appendingPathComponent("rimelingo/generated/default.yaml"), atomically: true, encoding: .utf8)
        try "stale".write(to: paths.userDataDir.appendingPathComponent("rimelingo/generated/extra.yaml"), atomically: true, encoding: .utf8)
        try fm.removeItem(at: paths.userDataDir.appendingPathComponent("custom_phrase_double.txt"))

        let opened = try manager.open(archive)
        #expect(opened.manifest.appVersion == "0.1.0" && opened.manifest.includesStats)
        let safety = try manager.restore(opened)
        #expect(fm.fileExists(atPath: safety.path))
        let restored = try String(contentsOf: paths.userDataDir.appendingPathComponent("rimelingo/generated/default.yaml"), encoding: .utf8)
        #expect(restored.contains("page_size: 9"))
        #expect(!fm.fileExists(atPath: paths.userDataDir.appendingPathComponent("rimelingo/generated/extra.yaml").path)) // layer replaced whole
        #expect(fm.fileExists(atPath: paths.userDataDir.appendingPathComponent("custom_phrase_double.txt").path))
        // The safety copy holds the state from just before the restore.
        let undo = try manager.open(safety)
        #expect(undo.manifest.files["rime/rimelingo/generated/extra.yaml"] != nil)
        manager.close(undo)
    }

    /// Going back after a restore leaves nothing of the backup behind.
    @Test func goingBackTakesAwayWhatTheRestoreAdded() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let archive = root.appendingPathComponent(BackupManager.suggestedName())
        try manager.create(at: archive, includeStats: false)
        let phrases = paths.userDataDir.appendingPathComponent("custom_phrase_double.txt")
        try fm.removeItem(at: phrases)

        let opened = try manager.open(archive)
        let added = manager.additions(of: opened)
        #expect(added.contains("rime/custom_phrase_double.txt"))
        let safety = try manager.restore(opened)
        #expect(fm.fileExists(atPath: phrases.path))
        try manager.restore(manager.open(safety), removing: added)
        #expect(!fm.fileExists(atPath: phrases.path))
    }

    @Test func refusesDamagedOrForeignArchives() throws {
        let archive = root.appendingPathComponent("a.\(BackupManager.fileExtension)")
        try manager.create(at: archive, includeStats: false)
        // Tamper with one file inside the archive.
        let unpacked = root.appendingPathComponent("unpacked")
        try BackupManager.ditto(["-x", "-k", archive.path, unpacked.path])
        try "patch: {evil: true}\n".write(to: unpacked.appendingPathComponent("RimeLingo Backup/rime/rimelingo/generated/default.yaml"), atomically: true, encoding: .utf8)
        let tampered = root.appendingPathComponent("b.\(BackupManager.fileExtension)")
        try BackupManager.ditto(["-c", "-k", "--keepParent", unpacked.appendingPathComponent("RimeLingo Backup").path, tampered.path])
        #expect(throws: BackupManager.BackupError.self) { try manager.open(tampered) }
        // A zip that is not a backup.
        let other = root.appendingPathComponent("c.zip")
        try BackupManager.ditto(["-c", "-k", "--keepParent", stats.path, other.path])
        #expect(throws: BackupManager.BackupError.self) { try manager.open(other) }
    }

    @Test(arguments: ["my_dicts", "rimelingo/generated", "rimelingo", "stats/nested"])
    func refusesEscapingParentsWithoutTouchingAnyDestination(parent: String) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let isStats = parent.hasPrefix("stats/")
        let directory = isStats ? stats.appendingPathComponent("nested") : paths.userDataDir.appendingPathComponent(parent)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let filename = parent == "rimelingo" ? "features.json" : "sentinel.lua"
        try "archive-value".write(to: directory.appendingPathComponent(filename), atomically: true, encoding: .utf8)
        let archive = root.appendingPathComponent("safe.rimelingobackup")
        try manager.create(at: archive, includeStats: true)

        // The sibling deliberately shares the root's string prefix.
        let outside = root.appendingPathComponent("Rime-outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        let sentinel = outside.appendingPathComponent(filename)
        try "outside-original".write(to: sentinel, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: sentinel.path)
        let before = try fm.attributesOfItem(atPath: sentinel.path)[.modificationDate] as? Date
        try fm.removeItem(at: directory)
        try fm.createSymbolicLink(at: directory, withDestinationURL: outside)
        let untouched = paths.userDataDir.appendingPathComponent("custom_phrase_double.txt")
        try "current-value".write(to: untouched, atomically: true, encoding: .utf8)

        let opened = try manager.open(archive)
        #expect(throws: BackupManager.BackupError.self) { try manager.restore(opened) }
        #expect(try String(contentsOf: sentinel, encoding: .utf8) == "outside-original")
        #expect(try fm.attributesOfItem(atPath: sentinel.path)[.modificationDate] as? Date == before)
        #expect(try String(contentsOf: untouched, encoding: .utf8) == "current-value")
        #expect(!fm.fileExists(atPath: manager.safetyDirectory.path))
    }

    @Test func refusesSymlinkMembersEvenOutsideTheManifest() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("original.rimelingobackup")
        try manager.create(at: archive, includeStats: false)
        let unpacked = root.appendingPathComponent("unpacked")
        try BackupManager.ditto(["-x", "-k", archive.path, unpacked.path])
        let content = unpacked.appendingPathComponent("RimeLingo Backup")
        let link = content.appendingPathComponent("unlisted-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: paths.generatedDir)
        let malicious = root.appendingPathComponent("symlink.rimelingobackup")
        try BackupManager.ditto(["-c", "-k", "--keepParent", content.path, malicious.path])
        #expect(throws: BackupManager.BackupError.self) { try manager.open(malicious) }
    }

    @Test(arguments: ["rime/my.userdb/000001.ldb", "rime/my.userdb", "rime/build/default.yaml",
                      "rime/rimelingo/.lock", "rime/my_dicts/LOCK", "rime/lua/session.lock", "stats/build/cache",
                      "rime/../outside.lua", "rime//bad.lua", "rime/rimelingo/cache/secret", "rime/installation.yaml",
                      // Spellings the volume takes for a protected name.
                      "rime/Installation.yaml", "rime/USER.yaml", "rime/default.Custom.yaml", "rime/Sync/dev-1/words.lua",
                      "rime/\u{17F}ync/dev-1/words.lua", "rime/RimeLingo/features.json", "rime/rimelingo/Features.json",
                      "rime/CN_dicts/8105.dict.yaml", "rime/Trash/old.yaml", "rime/installation.yaml/words.lua",
                      "Rime/my.schema.yaml", "rime/my_dicts/Lock", "rime/My.UserDB/000001.ldb"])
    func refusesProtectedOrInvalidManifestPaths(relative: String) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!BackupManager.isAllowedFile(relative))
        let archive = try makeArchive(files: [relative: "untrusted"])
        #expect(throws: BackupManager.BackupError.self) { try manager.open(archive) }
    }

    @Test(arguments: ["rime/Pinyin.YAML", "rime/lua/Helper.lua", "rime/my_dicts/Words.dict.yaml", "rime/我的词库.dict.yaml",
                      "rime/sync/Dev-1/rime_ice.userdb.txt", "rime/rimelingo/generated/Default.yaml", "stats/2026-10-01.json"])
    func keepsTheUsersOwnSpellings(relative: String) {
        #expect(BackupManager.isAllowedFile(relative))
    }

    /// `installation.yaml` says where the frequencies go and whose they are. It is read before
    /// anything is written, so it is the Mac's own even if a later rule let a backup replace it.
    @Test func readsTheSyncFolderBeforeWritingAnything() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let chosen = root.appendingPathComponent("Cloud/sync")
        try fm.createDirectory(at: chosen, withIntermediateDirectories: true)
        try "installation_id: x\nsync_dir: \(chosen.path)\n".write(
            to: paths.userDataDir.appendingPathComponent("installation.yaml"), atomically: true, encoding: .utf8)
        let target = manager.syncTarget
        let elsewhere = root.appendingPathComponent("Elsewhere")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try "installation_id: y\nsync_dir: \(elsewhere.path)\n".write(
            to: paths.userDataDir.appendingPathComponent("installation.yaml"), atomically: true, encoding: .utf8)
        #expect(target.directory.path == chosen.path)
        #expect(target.shared)
        #expect(target.installationID == "x")
        #expect(try manager.restoreTarget("rime/sync/y/rime_ice.userdb.txt", sync: target).path
            == chosen.appendingPathComponent("y/rime_ice.userdb.txt").path)
    }

    @Test func enforcesExpandedMemberAndByteLimits() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let tree = root.appendingPathComponent("limits")
        let fm = FileManager.default
        try fm.createDirectory(at: tree.appendingPathComponent("empty"), withIntermediateDirectories: true)
        let file = tree.appendingPathComponent("payload")
        try Data([0, 1, 2]).write(to: file)
        try BackupManager.validateTree(tree, maximumMembers: 2, maximumBytes: 3)
        #expect(throws: BackupManager.BackupError.self) { try BackupManager.validateTree(tree, maximumMembers: 1) }
        #expect(throws: BackupManager.BackupError.self) { try BackupManager.validateTree(tree, maximumBytes: 2) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        // A sparse file tests the production byte limit without allocating 512 MB.
        try handle.truncate(atOffset: BackupManager.maximumExpandedBytes + 1)
        #expect(throws: BackupManager.BackupError.self) { try BackupManager.validateTree(tree) }
    }

    @Test func refusesUnknownFormatVersion() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = try makeArchive(files: [:], version: 99)
        #expect(throws: BackupManager.BackupError.self) { try manager.open(archive) }
    }

    @Test(arguments: [false, true])
    func emptyVersionTwoLayersClearLaterOverrides(directoriesExist: Bool) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let layers = [paths.generatedDir, paths.importedDir, paths.rimelingoDir.appendingPathComponent("subscriptions")]
        for directory in layers {
            if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
            if directoriesExist { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
        }
        let archive = root.appendingPathComponent("empty.rimelingobackup")
        let manifest = try manager.create(at: archive, includeStats: false)
        #expect(manifest.version == 2)
        for directory in layers {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try "patch:\n  menu/page_size: 9\n".write(to: directory.appendingPathComponent("default.yaml"), atomically: true, encoding: .utf8)
        }
        #expect(ConfigLayers(paths: paths).generatedValue(.default, keypath: "menu/page_size") == 9)
        try manager.restore(manager.open(archive))
        #expect(ConfigLayers(paths: paths).generatedValue(.default, keypath: "menu/page_size") == nil)
        for directory in layers { #expect(try fm.contentsOfDirectory(atPath: directory.path).isEmpty) }
    }

    @Test func restoresIntoAFreshWorkspace() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("fresh.rimelingobackup")
        let manifest = try manager.create(at: archive, includeStats: true)
        let fresh = BackupManager(paths: RimeLingoPaths(userDataDir: root.appendingPathComponent("fresh/Rime")),
                                  statsDirectory: root.appendingPathComponent("fresh/Stats"),
                                  safetyDirectory: root.appendingPathComponent("fresh/Backups"))
        try fresh.restore(fresh.open(archive))
        var restored: [String: String] = [:]
        for (relative, file) in fresh.plan(includeStats: true) { restored[relative] = try PackageManager.sha256(of: file) }
        #expect(restored == manifest.files)
    }

    @Test(arguments: [false, true])
    func restoresVersionOneWithoutChangingItsMissingLayerSemantics(hasGenerated: Bool) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let files = hasGenerated ? ["rime/rimelingo/generated/default.yaml": "patch:\n  menu/page_size: 5\n"] : [:]
        let archive = try makeArchive(files: files)
        let opened = try manager.open(archive)
        #expect(opened.manifest.version == 1)
        #expect(opened.manifest.directories == nil)
        // Verify the fixture really has no v2 directories field on disk.
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: opened.content.appendingPathComponent("manifest.json"))) as? [String: Any]
        #expect(json?["directories"] == nil)
        let extra = paths.generatedDir.appendingPathComponent("extra.yaml")
        try "later".write(to: extra, atomically: true, encoding: .utf8)
        try manager.restore(opened)
        #expect(ConfigLayers(paths: paths).generatedValue(.default, keypath: "menu/page_size") == (hasGenerated ? 5 : 9))
        #expect(fm.fileExists(atPath: extra.path) == !hasGenerated)
        #expect(try String(contentsOf: paths.importedDir.appendingPathComponent("default.custom.yaml"), encoding: .utf8) == "patch: {}\n")
    }

    @Test(arguments: [1, 2])
    func rollsBackEveryChangeWhenALaterWriteFails(version: Int) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        // Hidden content and empty directories are deliberately absent from plan(),
        // but must still survive a failed whole-layer replacement.
        try "hidden-before".write(to: paths.generatedDir.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: paths.generatedDir.appendingPathComponent("empty"), withIntermediateDirectories: true)
        let blocker = stats.appendingPathComponent("zz-blocker")
        try "parent-is-a-file".write(to: blocker, atomically: true, encoding: .utf8)
        let before = try snapshot()
        let archive = try makeArchive(files: [
            "rime/rimelingo/generated/default.yaml": "patch:\n  menu/page_size: 5\n",
            "rime/rimelingo/imported/new.yaml": "replacement",
            "rime/rimelingo/subscriptions/new.txt": "new-subscription",
            "rime/custom_phrase_double.txt": "replacement-phrase",
            "rime/new_folder/nested/new.lua": "new-file",
            "stats/2026-10-01.json": "replacement-stats",
            "stats/new/nested/new.json": "new-stats",
            "stats/zz-blocker/failure.json": "cannot-write-through-a-file"
        ], version: version)
        let opened = try manager.open(archive)
        #expect(throws: (any Error).self) { try manager.restore(opened) }
        #expect(try snapshot() == before)
        let safety = try #require(try fm.contentsOfDirectory(at: manager.safetyDirectory, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == BackupManager.fileExtension })
        let saved = try manager.open(safety)
        #expect(saved.manifest.files["rime/rimelingo/generated/default.yaml"] != nil)
        manager.close(saved)
        #expect(try fm.contentsOfDirectory(atPath: manager.safetyDirectory.path).allSatisfy { !$0.hasPrefix(".restore-") })
    }

    @Test func emptyLayerStillRejectsAnEscapingDestination() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.removeItem(at: paths.generatedDir)
        let archive = root.appendingPathComponent("empty.rimelingobackup")
        try manager.create(at: archive, includeStats: false)
        let outside = root.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        let sentinel = outside.appendingPathComponent("default.yaml")
        try "outside-before".write(to: sentinel, atomically: true, encoding: .utf8)
        let before = try fm.attributesOfItem(atPath: sentinel.path)[.modificationDate] as? Date
        try fm.createSymbolicLink(at: paths.generatedDir, withDestinationURL: outside)
        #expect(throws: BackupManager.BackupError.self) { try manager.restore(manager.open(archive)) }
        #expect(try String(contentsOf: sentinel, encoding: .utf8) == "outside-before")
        #expect(try fm.attributesOfItem(atPath: sentinel.path)[.modificationDate] as? Date == before)
    }

    private struct SnapshotItem: Equatable {
        let data: Data?
        let modified: Date?
    }

    private func snapshot() throws -> [String: SnapshotItem] {
        let fm = FileManager.default
        var result: [String: SnapshotItem] = [:]
        for (prefix, directory) in [("rime", paths.userDataDir), ("stats", stats)] {
            let enumerator = try #require(fm.enumerator(at: directory, includingPropertiesForKeys: nil))
            for case let file as URL in enumerator {
                let attributes = try fm.attributesOfItem(atPath: file.path)
                let regular = attributes[.type] as? FileAttributeType == .typeRegular
                let relative = prefix + "/" + file.path.dropFirst(directory.path.count + 1)
                result[relative] = SnapshotItem(data: regular ? try Data(contentsOf: file) : nil,
                                                modified: regular ? attributes[.modificationDate] as? Date : nil)
            }
        }
        return result
    }

    private func makeArchive(files: [String: String], version: Int = 1) throws -> URL {
        let content = root.appendingPathComponent(UUID().uuidString).appendingPathComponent("RimeLingo Backup")
        let fm = FileManager.default
        try fm.createDirectory(at: content, withIntermediateDirectories: true)
        var digests: [String: String] = [:]
        for (relative, text) in files {
            let file = content.appendingPathComponent(relative)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
            digests[relative] = try PackageManager.sha256(of: file)
        }
        let directories = version == 2 ? BackupManager.replacementDirectories : nil
        for directory in directories ?? [] {
            try fm.createDirectory(at: content.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        let manifest = BackupManager.Manifest(format: BackupManager.format, version: version, created: Date(),
                                              includesStats: files.keys.contains { $0.hasPrefix("stats/") }, files: digests, directories: directories)
        try BackupManager.encoder.encode(manifest).write(to: content.appendingPathComponent("manifest.json"))
        let archive = root.appendingPathComponent("\(UUID().uuidString).rimelingobackup")
        try BackupManager.ditto(["-c", "-k", "--keepParent", content.path, archive.path])
        return archive
    }

    @Test func frequenciesComeFromAndGoBackToTheChosenSyncFolder() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let shared = root.appendingPathComponent("Cloud/sync")
        let own = shared.appendingPathComponent("x/rime_ice.userdb.txt"), other = shared.appendingPathComponent("y/rime_ice.userdb.txt")
        for file in [own, other] {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "old".write(to: file, atomically: true, encoding: .utf8)
        }
        try SettingsStore(paths: paths).setSyncDir(shared.path)
        try "installation_id: x\nsync_dir: \(shared.path)\n".write(
            to: paths.userDataDir.appendingPathComponent("installation.yaml"), atomically: true, encoding: .utf8)
        let included = manager.plan(includeStats: false).map(\.0).filter { $0.hasPrefix("rime/sync/") }
        #expect(included.sorted() == ["rime/sync/x/rime_ice.userdb.txt", "rime/sync/y/rime_ice.userdb.txt"])
        let archive = root.appendingPathComponent(BackupManager.suggestedName())
        try manager.create(at: archive, includeStats: false)

        // Both Macs have synced since.
        for file in [own, other] {
            try "new".write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(3600)], ofItemAtPath: file.path)
        }
        try manager.restore(manager.open(archive))
        #expect(try String(contentsOf: own, encoding: .utf8) == "old")
        #expect(try String(contentsOf: other, encoding: .utf8) == "new")

        // On a Mac whose chosen folder is gone, they go to the default one.
        try fm.removeItem(at: shared)
        try manager.restore(manager.open(archive))
        #expect(try String(contentsOf: paths.userDataDir.appendingPathComponent("sync/y/rime_ice.userdb.txt"), encoding: .utf8) == "old")
        #expect(!fm.fileExists(atPath: shared.path))
    }

    @Test func anOlderBackupSurvivesAFailedOne() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent(BackupManager.suggestedName())
        try manager.create(at: archive, includeStats: false)
        let before = try Data(contentsOf: archive)

        var failing = manager
        failing.pack = { _ in throw BackupManager.BackupError.archiveFailed("disk full") }
        #expect(throws: BackupManager.BackupError.self) { try failing.create(at: archive, includeStats: false) }
        var small = manager
        small.memberLimit = 3
        #expect(throws: BackupManager.BackupError.self) { try small.create(at: archive, includeStats: false) }
        small = manager
        small.byteLimit = 10
        #expect(throws: BackupManager.BackupError.self) { try small.create(at: archive, includeStats: false) }
        #expect(try Data(contentsOf: archive) == before)

        // A good one replaces it and leaves nothing beside it.
        try manager.create(at: archive, includeStats: true)
        #expect(try Data(contentsOf: archive) != before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasSuffix(".partial") })
    }

    @Test func aBackupOfALaterVersionSaysSo() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let content = root.appendingPathComponent("later/RimeLingo Backup")
        try FileManager.default.createDirectory(at: content, withIntermediateDirectories: true)
        try "{\"format\":\"rimelingo-backup\",\"version\":3}".write(
            to: content.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        let archive = root.appendingPathComponent("later.rimelingobackup")
        try BackupManager.ditto(["-c", "-k", "--keepParent", content.path, archive.path])
        let error = #expect(throws: BackupManager.BackupError.self) { try manager.open(archive) }
        #expect(error?.description == BackupManager.BackupError.newerVersion.description)
    }
}
