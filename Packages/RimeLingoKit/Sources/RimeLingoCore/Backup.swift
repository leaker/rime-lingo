public import Foundation

/// Local backup and restore of everything the user made: settings layers, feature
/// switches, snippets and phrase tables, vocabulary subscriptions, their own schemas,
/// dictionaries and Lua, the learned frequencies (as RIME sync snapshots) and, if asked,
/// input statistics. One `.rimelingobackup` file (a zip with a manifest and SHA-256 per file);
/// nothing leaves the Mac. Left out: what RimeLingo rebuilds or ships (build output, the
/// bundled rime-ice dictionaries, the grammar model, caches) and the API key.
public struct BackupManager: Sendable {
    public static let fileExtension = "rimelingobackup"
    public static let format = "rimelingo-backup"

    public struct Manifest: Sendable, Codable, Equatable {
        public var format: String
        public var version: Int
        public var created: Date
        public var appVersion: String?
        public var includesStats: Bool
        /// Relative path inside the archive (`rime/…` or `stats/…`) → SHA-256.
        public var files: [String: String]
        /// Version 2 records whole-layer replacement even when a layer has no files.
        /// Absent in version 1, whose missing layers must remain untouched.
        public var directories: [String]?

        public var settingsCount: Int { files.keys.filter { $0.hasPrefix("rime/rimelingo/") }.count }
        public var phraseCount: Int { files.keys.filter { $0.hasPrefix("rime/") && $0.hasSuffix(".txt") && $0.contains("custom_phrase") }.count }
        public var frequencyCount: Int { files.keys.filter { $0.hasSuffix(".userdb.txt") }.count }
        public var statsCount: Int { files.keys.filter { $0.hasPrefix("stats/") }.count }
    }

    public enum BackupError: Error, CustomStringConvertible {
        case notABackup
        case damaged(String)
        case archiveFailed(String)
        case unsafePath(String)
        case resourceLimit
        case tooMuchToBackUp
        case newerVersion
        case rollbackFailed(String)

        public var description: String {
            switch self {
            case .notABackup: "这不是灵译输入法的备份文件"
            case let .damaged(file): "备份文件已损坏（\(file) 校验不一致），未做任何改动"
            case let .archiveFailed(detail): "压缩或解压失败：\(detail)"
            case let .unsafePath(path): "备份包含不安全的文件或恢复路径：\(path)"
            case .resourceLimit: "备份超过限制（最多 20000 个成员、展开后最多 512 MB）"
            case .tooMuchToBackUp: "要备份的内容超过上限（最多 20000 个文件和文件夹、合计 512 MB），没有生成备份"
            case .newerVersion: "这份备份来自更新的版本，请先更新灵译输入法再恢复"
            case let .rollbackFailed(path): "恢复失败且未能完全回滚，恢复前的文件保留在：\(path)"
            }
        }
    }

    public let paths: RimeLingoPaths
    public let statsDirectory: URL
    /// Where safety copies made before a restore go.
    public let safetyDirectory: URL
    /// What `open` accepts, checked when a backup is written as well. Lowered in tests.
    var memberLimit = maximumMembers
    var byteLimit = maximumExpandedBytes
    /// Packs the staged files. Injected in tests.
    var pack: @Sendable ([String]) throws -> Void = { try BackupManager.ditto($0) }

    public init(paths: RimeLingoPaths, statsDirectory: URL = UsageStatsStore.defaultDirectory, safetyDirectory: URL? = nil) {
        self.paths = paths
        self.statsDirectory = statsDirectory
        self.safetyDirectory = safetyDirectory ?? paths.userDataDir.deletingLastPathComponent().appendingPathComponent("Backups")
    }

    // MARK: - What is included

    /// Directories under `rimelingo/` that are the user's own state.
    static let rimelingoEntries = ["generated", "imported", "subscriptions", "packages",
                              "features.json", "snippets.json", "subscriptions.json", "app-recommendations.json"]
    /// Root directories RimeLingo ships or rebuilds (never backed up).
    static let excludedRootDirectories: Set<String> = ["rimelingo", "build", "sync", "trash", "cn_dicts", "en_dicts"]
    static let maximumMembers = 20_000
    static let maximumExpandedBytes: UInt64 = 512 * 1024 * 1024
    static let replacementDirectories = ["rime/rimelingo/generated", "rime/rimelingo/imported", "rime/rimelingo/subscriptions"]

    /// Files to back up, as (path inside the archive, source file).
    public func plan(includeStats: Bool) -> [(String, URL)] {
        let fm = FileManager.default
        var result: [(String, URL)] = []
        func addTree(_ source: URL, as prefix: String) {
            let type = (try? fm.attributesOfItem(atPath: source.path))?[.type] as? FileAttributeType
            if type == .typeRegular { result.append((prefix, source)); return }
            guard type == .typeDirectory else { return } // Never follow links into other workspaces.
            let items = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where !item.lastPathComponent.hasPrefix(".") {
                addTree(item, as: prefix + "/" + item.lastPathComponent)
            }
        }
        if (try? fm.attributesOfItem(atPath: paths.rimelingoDir.path))?[.type] as? FileAttributeType == .typeDirectory {
            for entry in Self.rimelingoEntries { addTree(paths.rimelingoDir.appendingPathComponent(entry), as: "rime/rimelingo/" + entry) }
        }

        // The user's own RIME files at the top level: phrase tables, schemas, dictionaries,
        // Lua and OpenCC folders, extra dictionary folders. Composed `*.custom.yaml`
        // files are left out (RimeLingo regenerates them from the layers above).
        let root = (try? fm.contentsOfDirectory(at: paths.userDataDir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for item in root.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            guard !name.hasPrefix("."), !Self.excludedRootDirectories.contains(name) else { continue }
            let type = (try? fm.attributesOfItem(atPath: item.path))?[.type] as? FileAttributeType
            if type == .typeDirectory {
                guard !name.hasSuffix(".userdb") else { continue } // live LevelDB: snapshots below instead
                addTree(item, as: "rime/" + name)
            } else if type == .typeRegular && Self.isRootFile(name) {
                result.append(("rime/" + name, item))
            }
        }

        // Learned frequencies: the RIME sync snapshots (`*.userdb.txt`) of every device, from
        // the folder syncing writes to.
        let sync = customSyncDirectory?.resolvingSymlinksInPath() ?? paths.userDataDir.appendingPathComponent("sync")
        let syncType = (try? fm.attributesOfItem(atPath: sync.path))?[.type] as? FileAttributeType
        for device in syncType == .typeDirectory ? ((try? fm.contentsOfDirectory(at: sync, includingPropertiesForKeys: nil)) ?? []) : [] {
            guard (try? fm.attributesOfItem(atPath: device.path))?[.type] as? FileAttributeType == .typeDirectory else { continue }
            for file in (try? fm.contentsOfDirectory(at: device, includingPropertiesForKeys: nil)) ?? [] where file.lastPathComponent.hasSuffix(".userdb.txt") {
                guard (try? fm.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType == .typeRegular else { continue }
                result.append(("rime/sync/\(device.lastPathComponent)/\(file.lastPathComponent)", file))
            }
        }
        if includeStats { addTree(statsDirectory, as: "stats") }
        return result.filter { Self.isAllowedFile($0.0) }
    }

    /// The sync folder the user chose (`installation.yaml` `sync_dir`); nil for the default one.
    private var customSyncDirectory: URL? {
        guard let path = SettingsStore(paths: paths).syncDir, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Where restored snapshots go, and whose they are. Read from `installation.yaml` once,
    /// before a restore writes anything: what a backup brings must not be able to move it.
    struct SyncTarget {
        /// The folder syncing reads, so that a restored snapshot is merged.
        let directory: URL
        /// A chosen folder is shared with other Macs.
        let shared: Bool
        let installationID: String?
    }

    /// The chosen sync folder, or the default one when it is not there (e.g. a drive not
    /// plugged in).
    var syncTarget: SyncTarget {
        let id = SettingsStore(paths: paths).installationInfo()["installation_id"]?.stringValue
        var isDirectory: ObjCBool = false // follows a link: the user may have chosen one
        if let custom = customSyncDirectory, FileManager.default.fileExists(atPath: custom.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return SyncTarget(directory: custom, shared: true, installationID: id)
        }
        return SyncTarget(directory: paths.userDataDir.appendingPathComponent("sync"), shared: customSyncDirectory != nil,
                          installationID: id)
    }

    /// The trusted folder a restored file belongs in.
    private func restoreRoot(_ relative: String, sync: SyncTarget) -> URL {
        if relative.hasPrefix("stats/") { return statsDirectory }
        return relative.hasPrefix("rime/sync/") ? sync.directory : paths.userDataDir
    }

    /// A chosen sync folder is shared with other Macs: a newer snapshot of one of them is not
    /// put back to the backup's. This Mac's own is, and syncing writes it anew after the merge.
    private func keepsNewerSnapshot(_ relative: String, at target: URL, than source: URL, sync: SyncTarget) -> Bool {
        let parts = relative.split(separator: "/").map(String.init)
        guard parts.count == 4, parts[1] == "sync", sync.shared, parts[2] != sync.installationID else { return false }
        func modified(_ url: URL) -> Date? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
        guard let kept = modified(target), let restored = modified(source) else { return false }
        return kept > restored
    }

    // MARK: - Backup

    /// Writes a backup to `destination` (overwriting it). Returns its manifest.
    @discardableResult
    public func create(at destination: URL, includeStats: Bool, appVersion: String? = nil, now: Date = Date()) throws -> Manifest {
        try create(at: destination, includeStats: includeStats, appVersion: appVersion, now: now, limited: true)
    }

    /// `limited`: refuse what `open` would refuse. The safety copy before a restore is written
    /// whatever its size: it can still be unpacked by hand.
    private func create(at destination: URL, includeStats: Bool, appVersion: String?, now: Date, limited: Bool) throws -> Manifest {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("rimelingo-backup-\(UUID().uuidString)")
        let content = staging.appendingPathComponent("RimeLingo Backup")
        defer { try? fm.removeItem(at: staging) }
        var files: [String: String] = [:]
        for (relative, source) in plan(includeStats: includeStats) {
            let target = content.appendingPathComponent(relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: target)
            files[relative] = try PackageManager.sha256(of: target)
        }
        let manifest = Manifest(format: Self.format, version: 2, created: now, appVersion: appVersion,
                                includesStats: includeStats, files: files, directories: Self.replacementDirectories)
        for directory in Self.replacementDirectories {
            try fm.createDirectory(at: content.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        try Self.encoder.encode(manifest).write(to: content.appendingPathComponent("manifest.json"))
        if limited {
            do { try Self.validateTree(staging, maximumMembers: memberLimit, maximumBytes: byteLimit) }
            catch BackupError.resourceLimit { throw BackupError.tooMuchToBackUp }
        }
        // Beside the destination, so that an older backup there is replaced only by a whole one.
        let partial = destination.deletingLastPathComponent().appendingPathComponent(".rimelingo-backup-\(UUID().uuidString).partial")
        defer { try? fm.removeItem(at: partial) }
        try pack(["-c", "-k", "--sequesterRsrc", "--keepParent", content.path, partial.path])
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: partial)
        } else {
            try fm.moveItem(at: partial, to: destination)
        }
        return manifest
    }

    // MARK: - Restore

    /// A backup unpacked and verified, ready to restore.
    public struct Opened: Sendable {
        public let manifest: Manifest
        let content: URL
        let staging: URL
    }

    /// Unpacks and verifies a backup without touching the current configuration.
    public func open(_ archive: URL) throws -> Opened {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("rimelingo-restore-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try Self.ditto(["-x", "-k", archive.path, staging.path])
            try Self.validateTree(staging)
            let content = staging.appendingPathComponent("RimeLingo Backup")
            struct Header: Decodable { var format: String; var version: Int }
            let data = try? Data(contentsOf: content.appendingPathComponent("manifest.json"))
            // Read by itself: a later version may describe its files differently.
            if let data, let header = try? Self.decoder.decode(Header.self, from: data), header.format == Self.format,
               header.version > 2 {
                throw BackupError.newerVersion
            }
            guard let data,
                  let manifest = try? Self.decoder.decode(Manifest.self, from: data), manifest.format == Self.format,
                  (1...2).contains(manifest.version) else {
                throw BackupError.notABackup
            }
            if manifest.version >= 2 {
                guard let directories = manifest.directories,
                      directories.count == Self.replacementDirectories.count,
                      Set(directories) == Set(Self.replacementDirectories) else { throw BackupError.notABackup }
                for directory in directories {
                    guard (try? fm.attributesOfItem(atPath: content.appendingPathComponent(directory).path))?[.type] as? FileAttributeType == .typeDirectory
                    else { throw BackupError.unsafePath(directory) }
                }
            }
            for (relative, digest) in manifest.files {
                guard Self.isAllowedFile(relative),
                      (try? fm.attributesOfItem(atPath: content.appendingPathComponent(relative).path))?[.type] as? FileAttributeType == .typeRegular
                else { throw BackupError.unsafePath(relative) }
                guard (try? PackageManager.sha256(of: content.appendingPathComponent(relative))) == digest else { throw BackupError.damaged(relative) }
            }
            return Opened(manifest: manifest, content: content, staging: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// The files restoring `opened` would add rather than replace. Going back afterwards takes
    /// them away again: the safety copy cannot name what was not there.
    public func additions(of opened: Opened) -> [String] {
        let sync = syncTarget
        return opened.manifest.files.keys.filter { relative in
            guard let target = try? restoreTarget(relative, sync: sync) else { return false }
            return !FileManager.default.fileExists(atPath: target.path)
        }.sorted()
    }

    /// Restores an opened backup. The current state is saved first to `safetyDirectory`
    /// (returned), so a restore can itself be undone. `removing`: files to take away unless the
    /// backup has them, see `additions`.
    @discardableResult
    public func restore(_ opened: Opened, removing: [String] = [], now: Date = Date()) throws -> URL {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: opened.staging) }
        try Self.validateTree(opened.staging)
        let sync = syncTarget
        // Check every destination before making even the safety copy or deleting a layer.
        let targets = try opened.manifest.files.keys.sorted().map { relative in
            (relative, try restoreTarget(relative, sync: sync))
        }
        let removed = try removing.filter { opened.manifest.files[$0] == nil }.map { relative in
            (relative, try restoreTarget(relative, sync: sync))
        }
        let directories = Self.replacementDirectories.filter { directory in
            opened.manifest.version >= 2 || opened.manifest.files.keys.contains { $0.hasPrefix(directory + "/") }
        }
        let layers = directories.map { paths.userDataDir.appendingPathComponent(String($0.dropFirst("rime/".count))) }
        for layer in layers {
            try validateTarget(layer, inside: paths.userDataDir)
        }
        try fm.createDirectory(at: safetyDirectory, withIntermediateDirectories: true)
        let stamp = Self.stamp(now)
        let safety = safetyDirectory.appendingPathComponent("恢复前自动备份 \(stamp).\(Self.fileExtension)")
        _ = try create(at: safety, includeStats: opened.manifest.includesStats, appVersion: nil, now: now, limited: false)

        // Keep the public safety archive above. A move journal additionally preserves
        // exact replaced items (including hidden files, empty folders and metadata),
        // and records absent targets so rollback removes newly introduced files too.
        let rollback = safetyDirectory.appendingPathComponent(".restore-\(UUID().uuidString)")
        try fm.createDirectory(at: rollback, withIntermediateDirectories: true)
        var keepRollback = false
        defer { if !keepRollback { try? fm.removeItem(at: rollback) } }
        var originals: [(target: URL, root: URL, saved: URL?)] = []
        var createdParents: [URL] = []
        func preserve(_ target: URL, inside root: URL) throws {
            try validateTarget(target, inside: root)
            var saved: URL?
            if fm.fileExists(atPath: target.path) {
                let copy = rollback.appendingPathComponent(String(originals.count))
                try fm.moveItem(at: target, to: copy)
                saved = copy
            }
            originals.append((target, root, saved))
        }
        func createParents(of target: URL) throws {
            var missing: [URL] = []
            var parent = target.deletingLastPathComponent()
            while !fm.fileExists(atPath: parent.path) {
                missing.append(parent)
                parent.deleteLastPathComponent()
            }
            for directory in missing.reversed() {
                try fm.createDirectory(at: directory, withIntermediateDirectories: false)
                // Contents of a replaced layer are already covered by its journal entry.
                if !layers.contains(where: { directory.path == $0.path || directory.path.hasPrefix($0.path + "/") }) {
                    createdParents.append(directory)
                }
            }
        }
        do {
            for layer in layers {
                try preserve(layer, inside: paths.userDataDir)
                try createParents(of: layer)
                try fm.createDirectory(at: layer, withIntermediateDirectories: false)
            }
            for (relative, target) in removed where !directories.contains(where: { relative.hasPrefix($0 + "/") }) {
                try preserve(target, inside: restoreRoot(relative, sync: sync))
            }
            for (relative, target) in targets {
                _ = try restoreTarget(relative, sync: sync)
                let source = opened.content.appendingPathComponent(relative)
                if keepsNewerSnapshot(relative, at: target, than: source, sync: sync) { continue }
                if !directories.contains(where: { relative.hasPrefix($0 + "/") }) {
                    try preserve(target, inside: restoreRoot(relative, sync: sync))
                }
                try createParents(of: target)
                try fm.copyItem(at: source, to: target)
            }
        } catch {
            for original in originals.reversed() {
                do {
                    try validateTarget(original.target, inside: original.root)
                    if fm.fileExists(atPath: original.target.path) { try fm.removeItem(at: original.target) }
                    if let saved = original.saved { try fm.moveItem(at: saved, to: original.target) }
                } catch { keepRollback = true }
            }
            for directory in createdParents.reversed() {
                do {
                    if try fm.contentsOfDirectory(atPath: directory.path).isEmpty { try fm.removeItem(at: directory) }
                } catch { keepRollback = true }
            }
            if keepRollback { throw BackupError.rollbackFailed(rollback.path) }
            throw error
        }
        return safety
    }

    /// Discards an opened backup without restoring it.
    public func close(_ opened: Opened) { try? FileManager.default.removeItem(at: opened.staging) }

    public static func suggestedName(now: Date = Date()) -> String { "灵译输入法备份 \(stamp(now)).\(fileExtension)" }

    // MARK: - Helpers

    /// The name as the volume compares it: the usual one takes `Sync`, `SYNC` and `ſync` for
    /// `sync`. Every rule below that names a file or folder is checked against this.
    static func volumeName(_ name: String) -> String { name.folding(options: .caseInsensitive, locale: nil) }

    /// Files RIME keeps per installation, and the ones RimeLingo composes.
    static func isPerInstallationFile(_ name: String) -> Bool {
        let name = volumeName(name)
        return name.hasSuffix(".custom.yaml") || ["installation.yaml", "user.yaml"].contains(name)
    }

    static func isRootFile(_ name: String) -> Bool {
        // Plain configs (`pinyin.yaml`, `symbols.yaml`) and the preset vocabulary are what
        // schemas include; composed `*.custom.yaml` and per-installation files are not kept.
        // Packs of RimeLingo's own names are written again before every deploy.
        guard !isPerInstallationFile(name), !BuiltInWords.isPackFile(name) else { return false }
        let name = volumeName(name)
        return name.hasSuffix(".yaml") || name.hasSuffix(".lua")
            || name.hasSuffix(".txt") && (name.contains("custom_phrase") || name.hasPrefix("essay"))
    }

    static func isAllowedFile(_ relative: String) -> Bool {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, !parts.contains(where: {
            let name = volumeName($0)
            return name.isEmpty || name.hasPrefix(".") || name.contains("\\") || name.contains("\0")
                || name == "build" || name.hasSuffix(".userdb") || name == "lock" || name.hasSuffix(".lock")
        }) else { return false }
        if parts[0] == "stats" { return true }
        guard parts[0] == "rime" else { return false }
        // The folders with rules of their own are taken in their exact spelling only: another
        // one (`Sync`, `RimeLingo`) is the same folder on the volume, and would skip the rule.
        let folder = volumeName(parts[1])
        if folder == "rimelingo" {
            guard parts[1] == folder, parts.count >= 3, rimelingoEntries.contains(parts[2]) else { return false }
            return ["generated", "imported", "subscriptions", "packages"].contains(parts[2]) ? parts.count >= 4 : parts.count == 3
        }
        if folder == "sync" { return parts[1] == folder && parts.count == 4 && parts[3].hasSuffix(".userdb.txt") }
        guard !excludedRootDirectories.contains(folder) else { return false }
        // Nor a folder where a per-installation file belongs.
        return parts.count > 2 ? !isPerInstallationFile(parts[1]) : isRootFile(parts[1])
    }

    /// Inspect all extracted members, including ones omitted from the manifest, without
    /// following symlinks. Count directories too; only directories and regular files exist
    /// in a backup, and only regular files may be restored.
    static func validateTree(_ root: URL, maximumMembers: Int = maximumMembers,
                             maximumBytes: UInt64 = maximumExpandedBytes) throws {
        let fm = FileManager.default
        guard try fm.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw BackupError.unsafePath(root.lastPathComponent)
        }
        var pending = [root]
        var members = 0
        var bytes: UInt64 = 0
        while let directory = pending.popLast() {
            for item in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                members += 1
                guard members <= maximumMembers else { throw BackupError.resourceLimit }
                let attributes = try fm.attributesOfItem(atPath: item.path)
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory: pending.append(item)
                case .typeRegular:
                    let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
                    guard size <= maximumBytes - bytes else { throw BackupError.resourceLimit }
                    bytes += size
                default: throw BackupError.unsafePath(item.lastPathComponent)
                }
            }
        }
    }

    func restoreTarget(_ relative: String, sync: SyncTarget) throws -> URL {
        guard Self.isAllowedFile(relative) else { throw BackupError.unsafePath(relative) }
        let root = restoreRoot(relative, sync: sync)
        // The archive names them `stats/…`, `rime/sync/…` and `rime/…`; each root has its own.
        let prefix = relative.hasPrefix("stats/") ? "stats/" : relative.hasPrefix("rime/sync/") ? "rime/sync/" : "rime/"
        let target = root.appendingPathComponent(String(relative.dropFirst(prefix.count)))
        try validateTarget(target, inside: root)
        return target
    }

    func validateTarget(_ target: URL, inside root: URL) throws {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        let parent = target.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        guard parent == base || parent.hasPrefix(base + "/") else { throw BackupError.unsafePath(target.path) }
        // Also reject in-workspace aliases (e.g. a link to build/ or a live userdb),
        // dangling links and linked leaves. No path component below the trusted root
        // should redirect a write, deletion or safety snapshot.
        var component = target.standardizedFileURL
        let lexicalRoot = root.standardizedFileURL.path
        guard component.path.hasPrefix(lexicalRoot + "/") else { throw BackupError.unsafePath(target.path) }
        while component.path != lexicalRoot {
            if (try? FileManager.default.attributesOfItem(atPath: component.path))?[.type] as? FileAttributeType == .typeSymbolicLink {
                throw BackupError.unsafePath(target.path)
            }
            component.deleteLastPathComponent()
        }
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: date)
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Zip and unzip with the system's `ditto` (keeps Chinese file names, no dependency).
    static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let error = Pipe()
        process.standardError = error
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw BackupError.archiveFailed(String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
    }
}

/// The line shown after a backup: what it holds, and whether the word frequencies are current.
public struct BackupResultLine: Equatable, Sendable {
    public let text: String
    public let isWarning: Bool

    /// - `refreshed`: the sync that writes the frequency snapshots succeeded just before.
    /// - `lastSync`: when this Mac last wrote them, already formatted.
    public init(fileName: String, manifest: BackupManager.Manifest, refreshed: Bool, lastSync: String?) {
        let head = "已备份到「\(fileName)」（\(manifest.files.count) 个文件）"
        let hasFrequencies = manifest.frequencyCount > 0
        isWarning = !refreshed
        text = switch (refreshed, hasFrequencies) {
        case (true, true): head + "，含最新词频"
        case (true, false): head + "。还没有学到词频"
        case (false, true): head + "。词频是上次同步时的" + (lastSync.map { "（\($0)）" } ?? "") + "，这次没能更新"
        case (false, false): head + "。里面没有词频：这次同步没有成功"
        }
    }
}
