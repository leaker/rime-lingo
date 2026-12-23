import Foundation

/// An input schema found in the user or shared data directory.
public struct SchemaInfo: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let author: String
    public let summary: String
    public let fromUserDir: Bool

    /// What a shipped scheme nobody types with by itself is for; nil for an ordinary one.
    public var helperNote: String? { Self.helperNotes[id] }

    private static let helperNotes = [
        "melt_eng": "中英文混着打时出英文单词。主方案会自动调用，不启用也能用。",
        "radical_pinyin": "输入 uU 加部件的拼音，打出不认识的字。主方案会自动调用，不启用也能用。",
        "t9": "给手机九宫格键盘用的。用电脑键盘打字，不启用也一样。"
    ]
}

public enum SchemaDiscovery {
    /// All `*.schema.yaml` in user + shared dirs (user copies shadow shared ones).
    public static func available(paths: RimeLingoPaths) -> [SchemaInfo] {
        var found: [String: SchemaInfo] = [:]
        let dirs = [(paths.sharedDataDir, false), (paths.userDataDir, true)]
        for (dir, isUser) in dirs {
            guard let dir, let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
            for name in names where name.hasSuffix(".schema.yaml") {
                guard let info = read(dir.appendingPathComponent(name), fromUserDir: isUser) else { continue }
                found[info.id] = info
            }
        }
        return found.values.sorted { $0.id < $1.id }
    }

    static func read(_ url: URL, fromUserDir: Bool) -> SchemaInfo? {
        // Only the leading `schema:` block matters; avoid parsing multi-MB files fully.
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 16 * 1024)) ?? Data(), as: UTF8.self)
        var block: [String] = []
        var inSchema = false
        for line in head.components(separatedBy: .newlines) {
            if line.hasPrefix("schema:") { inSchema = true; block.append(line); continue }
            if inSchema {
                if let first = line.first, !first.isWhitespace, first != "#" { break }
                block.append(line)
            }
        }
        guard let schema = (try? ConfigValue.parse(yaml: block.joined(separator: "\n")))?["schema"],
              let id = schema["schema_id"]?.stringValue else { return nil }
        let authors = schema["author"]?.listValue?.compactMap(\.stringValue) ?? [schema["author"]?.stringValue].compactMap { $0 }
        return SchemaInfo(
            id: id,
            name: schema["name"]?.stringValue ?? id,
            author: authors.joined(separator: ", "),
            summary: (schema["description"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            fromUserDir: fromUserDir
        )
    }
}

extension SchemaInfo {
    /// Under an enabled scheme whose file is gone. The last enabled one cannot be removed,
    /// so that case says what to do first.
    public static func missingFileNote(enabledCount: Int) -> String {
        enabledCount > 1
            ? "找不到这个方案的文件。可以点右边的减号从列表移除，或到「词库」页重新安装。"
            : "找不到这个方案的文件。到「词库」页重新安装；或者先启用下面的另一个方案，再把它移除。"
    }
}

extension SettingsStore {
    /// Writes a new `schema_list` into the generated default layer.
    public func setEnabledSchemas(_ ids: [String]) throws {
        let list = ConfigValue.list(ids.map { .map([.init("schema", .string($0))]) })
        try layers.setGenerated(.default, keypath: "schema_list", value: list)
    }

    /// After `package` was installed over `previous` (nil for a first install): an enabled
    /// schema that no longer exists anywhere, and was either installed by the previous
    /// version or is one of the package's `formerSchemas`, takes the place of the first
    /// schema the package lists that exists now, or leaves the list when there is none.
    /// Upstream renames and corrected registry entries thus keep the user's choice working.
    /// Returns whether the list changed; it is never emptied.
    @discardableResult
    public func followSchemas(of package: DictionaryPackage, from previous: InstalledPackage?) throws -> Bool {
        let gone = Set((previous?.schemaIDs ?? []) + (package.formerSchemas ?? [])).filter { !schemaExists($0) }
        let enabled = pendingSchemas()
        guard enabled.contains(where: gone.contains) else { return false }
        let successor = package.schemas.first(where: schemaExists)
        var list: [String] = []
        for id in enabled {
            if let kept = gone.contains(id) ? successor : id, !list.contains(kept) { list.append(kept) }
        }
        guard !list.isEmpty, list != enabled else { return false }
        try setEnabledSchemas(list)
        return true
    }

    /// After `package` was uninstalled: its schemas leave the list. When none is left, the one
    /// RimeLingo ships takes over, so that typing goes on.
    func dropSchemas(of package: InstalledPackage) throws {
        let enabled = pendingSchemas()
        let gone = Set(package.schemaIDs.filter { !schemaExists($0) })
        guard enabled.contains(where: gone.contains) else { return }
        var list = enabled.filter { !gone.contains($0) }
        if list.isEmpty { list = [Self.shippedSchema].filter(schemaExists) }
        guard !list.isEmpty else { return }
        try setEnabledSchemas(list)
    }

    /// What types when nothing else is installed.
    public static let shippedSchema = "rime_ice"

    private func schemaExists(_ id: String) -> Bool {
        [paths.userDataDir, paths.sharedDataDir].compactMap { $0 }
            .contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent(id + ".schema.yaml").path) }
    }

    /// True while the scheme list is the one RimeLingo ships: neither Settings, an import nor a
    /// file of the user's has set or edited it. A layer that cannot be read counts as set.
    public func usesShippedSchemaList() -> Bool {
        guard !FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent("default.yaml").path),
              !layers.hasForeignCustomFile(.default),
              let defaults = try? layers.defaultsPatch(.default),
              let imported = try? layers.importedPatch(.default),
              let generated = try? layers.generatedPatch(.default) else { return false }
        return !(defaults + imported + generated).contains { $0.key == "schema_list" || $0.key.hasPrefix("schema_list/") }
    }

    /// The scheme librime remembers as chosen last (`user.yaml`), nil when none is recorded.
    public func schemaInUse() -> String? {
        let url = paths.userDataDir.appendingPathComponent("user.yaml")
        return (try? ConfigValue.load(contentsOf: url))?.value(at: "var/previously_selected_schema")?.stringValue
    }

    /// `schema_list` including a pending (not yet deployed) change.
    public func pendingSchemas() -> [String] {
        let list = layers.generatedValue(.default, keypath: "schema_list") ?? built(.default)?.value(at: "schema_list")
        return (list?.listValue ?? []).compactMap { $0["schema"]?.stringValue }
    }

    // MARK: - App options

    public struct AppOption: Sendable, Hashable, Identifiable {
        public var bundleID: String
        /// Initial Chinese/English state of the app.
        public enum InitialMode: String, Sendable, Hashable, CaseIterable {
            /// No rule: the app follows the shared state.
            case shared
            case english
            case chinese
        }

        public var initialMode: InitialMode
        public var noInline: Bool
        public var vimMode: Bool
        public var asciiPunct: Bool
        public var id: String { bundleID }

        public init(bundleID: String, initialMode: InitialMode = .english, noInline: Bool = false, vimMode: Bool = false, asciiPunct: Bool = false) {
            self.bundleID = bundleID
            self.initialMode = initialMode
            self.noInline = noInline
            self.vimMode = vimMode
            self.asciiPunct = asciiPunct
        }

        var configValue: ConfigValue {
            var entries: [ConfigValue.Entry] = []
            switch initialMode {
            case .english: entries.append(.init("ascii_mode", true))
            case .chinese: entries.append(.init("ascii_mode", false))
            case .shared: break
            }
            if noInline { entries.append(.init("no_inline", true)) }
            if vimMode { entries.append(.init("vim_mode", true)) }
            if asciiPunct { entries.append(.init("ascii_punct", true)) }
            return .map(entries)
        }
    }

    /// Effective app options: the frontend config as it will be after the pending edits
    /// (composed from the layers when nothing has been built yet).
    public func appOptions() -> [AppOption] {
        (previewFrontend()["app_options"]?.entries ?? []).compactMap { entry in
            guard entry.value.entries?.isEmpty == false else { return nil }
            return AppOption(
                bundleID: entry.key,
                initialMode: entry.value["ascii_mode"]?.boolValue.map { $0 ? .english : .chinese } ?? .shared,
                noInline: entry.value["no_inline"]?.boolValue ?? false,
                vimMode: entry.value["vim_mode"]?.boolValue ?? false,
                asciiPunct: entry.value["ascii_punct"]?.boolValue ?? false
            )
        }
    }

    public func setAppOption(_ option: AppOption) throws {
        try layers.setGenerated(.frontend, keypath: "app_options/\(option.bundleID)", value: option.configValue)
    }

    /// Removing writes an empty map so options inherited from other layers are cleared too.
    public func removeAppOption(_ bundleID: String) throws {
        try layers.setGenerated(.frontend, keypath: "app_options/\(bundleID)", value: .map([]))
    }

    // MARK: - Sync directory (installation.yaml)

    var installationURL: URL { paths.userDataDir.appendingPathComponent("installation.yaml") }

    public func installationInfo() -> ConfigValue { (try? ConfigValue.load(contentsOf: installationURL)) ?? .map([]) }

    public var syncDir: String? { installationInfo()["sync_dir"]?.stringValue }

    /// The chosen sync folder when it is not there (moved, renamed, or on a drive that is not
    /// plugged in). Syncing then would make a new folder somewhere and look done.
    public var missingSyncDir: String? {
        guard let path = syncDir, !path.isEmpty else { return nil }
        var isDirectory: ObjCBool = false // follows a link: the user may have chosen one
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue ? nil : path
    }

    public static func missingSyncDirMessage(_ path: String) -> String {
        "找不到同步文件夹「\(path)」，词频没有同步。接上硬盘，或到「同步与备份」重新选择文件夹。"
    }

    /// Sets `sync_dir` in installation.yaml (nil = librime default `<user dir>/sync`).
    public func setSyncDir(_ path: String?) throws {
        var info = installationInfo()
        info.set(path.map(ConfigValue.string), at: "sync_dir")
        try info.yamlString().write(to: installationURL, atomically: true, encoding: .utf8)
    }
}

extension SettingsStore {
    /// The frontend config as it will look after the next deploy: the deployed
    /// `build/rimelingo.yaml` (or the shipped `rimelingo.yaml` before the first deploy) with pending
    /// generated edits applied. Drives the live appearance preview.
    public func previewFrontend() -> ConfigValue {
        var base: ConfigValue
        var pending = (try? layers.generatedPatch(.frontend)) ?? []
        if let built = built(.frontend) {
            base = built
        } else {
            base = paths.sharedDataDir.flatMap { try? ConfigValue.load(contentsOf: $0.appendingPathComponent("rimelingo.yaml")) } ?? .map([])
            pending = (try? layers.composedPatch(.frontend)) ?? []
        }
        for entry in pending where !entry.key.hasSuffix("/+") {
            base.set(entry.value, at: entry.key.hasSuffix("/=") ? String(entry.key.dropLast(2)) : entry.key)
        }
        return base
    }
}
