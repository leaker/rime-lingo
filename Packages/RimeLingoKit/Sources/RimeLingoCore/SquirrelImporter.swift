public import Foundation

/// Imports an existing Rime user directory (normally Squirrel's `~/Library/Rime`) into
/// the RimeLingo user directory.
///
/// The source directory is **never written to**: every operation reads from it and
/// writes under `RimeLingoPaths.userDataDir`. Copies use `FileManager.copyItem`, which clones
/// on APFS, so even large grammar models cost no extra disk space.
public struct SquirrelImporter: Sendable {
    public enum Action: Sendable, Equatable {
        /// Copy a file or directory as-is.
        case copy(String)
        /// Move a hand-written `*.custom.yaml` into the imported layer of `target`.
        case importCustom(String, ConfigTarget)
        /// Copy user dictionary snapshots so `sync_user_data` merges learned frequencies.
        case importSnapshots(String)
        case skip(String, reason: String)

        public var path: String {
            switch self {
            case let .copy(path), let .importCustom(path, _), let .importSnapshots(path), let .skip(path, _): path
            }
        }
    }

    public struct Plan: Sendable {
        public let source: URL
        public let actions: [Action]
        /// The learned-frequency snapshots an import would bring; 0 when the source was
        /// never synced.
        public let snapshotCount: Int
        public var copies: [String] { actions.compactMap { if case let .copy(path) = $0 { path } else { nil } } }
        public var customs: [(String, ConfigTarget)] {
            actions.compactMap { if case let .importCustom(path, target) = $0 { (path, target) } else { nil } }
        }
    }

    public struct Report: Sendable, Codable {
        public var source: String
        public var importedAt: Date
        public var copied: [String]
        public var customLayers: [String]
        public var snapshots: [String]
        public var colorSchemesCarriedOver: [String]
        /// Things the user should know, e.g. learned frequencies that could not be migrated.
        public var warnings: [String] = []
        /// The `schema_list` this import wrote into the generated layer in place of the
        /// imported one; the next import undoes it before looking at the list again.
        public var schemaListOverride: [String]?

        public static func url(_ paths: RimeLingoPaths) -> URL { paths.rimelingoDir.appendingPathComponent("import-report.json") }

        public static func load(_ paths: RimeLingoPaths) -> Report? {
            guard let data = try? Data(contentsOf: url(paths)) else { return nil }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try? decoder.decode(Report.self, from: data)
        }

        public func save(_ paths: RimeLingoPaths) throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(self).write(to: Self.url(paths), options: .atomic)
        }

        /// Records a problem found after the import itself (e.g. a snapshot merge that
        /// failed), so Settings shows it instead of a plain success.
        public static func appendWarning(_ warning: String, paths: RimeLingoPaths) {
            guard var report = load(paths), !report.warnings.contains(warning) else { return }
            // One merge-failure line: a later attempt replaces the earlier count.
            if warning.hasSuffix(mergeFailedSuffix) { report.warnings.removeAll { $0.hasSuffix(mergeFailedSuffix) } }
            report.warnings.append(warning)
            try? report.save(paths)
        }

        /// What this import brought over, a line per kind. `schemes` are the names of the
        /// schemes now enabled.
        public func summary(_ paths: RimeLingoPaths, schemes: [String]) -> [String] {
            var lines: [String] = []
            if !schemes.isEmpty { lines.append("方案：" + schemes.joined(separator: "、")) }
            let phrases = copied.reduce(0) { total, entry in
                // A merged table is listed as "name (merged +n)".
                let name = entry.components(separatedBy: " (merged +").first ?? entry
                let file = paths.userDataDir.appendingPathComponent(name)
                let isTable = (name.hasPrefix("custom_phrase") && name.hasSuffix(".txt")) || CustomPhrases.looksLikeTable(file)
                return total + (isTable ? CustomPhrases.load(from: file).phrases.count : 0)
            }
            if phrases > 0 { lines.append("自定义短语：\(phrases) 条") }
            if !snapshots.isEmpty { lines.append("词频记录：\(snapshots.count) 份") }
            if !customLayers.isEmpty { lines.append("你手写的个性化设置：\(customLayers.count) 个") }
            return lines
        }

        private static func failureURL(_ paths: RimeLingoPaths) -> URL { paths.rimelingoDir.appendingPathComponent("import-failure.txt") }

        /// An import the input method did by itself and could not finish: the guide says so.
        public static func recordFailure(_ reason: String, paths: RimeLingoPaths) {
            try? FileManager.default.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
            try? reason.write(to: failureURL(paths), atomically: true, encoding: .utf8)
        }

        public static func loadFailure(_ paths: RimeLingoPaths) -> String? {
            try? String(contentsOf: failureURL(paths), encoding: .utf8)
        }

        static func clearFailure(_ paths: RimeLingoPaths) { try? FileManager.default.removeItem(at: failureURL(paths)) }

        static let mergeFailedSuffix = " 份词频快照未能合并，学习到的词频可能没有完全迁移；可稍后重新导入。"

        public static func mergeFailed(_ count: Int) -> String { "\(count)\(mergeFailedSuffix)" }
    }

    public enum ImportError: Error, CustomStringConvertible {
        case sameDirectory
        case notRimeFolder
        case planMismatch

        public var description: String {
            switch self {
            case .notRimeFolder:
                "这个文件夹里没有 RIME 配置。请选择放着 default.custom.yaml 或 *.schema.yaml 等文件的 RIME 用户目录，例如 ~/Library/Rime。"
            case .sameDirectory: "导入源与 RimeLingo 用户目录相同或互相包含，已拒绝"
            case .planMismatch: "导入计划与当前导入源不一致"
            }
        }
    }

    /// Entries that belong to the source installation and must not be carried over.
    static let skipped: [String: String] = [
        "build": "编译出来的缓存，灵译会重新生成",
        "installation.yaml": "原输入法自己的身份信息",
        "user.yaml": "原输入法自己的使用状态",
        "squirrel.yaml": "鼠须管的默认外观，灵译用自己的",
        "weasel.yaml": "小狼毫（Windows）的设置",
        "weasel.custom.yaml": "小狼毫（Windows）的设置",
        "trash": "RIME 的废纸篓",
        ".git": "版本管理记录",
        ".DS_Store": "访达的显示记录"
    ]

    static let nonConfigNames: Set<String> = ["README", "LICENSE", "go.work", "go.work.sum", "Makefile", "others", "node_modules", "package.json"]

    public let paths: RimeLingoPaths
    public let source: URL
    /// Shared data directories of Squirrel application bundles, in search order. Read-only:
    /// schemas the imported `schema_list` needs but only Squirrel ships are copied from here.
    public let squirrelDataDirs: [URL]

    public init(
        paths: RimeLingoPaths, source: URL = RimeLingoPaths.squirrelUserDir,
        squirrelDataDirs: [URL] = RimeLingoPaths.squirrelSharedDataDirs
    ) {
        self.paths = paths
        self.source = source
        self.squirrelDataDirs = squirrelDataDirs
    }

    /// The main scheme of the source and the name it gives itself: the first of its schema
    /// list. Nil when the source lists none of its own.
    public func primaryScheme() -> (id: String, name: String)? {
        func load(_ url: URL) -> ConfigValue? { try? ConfigValue.load(contentsOf: url) }
        let list = load(source.appendingPathComponent("default.custom.yaml"))?["patch"]?["schema_list"]
            ?? load(source.appendingPathComponent("default.yaml"))?["schema_list"]
        guard let id = list?.listValue?.first?["schema"]?.stringValue else { return nil }
        let name = ([source] + squirrelDataDirs).lazy
            .compactMap { load($0.appendingPathComponent("\(id).schema.yaml"))?.value(at: "schema/name")?.stringValue }
            .first
        return (id, name ?? id)
    }

    /// Candidates per page and their layout as the source sets them, nil where it does not.
    public func candidateHabits() -> (pageSize: Int?, layout: String?) {
        func load(_ name: String) -> ConfigValue? { try? ConfigValue.load(contentsOf: source.appendingPathComponent(name)) }
        func value(_ file: ConfigValue?, _ section: String, _ key: String) -> ConfigValue? {
            file?["patch"]?["\(section)/\(key)"] ?? file?["patch"]?[section]?[key]
        }
        let pageSize = value(load("default.custom.yaml"), "menu", "page_size")?.doubleValue
            ?? load("default.yaml")?.value(at: "menu/page_size")?.doubleValue
        // A color scheme's own layout counts before the style's, as in Squirrel.
        let squirrel = load("squirrel.custom.yaml")
        let scheme = value(squirrel, "style", "color_scheme")?.stringValue
        let layout = scheme.flatMap {
            squirrel?["patch"]?["preset_color_schemes/\($0)"]?["candidate_list_layout"]
                ?? squirrel?["patch"]?["preset_color_schemes"]?[$0]?["candidate_list_layout"]
        } ?? value(squirrel, "style", "candidate_list_layout")
        return (pageSize.map { Int($0) }, layout?.stringValue)
    }

    public func plan() throws -> Plan {
        let fm = FileManager.default
        let names = try fm.contentsOfDirectory(atPath: source.path).sorted()
        // Anything else would be copied wholesale into the input method's folder.
        guard names.contains(where: Self.isRimeFile) else { throw ImportError.notRimeFolder }
        let syncDir = customSyncDir
        var actions: [Action] = names.map { name in
            if let reason = Self.skipped[name] { return .skip(name, reason: reason) }
            // Hidden entries (.git, .specstory, .vscode…) and repository files are not
            // part of a Rime configuration and may hold unrelated private data.
            if name.hasPrefix(".") { return .skip(name, reason: "隐藏文件，不属于输入法配置") }
            if Self.nonConfigNames.contains(name) || name.hasSuffix(".md") {
                return .skip(name, reason: "项目说明等文件，不属于输入法配置")
            }
            if name.hasSuffix(".userdb") { return .skip(name, reason: "正在使用的词频库，词频改从同步快照导入") }
            if name == "sync" {
                return syncDir == nil ? .importSnapshots(name) : .skip(name, reason: "原输入法的同步目录在别处，从那里导入")
            }
            if name.hasSuffix(".custom.yaml") {
                let base = String(name.dropLast(".custom.yaml".count))
                let target: ConfigTarget = switch base {
                case "default": .default
                case "squirrel": .frontend
                default: .schema(base)
                }
                return .importCustom(name, target)
            }
            return .copy(name)
        }
        if let syncDir { actions.append(.importSnapshots(syncDir.path)) }
        let snapshots = actions.reduce(0) { total, action in
            guard case let .importSnapshots(name) = action else { return total }
            return total + ((try? snapshotFiles(in: folder(named: name)))?.count ?? 0)
        }
        return Plan(source: source, actions: actions, snapshotCount: snapshots)
    }

    /// A file only a RIME user directory holds.
    private static func isRimeFile(_ name: String) -> Bool {
        ["default.yaml", "installation.yaml", "user.yaml"].contains(name)
            || [".custom.yaml", ".schema.yaml", ".dict.yaml"].contains { name.hasSuffix($0) }
            || (name.hasPrefix("custom_phrase") && name.hasSuffix(".txt"))
    }

    private func folder(named name: String) -> URL {
        name.hasPrefix("/") ? URL(fileURLWithPath: name, isDirectory: true) : source.appendingPathComponent(name)
    }

    /// `<sync>/<installation>/*.userdb.txt`.
    private func snapshotFiles(in syncDir: URL) throws -> [(installation: String, name: String)] {
        let fm = FileManager.default
        return try fm.contentsOfDirectory(atPath: syncDir.path).sorted().flatMap { installation in
            let folder = syncDir.appendingPathComponent(installation)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue
            else { return [(installation: String, name: String)]() }
            return try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".userdb.txt") }.sorted()
                .map { (installation, $0) }
        }
    }

    /// Source installation identity and sync location are read, never copied to RimeLingo.
    var customSyncDir: URL? {
        guard let value = (try? ConfigValue.load(contentsOf: source.appendingPathComponent("installation.yaml")))?["sync_dir"]?.stringValue,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let expanded = (value as NSString).expandingTildeInPath
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded, isDirectory: true) : source.appendingPathComponent(expanded, isDirectory: true)
        return url.standardizedFileURL
    }

    @discardableResult
    public func execute(_ plan: Plan) throws -> Report {
        let fm = FileManager.default
        guard plan.source.standardizedFileURL == source.standardizedFileURL else { throw ImportError.planMismatch }
        let from = source.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let to = paths.userDataDir.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard !from.hasPrefix(to), !to.hasPrefix(from) else { throw ImportError.sameDirectory }
        let layers = ConfigLayers(paths: paths)
        try fm.createDirectory(at: paths.userDataDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.importedDir, withIntermediateDirectories: true)

        var report = Report(
            source: source.path, importedAt: Date(), copied: [], customLayers: [], snapshots: [], colorSchemesCarriedOver: []
        )

        for action in plan.actions {
            switch action {
            case let .copy(name):
                let incoming = source.appendingPathComponent(name)
                let destination = paths.userDataDir.appendingPathComponent(name)
                // Phrase tables may have been edited in RimeLingo since the last import:
                // merge instead of overwriting so nothing added there is lost.
                if fm.fileExists(atPath: destination.path), CustomPhrases.looksLikeTable(incoming),
                   !fm.contentsEqual(atPath: destination.path, andPath: incoming.path) {
                    var merged = CustomPhrases.load(from: destination)
                    let result = merged.merge(CustomPhrases.load(from: incoming))
                    if result.added > 0 { try merged.save(to: destination) }
                    report.copied.append("\(name) (merged +\(result.added))")
                } else {
                    try Self.replace(destination, withCopyOf: incoming)
                    report.copied.append(name)
                }

            case let .importCustom(name, target):
                let imported = layers.importedURL(target)
                let incoming = source.appendingPathComponent(name)
                // Keep a copy of a previous imported layer (it may carry edits made in RimeLingo).
                if fm.fileExists(atPath: imported.path), !fm.contentsEqual(atPath: imported.path, andPath: incoming.path) {
                    try layers.backup(imported)
                }
                try Self.replace(imported, withCopyOf: incoming)
                try layers.installShim(target)
                layers.invalidateBuild(target)
                report.customLayers.append("\(name) → \(imported.path.replacingOccurrences(of: paths.userDataDir.path + "/", with: ""))")

            case let .importSnapshots(name):
                let syncDir = folder(named: name)
                let external = syncDir.resolvingSymlinksInPath().standardizedFileURL.path + "/"
                if external.hasPrefix(to) || to.hasPrefix(external) {
                    report.warnings.append("同步目录与 RimeLingo 用户目录重叠，词频快照未导入。")
                    continue
                }
                do {
                    report.snapshots += try importSnapshots(from: syncDir)
                } catch {
                    report.warnings.append("同步目录不存在或无法完整读取，词频快照可能未导入：\(syncDir.path)")
                }

            case .skip:
                continue
            }
        }

        report.colorSchemesCarriedOver = try carryOverColorSchemes(layers: layers)
        try resolveListedSchemas(layers: layers, report: &report)
        if plan.actions.contains(where: { if case .importSnapshots = $0 { true } else { false } }), report.snapshots.isEmpty {
            report.warnings.append("未找到词频快照（sync/*/*.userdb.txt）：请先在鼠须管中执行「同步用户数据」再导入，否则学习到的词频不会迁移。")
        } else if !plan.actions.contains(where: { if case .importSnapshots = $0 { true } else { false } }) {
            report.warnings.append("导入源没有 sync 目录，学习到的词频不会迁移。")
        }

        try report.save(paths)
        Report.clearFailure(paths)
        return report
    }

    /// Copies to a temporary sibling first, then swaps it in, so a failed copy never
    /// leaves the destination deleted.
    static func replace(_ destination: URL, withCopyOf source: URL) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".rimelingo-\(UUID().uuidString)-\(destination.lastPathComponent)")
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: source, to: staging)
        do {
            if fm.fileExists(atPath: destination.path) {
                var isDirectory: ObjCBool = false
                fm.fileExists(atPath: destination.path, isDirectory: &isDirectory)
                if isDirectory.boolValue {
                    let old = destination.deletingLastPathComponent().appendingPathComponent(".rimelingo-old-\(UUID().uuidString)")
                    try fm.moveItem(at: destination, to: old)
                    try fm.moveItem(at: staging, to: destination)
                    try? fm.removeItem(at: old)
                } else {
                    _ = try fm.replaceItemAt(destination, withItemAt: staging)
                }
            } else {
                try fm.moveItem(at: staging, to: destination)
            }
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// Copies `<sync>/<installation>/*.userdb.txt` into RimeLingo's sync dir under the source
    /// installation id. librime's `sync_user_data` then merges them into RimeLingo's userdb.
    private func importSnapshots(from syncDir: URL) throws -> [String] {
        let fm = FileManager.default
        var imported: [String] = []
        for (installation, snapshot) in try snapshotFiles(in: syncDir) {
            let destination = paths.userDataDir.appendingPathComponent("sync/\(installation)", isDirectory: true)
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            try Self.replace(destination.appendingPathComponent(snapshot),
                             withCopyOf: syncDir.appendingPathComponent(installation).appendingPathComponent(snapshot))
            imported.append("\(installation)/\(snapshot)")
        }
        return imported
    }

    /// Color schemes the imported frontend patch refers to but only the source's
    /// `squirrel.yaml` defines are copied into the generated frontend layer.
    private func carryOverColorSchemes(layers: ConfigLayers) throws -> [String] {
        let importedFrontend = layers.importedURL(.frontend)
        guard let patch = (try? ConfigValue.load(contentsOf: importedFrontend))?["patch"] else { return [] }
        let referenced = ["style/color_scheme", "style/color_scheme_dark"].compactMap { key in
            patch[key]?.stringValue ?? patch.value(at: key)?.stringValue
        }
        let definedInPatch = Set((patch["preset_color_schemes"]?.entries ?? []).map(\.key)
            + (patch.entries ?? []).compactMap { entry in
                entry.key.hasPrefix("preset_color_schemes/") ? String(entry.key.dropFirst("preset_color_schemes/".count)) : nil
            })
        let missing = referenced.filter { !definedInPatch.contains($0) }
        guard !missing.isEmpty,
              let squirrel = try? ConfigValue.load(contentsOf: source.appendingPathComponent("squirrel.yaml")),
              let presets = squirrel["preset_color_schemes"]
        else { return [] }

        var carried: [String] = []
        try layers.updateGenerated(.frontend) { generated in
            for name in missing {
                guard let scheme = presets[name] else { continue }
                let key = "preset_color_schemes/\(name)"
                generated.removeAll { $0.key == key }
                generated.append(.init(key, scheme))
                carried.append(name)
            }
        }
        return carried
    }
}
