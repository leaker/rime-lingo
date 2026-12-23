import Foundation
@testable import RimeLingoCore
import Testing

struct SquirrelImporterTests {
    let source: URL
    let paths: RimeLingoPaths

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rimelingo-import-\(UUID().uuidString)")
        source = root.appendingPathComponent("Rime")
        paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("RimeLingo"))
        let fm = FileManager.default
        try fm.createDirectory(at: source.appendingPathComponent("build"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source.appendingPathComponent("lua"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source.appendingPathComponent("rime_ice.userdb"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source.appendingPathComponent("sync/abc-123"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source.appendingPathComponent(".specstory"), withIntermediateDirectories: true)
        let files: [String: String] = [
            "default.custom.yaml": "# mine\npatch:\n  menu/page_size: 9\n",
            "rime_ice.custom.yaml": "patch:\n  speller/algebra: [\"derive/^l/n/\"]\n",
            "squirrel.custom.yaml": "patch:\n  style/color_scheme: ink\n  app_options:\n    com.apple.Terminal: {ascii_mode: true}\n",
            "squirrel.yaml": "preset_color_schemes:\n  ink:\n    name: Ink\n    back_color: 0x000000\n",
            "rime_ice.schema.yaml": "schema: {schema_id: rime_ice}\n",
            "custom_phrase.txt": "RimeLingo\trimelingo\t1\n",
            "installation.yaml": "installation_id: abc-123\n",
            "user.yaml": "var: {}\n",
            "build/default.yaml": "x: 1\n",
            "lua/date.lua": "-- lua\n",
            "rime_ice.userdb/LOCK": "",
            "sync/abc-123/rime_ice.userdb.txt": "# snapshot\n",
            ".specstory/history.md": "private\n",
            "README.md": "# readme\n",
            "go.work": "go 1.22\n"
        ]
        for (path, text) in files {
            try text.write(to: source.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
    }

    /// Snapshot of every file under the source with its modification date.
    private func fingerprint() throws -> [String: Date] {
        var result: [String: Date] = [:]
        let enumerator = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.contentModificationDateKey])!
        for case let url as URL in enumerator {
            result[url.path] = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        return result
    }

    @Test func theSummarySaysWhatCameOver() throws {
        SquirrelImporter.Report.recordFailure("读不了", paths: paths)
        let importer = SquirrelImporter(paths: paths, source: source)
        let report = try importer.execute(importer.plan())
        // A failure recorded before is over once an import works.
        #expect(SquirrelImporter.Report.loadFailure(paths) == nil)
        #expect(report.summary(paths, schemes: ["雾凇拼音"])
            == ["方案：雾凇拼音", "自定义短语：1 条", "词频记录：1 份", "你手写的个性化设置：3 个"])
    }

    @Test func theSourceNamesItsMainScheme() throws {
        let importer = SquirrelImporter(paths: paths, source: source, squirrelDataDirs: [])
        #expect(importer.primaryScheme() == nil)
        try "patch:\n  schema_list:\n    - {schema: mine}\n    - {schema: rime_ice}\n"
            .write(to: source.appendingPathComponent("default.custom.yaml"), atomically: true, encoding: .utf8)
        try "schema: {schema_id: mine, name: 我的方案}\n"
            .write(to: source.appendingPathComponent("mine.schema.yaml"), atomically: true, encoding: .utf8)
        let primary = try #require(importer.primaryScheme())
        #expect(primary.id == "mine" && primary.name == "我的方案")
    }

    @Test func theSourceSaysHowItShowsCandidates() throws {
        let importer = SquirrelImporter(paths: paths, source: source, squirrelDataDirs: [])
        try "patch:\n  menu/page_size: 6\n"
            .write(to: source.appendingPathComponent("default.custom.yaml"), atomically: true, encoding: .utf8)
        try "patch:\n  style:\n    candidate_list_layout: stacked\n"
            .write(to: source.appendingPathComponent("squirrel.custom.yaml"), atomically: true, encoding: .utf8)
        #expect(importer.candidateHabits().pageSize == 6 && importer.candidateHabits().layout == "stacked")
        try "patch:\n  menu:\n    page_size: 8\n"
            .write(to: source.appendingPathComponent("default.custom.yaml"), atomically: true, encoding: .utf8)
        try "patch:\n  style/color_scheme: mine\n  preset_color_schemes/mine:\n    candidate_list_layout: linear\n  style/candidate_list_layout: stacked\n"
            .write(to: source.appendingPathComponent("squirrel.custom.yaml"), atomically: true, encoding: .utf8)
        #expect(importer.candidateHabits().pageSize == 8 && importer.candidateHabits().layout == "linear")
    }

    @Test func plansSkipsAndLayers() throws {
        let plan = try SquirrelImporter(paths: paths, source: source).plan()
        #expect(plan.copies.sorted() == ["custom_phrase.txt", "lua", "rime_ice.schema.yaml"])
        #expect(plan.customs.map(\.1).contains(.frontend))
        #expect(plan.customs.map(\.1).contains(.schema("rime_ice")))
        let skipped = plan.actions.compactMap { if case let .skip(path, _) = $0 { path } else { nil } }
        #expect(Set(skipped) == ["build", "installation.yaml", "user.yaml", "squirrel.yaml", "rime_ice.userdb", ".specstory", "README.md", "go.work"])
    }

    @Test func importsWithoutTouchingSource() throws {
        let before = try fingerprint()
        let importer = SquirrelImporter(paths: paths, source: source)
        let report = try importer.execute(importer.plan())
        #expect(try fingerprint() == before)

        let layers = ConfigLayers(paths: paths)
        // Hand-written layers are byte-identical copies.
        #expect(try Data(contentsOf: layers.importedURL(.default)) == Data(contentsOf: source.appendingPathComponent("default.custom.yaml")))
        #expect(try Data(contentsOf: layers.importedURL(.frontend)) == Data(contentsOf: source.appendingPathComponent("squirrel.custom.yaml")))
        // Shims carry the composed imported patch.
        let shim = try String(contentsOf: layers.shimURL(.schema("rime_ice")), encoding: .utf8)
        #expect(shim.hasPrefix(ConfigLayers.shimMarker))
        #expect(shim.contains("derive/^l/n/"))
        // Snapshots staged for sync, live LevelDB and build output left behind.
        #expect(FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent("sync/abc-123/rime_ice.userdb.txt").path))
        #expect(!FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent("rime_ice.userdb").path))
        #expect(!FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent("build/default.yaml").path))
        #expect(!FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent("installation.yaml").path))
        // Referenced color scheme only defined in squirrel.yaml is carried over.
        #expect(report.colorSchemesCarriedOver == ["ink"])
        #expect(layers.generatedValue(.frontend, keypath: "preset_color_schemes/ink")?["name"] == "Ink")
        #expect(FileManager.default.fileExists(atPath: paths.rimelingoDir.appendingPathComponent("import-report.json").path))
    }

    @Test func reimportReplacesPreviousLayers() throws {
        let importer = SquirrelImporter(paths: paths, source: source)
        try importer.execute(importer.plan())
        try "patch:\n  menu/page_size: 7\n".write(to: source.appendingPathComponent("default.custom.yaml"), atomically: true, encoding: .utf8)
        try importer.execute(importer.plan())
        let text = try String(contentsOf: ConfigLayers(paths: paths).importedURL(.default), encoding: .utf8)
        #expect(text.contains("page_size: 7"))
    }
}

extension SquirrelImporterTests {
    @Test func refusesSameDirectoryAndWarnsWithoutSnapshots() throws {
        let selfImport = SquirrelImporter(paths: RimeLingoPaths(userDataDir: source), source: source)
        #expect(throws: SquirrelImporter.ImportError.self) { try selfImport.execute(selfImport.plan()) }

        try FileManager.default.removeItem(at: source.appendingPathComponent("sync/abc-123/rime_ice.userdb.txt"))
        let importer = SquirrelImporter(paths: paths, source: source)
        let report = try importer.execute(importer.plan())
        #expect(report.warnings.count == 1)
    }

    @Test func reimportBacksUpEditedImportedLayer() throws {
        let importer = SquirrelImporter(paths: paths, source: source)
        try importer.execute(importer.plan())
        try "# edited in RimeLingo\npatch: {}\n".write(to: ConfigLayers(paths: paths).importedURL(.default), atomically: true, encoding: .utf8)
        try importer.execute(importer.plan())
        let backups = FileManager.default.enumerator(atPath: paths.rimelingoDir.appendingPathComponent("backup").path)?.allObjects as? [String] ?? []
        #expect(backups.contains { $0.hasSuffix("default.custom.yaml") })
    }
}

extension SquirrelImporterTests {
    @Test func reimportMergesPhraseTablesInsteadOfOverwriting() throws {
        try "# Rime table\n#@/db_type\ttabledb\n罗磊\tll\n".write(to: source.appendingPathComponent("custom_phrase_double.txt"), atomically: true, encoding: .utf8)
        let importer = SquirrelImporter(paths: paths, source: source)
        try importer.execute(importer.plan())
        let table = paths.userDataDir.appendingPathComponent("custom_phrase_double.txt")
        var edited = CustomPhrases.load(from: table)
        _ = edited.add(.init(text: "RimeLingo 新增", code: "xz"))
        try edited.save(to: table)
        try importer.execute(importer.plan())
        let texts = CustomPhrases.load(from: table).phrases.map(\.text)
        #expect(texts.contains("罗磊") && texts.contains("RimeLingo 新增"))
    }
}

extension SquirrelImporterTests {
    @Test(arguments: ["absolute", "relative", "tilde"])
    func importsOnlyConfiguredSyncDirectory(kind: String) throws {
        let fm = FileManager.default
        let external = source.deletingLastPathComponent().appendingPathComponent("External Sync")
        try fm.createDirectory(at: external.appendingPathComponent("device"), withIntermediateDirectories: true)
        let snapshot = external.appendingPathComponent("device/test.userdb.txt")
        try "# synthetic snapshot\n".write(to: snapshot, atomically: true, encoding: .utf8)
        let before = try Data(contentsOf: snapshot)
        let path: String
        switch kind {
        case "relative": path = "../External Sync"
        case "tilde":
            let home = fm.homeDirectoryForCurrentUser.path
            // A temporary fixture under home exercises ~ without reading user data.
            let local = fm.homeDirectoryForCurrentUser.appendingPathComponent(".rimelingo-sync-test-\(UUID().uuidString)")
            try fm.createSymbolicLink(at: local, withDestinationURL: external)
            defer { try? fm.removeItem(at: local) }
            path = "~" + local.path.dropFirst(home.count)
            try verifyConfiguredSync(path, expected: before)
            return
        default: path = external.path
        }
        try verifyConfiguredSync(path, expected: before)
        #expect(try Data(contentsOf: snapshot) == before)
    }

    private func verifyConfiguredSync(_ path: String, expected: Data) throws {
        let yaml = try ConfigValue.map([.init("sync_dir", .string(path))]).yamlString()
        try yaml.write(to: source.appendingPathComponent("installation.yaml"), atomically: true, encoding: .utf8)
        let importer = SquirrelImporter(paths: paths, source: source)
        let report = try importer.execute(importer.plan())
        #expect(report.snapshots == ["device/test.userdb.txt"])
        #expect(report.warnings.isEmpty)
        #expect(try Data(contentsOf: paths.userDataDir.appendingPathComponent("sync/device/test.userdb.txt")) == expected)
        #expect(!FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent("sync/abc-123/rime_ice.userdb.txt").path))
    }

    @Test(arguments: ["missing", "file", "denied", "overlap"])
    func warnsWhenConfiguredSnapshotsCannotBeRead(kind: String) throws {
        let fm = FileManager.default
        let external = kind == "overlap" ? paths.userDataDir : source.deletingLastPathComponent().appendingPathComponent("unreadable")
        if kind == "file" { try "not a folder".write(to: external, atomically: true, encoding: .utf8) }
        if kind == "denied" {
            try fm.createDirectory(at: external, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: external.path)
        }
        defer { if kind == "denied" { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: external.path) } }
        try ConfigValue.map([.init("sync_dir", .string(external.path))]).yamlString()
            .write(to: source.appendingPathComponent("installation.yaml"), atomically: true, encoding: .utf8)
        let importer = SquirrelImporter(paths: paths, source: source)
        let report = try importer.execute(importer.plan())
        #expect(report.snapshots.isEmpty)
        #expect(!report.warnings.isEmpty)
    }
}

extension SquirrelImporterTests {
    @Test func laterMergeFailuresAreRecordedOnceInTheReport() throws {
        let importer = SquirrelImporter(paths: paths, source: source)
        _ = try importer.execute(importer.plan())
        let warning = SquirrelImporter.Report.mergeFailed(1)
        SquirrelImporter.Report.appendWarning(warning, paths: paths)
        SquirrelImporter.Report.appendWarning(warning, paths: paths)
        #expect(SquirrelImporter.Report.load(paths)?.warnings.filter { $0 == warning }.count == 1)
        // A new import starts a fresh report.
        _ = try importer.execute(importer.plan())
        #expect(SquirrelImporter.Report.load(paths)?.warnings.contains(warning) == false)
    }
}

extension SquirrelImporterTests {
    @Test func mergeFailureWarningKeepsOnlyTheLatestCount() throws {
        let importer = SquirrelImporter(paths: paths, source: source)
        _ = try importer.execute(importer.plan())
        SquirrelImporter.Report.appendWarning(SquirrelImporter.Report.mergeFailed(2), paths: paths)
        SquirrelImporter.Report.appendWarning(SquirrelImporter.Report.mergeFailed(1), paths: paths)
        let warnings = SquirrelImporter.Report.load(paths)?.warnings ?? []
        #expect(warnings.filter { $0.contains("词频快照未能合并") } == [SquirrelImporter.Report.mergeFailed(1)])
    }

    @Test func everySkippedFileSaysWhyInChinese() {
        for (name, reason) in SquirrelImporter.skipped {
            #expect(reason.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }, "\(name)")
        }
    }
}

struct SquirrelImportPreviewTests {
    @Test func aFolderWithoutRimeFilesIsRefusedAndThePreviewKnowsAboutFrequencies() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("import-preview-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        try files.createDirectory(at: source.appendingPathComponent("sync/abc"), withIntermediateDirectories: true)
        let importer = SquirrelImporter(paths: RimeLingoPaths(userDataDir: root.appendingPathComponent("user")), source: source)
        try Data("x".utf8).write(to: source.appendingPathComponent("photo.jpg"))
        #expect(throws: SquirrelImporter.ImportError.self) { try importer.plan() }

        try Data("patch: {}\n".utf8).write(to: source.appendingPathComponent("default.custom.yaml"))
        #expect(try importer.plan().snapshotCount == 0)
        try Data("#".utf8).write(to: source.appendingPathComponent("sync/abc/rime_ice.userdb.txt"))
        #expect(try importer.plan().snapshotCount == 1)
    }
}
