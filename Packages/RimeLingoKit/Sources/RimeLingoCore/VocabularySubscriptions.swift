import CryptoKit
public import Foundation

/// One vocabulary entry: text + space-separated full pinyin (or a Latin code).
public struct VocabularyEntry: Sendable, Hashable {
    public var text: String
    public var pinyin: String
    public var weight: Int

    public init(text: String, pinyin: String, weight: Int = 50) {
        self.text = text
        self.pinyin = pinyin
        self.weight = weight
    }
}

public enum VocabularyParser {
    public static let maxWordLength = 32

    /// Parses a Rime `dict.yaml`, a `text<TAB>code[<TAB>weight]` table, or a plain word
    /// list (pinyin computed locally). Declared dictionary columns override the TSV order;
    /// malformed headers return no entries rather than guessing column roles.
    public static func parse(_ content: String) -> [VocabularyEntry] { read(content).entries }

    /// `parse`, with how many words were left out for being over `maxWordLength` characters.
    public static func read(_ content: String) -> (entries: [VocabularyEntry], tooLong: Int) {
        let content = content.hasPrefix("\u{feff}") ? String(content.dropFirst()) : content
        guard let (lines, declaredColumns) = splitHeader(content.components(separatedBy: .newlines)) else { return ([], 0) }
        var tooLong = 0
        let textIndex = declaredColumns?.firstIndex(of: "text") ?? 0
        let codeIndex = declaredColumns == nil ? 1 : declaredColumns?.firstIndex(of: "code")
        let weightIndex = declaredColumns?.firstIndex(of: "weight")
        var seen: [String: Int] = [:]
        var entries: [VocabularyEntry] = []
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            // Split before trimming so empty fields do not shift the following columns.
            let columns = raw.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            func field(_ index: Int?) -> String {
                guard let index, columns.indices.contains(index) else { return "" }
                return columns[index]
            }
            let text = field(textIndex)
            guard !text.isEmpty else { continue }
            guard text.count <= maxWordLength else {
                tooLong += 1
                continue
            }
            var code = field(codeIndex)
            // Undeclared tables accept `text weight`, `text code weight` and `text code tag weight` (rimelingo_tech).
            let weight = if declaredColumns != nil {
                Int(field(weightIndex)) ?? 50
            } else if columns.count == 2 {
                Int(code) ?? 50
            } else {
                columns.dropFirst(2).lazy.compactMap { Int($0) }.first ?? 50
            }
            if code.isEmpty || (declaredColumns == nil && Int(code) != nil) { code = pinyin(for: text) ?? "" }
            code = code.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
            guard !code.isEmpty else { continue }
            let key = "\(text)\t\(code)"
            if let index = seen[key] {
                entries[index].weight = max(entries[index].weight, weight)
            } else {
                seen[key] = entries.count
                entries.append(VocabularyEntry(text: text, pinyin: code, weight: weight))
            }
        }
        return (entries, tooLong)
    }

    private static func splitHeader(_ lines: [String]) -> (ArraySlice<String>, [String]?)? {
        guard let end = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "..." }),
              lines.prefix(end).contains(where: { $0.hasPrefix("name:") || $0 == "---" }) else {
            let first = lines.lazy.map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty && !$0.hasPrefix("#") }
            // A truncated header is not a list of words to auto-annotate.
            if first == "---" || first?.hasPrefix("name:") == true { return nil }
            return (lines[...], nil)
        }
        let headerLines = lines.prefix(end)
        // Parse only the small YAML header, never the vocabulary body.
        guard headerLines.reduce(0, { $0 + $1.utf8.count + 1 }) <= 64 * 1024,
              let header = try? ConfigValue.parse(yaml: headerLines.joined(separator: "\n")),
              let fields = header.entries,
              fields.filter({ $0.key == "columns" }).count <= 1 else { return nil }
        var columns: [String]?
        if let value = header["columns"] {
            guard let values = value.listValue else { return nil }
            var names: [String] = []
            for value in values {
                guard case let .string(name) = value, !name.isEmpty else { return nil }
                names.append(name)
            }
            guard names.contains("text"), Set(names).count == names.count else { return nil }
            columns = names
        }
        return (lines[(end + 1)...], columns)
    }

    /// Space-separated toneless pinyin for Chinese text; lowercase alphanumerics for Latin.
    public static func pinyin(for text: String) -> String? {
        let hasHan = text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        if !hasHan {
            let code = text.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            return code.isEmpty ? nil : code
        }
        guard let toned = text.applyingTransform(.mandarinToLatin, reverse: false) else { return nil }
        let marked = toned.lowercased().replacingOccurrences(of: #"[üǖǘǚǜ]"#, with: "v", options: .regularExpression)
        guard let plain = marked.applyingTransform(.stripDiacritics, reverse: false) else { return nil }
        let syllables = plain.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return syllables.isEmpty ? nil : syllables.joined(separator: " ")
    }
}

/// A user-provided online vocabulary (e.g. a raw GitHub text file).
public struct VocabularySubscription: Sendable, Codable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var url: URL
    public var addedAt: Date
    public var lastChecked: Date?
    /// When the remote file itself last changed (GitHub commit date or Last-Modified).
    public var remoteUpdated: Date?
    public var etag: String?
    public var entryCount: Int = 0
    /// Words of the file left out for being too long (absent in older files).
    public var tooLongCount: Int?
    public var newEntries: Int = 0
    public var recentWords: [String] = []
    public var lastError: String?
    /// How often the automatic check may download it (absent in older files = daily).
    public var interval: UpdateInterval?

    public enum UpdateInterval: String, Sendable, Codable, CaseIterable, Hashable {
        case daily, weekly, manual

        public var seconds: TimeInterval? {
            switch self {
            case .daily: 24 * 3600
            case .weekly: 7 * 24 * 3600
            case .manual: nil
            }
        }

        public var title: String {
            switch self {
            case .daily: "每天"
            case .weekly: "每周"
            case .manual: "仅手动"
            }
        }
    }

    public var updateInterval: UpdateInterval { interval ?? .daily }
}

public enum SubscriptionError: Error, CustomStringConvertible {
    case invalidURL
    case tooLarge
    case empty
    case http(Int)
    case limitReached(Int)
    case unreadableList
    case webPage

    public var description: String {
        switch self {
        case .invalidURL: "请输入 http(s) 开头的词库地址"
        case .tooLarge: "词库文件超过 20 MB 上限"
        case .empty: "没有解析到词条（支持 RIME dict.yaml、词条<Tab>编码 或 每行一个词）"
        case let .http(code): "下载失败（HTTP \(code)）"
        case let .limitReached(limit): "最多订阅 \(limit) 个词库，请先移除不再使用的订阅"
        case .unreadableList: "读不了 subscriptions.json，为免覆盖原来的内容，词库订阅暂时不能修改"
        case .webPage: "这个地址打开的是网页，不是词库文件。请换成文件本身的链接（在 GitHub 上是点「Raw」后的地址）"
        }
    }
}

/// Downloads subscriptions, merges them with the bundled rimelingo_tech vocabulary and writes
/// one text table per input layout (full pinyin and each double pinyin layout) mounted into every enabled schema.
public struct SubscriptionManager: Sendable {
    public static let automaticInterval: TimeInterval = 12 * 3600
    public static let maxBytes = 20 << 20
    public static let maxSubscriptions = 32
    public static let maxBatchSize = 32
    /// One download and at most one commit-date request per selected feed.
    public static let maxRequestsPerRefresh = maxBatchSize * 2
    public static let tableName = "rimelingo_online"

    public enum RefreshMode: Sendable, Equatable {
        case due, manual
    }

    public struct RefreshResult: Sendable {
        /// IDs attempted in this batch, including downloads that failed.
        public var checkedIDs: [String] = []
        /// IDs whose cached bytes actually changed, independent of entry counts/badges.
        public var changedIDs: [String] = []
        public var deferredCount: Int = 0
        /// IDs whose server gave no answer at all; they stay due.
        public var unreachedIDs: [String] = []
        /// Download/validation or persistence errors for individual subscriptions.
        public var errors: [String: String] = [:]
        public var changed: Bool { !changedIDs.isEmpty }

        /// What a check asked for by the user came to, in one sentence, with the feeds' names.
        public func summary(of subscriptions: [VocabularySubscription]) -> String {
            func names(_ ids: [String], _ detail: (String) -> String = { _ in "" }) -> String {
                ids.prefix(3).map { id in (subscriptions.first { $0.id == id }?.name ?? id) + detail(id) }
                    .joined(separator: "、") + (ids.count > 3 ? " 等" : "")
            }
            let failed = checkedIDs.filter { errors[$0] != nil && !unreachedIDs.contains($0) }
            let checked = checkedIDs.count - failed.count - unreachedIDs.count
            var problems: [String] = []
            if !unreachedIDs.isEmpty { problems.append("\(unreachedIDs.count) 个没连上：\(names(unreachedIDs))") }
            if !failed.isEmpty { problems.append("\(failed.count) 个出错：\(names(failed) { "（\(errors[$0] ?? "")）" })") }
            var parts: [String] = []
            if checked > 0 { parts.append("\(checked) 个已检查" + (changed ? "（\(changedIDs.count) 个内容更新）" : "")) }
            if !problems.isEmpty { parts.append(problems.joined(separator: "；")) }
            if deferredCount > 0 { parts.append("另有 \(deferredCount) 个将在下次检查") }
            return parts.isEmpty ? "没有需要检查的词库。" : parts.joined(separator: "，") + "。"
        }
    }

    public struct Response: Sendable {
        public var data: Data?          // nil when not modified
        public var etag: String?
        public var lastModified: Date?
        public var status: Int
        public var contentType: String?
    }

    /// Per-call outcome; historical newEntries remains display metadata on the item.
    @dynamicMemberLookup
    public struct UpdateResult: Sendable {
        public let item: VocabularySubscription
        public let contentChanged: Bool
        /// The server gave no answer: nothing was checked.
        public var unreached = false

        /// Preserve item field reads for existing CLI/settings callers.
        public subscript<Value>(dynamicMember keyPath: KeyPath<VocabularySubscription, Value>) -> Value {
            item[keyPath: keyPath]
        }
    }

    public let paths: RimeLingoPaths
    /// (url, etag) → response. Injected in tests.
    public var fetch: @Sendable (URL, String?) async throws -> Response
    /// Optional GitHub metadata request, kept separate for bounded, offline tests.
    public var fetchCommitDate: @Sendable (URL) async throws -> Date?

    public init(paths: RimeLingoPaths, fetch: (@Sendable (URL, String?) async throws -> Response)? = nil) {
        self.paths = paths
        self.fetch = fetch ?? Self.liveFetch
        self.fetchCommitDate = { try await Self.githubCommitDate(for: $0) }
    }

    var listURL: URL { paths.rimelingoDir.appendingPathComponent("subscriptions.json") }
    func cacheURL(_ id: String) -> URL { paths.rimelingoDir.appendingPathComponent("subscriptions/\(id).txt") }

    /// The subscriptions; none when the list cannot be read, for showing and building tables.
    public func subscriptions() -> [VocabularySubscription] {
        (try? readSubscriptions()) ?? []
    }

    /// The subscriptions; none when there is no list. Throws when the list is there and cannot
    /// be read, so that nothing saves a shorter one over it.
    public func readSubscriptions() throws -> [VocabularySubscription] {
        guard FileManager.default.fileExists(atPath: listURL.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([VocabularySubscription].self, from: Data(contentsOf: listURL))
        } catch {
            throw SubscriptionError.unreadableList
        }
    }

    func save(_ list: [VocabularySubscription]) throws {
        _ = try readSubscriptions()
        try FileManager.default.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(list).write(to: listURL, options: .atomic)
    }

    /// Serialize subscription metadata/cache commits across the IME and settings processes.
    /// This separate lock is never held over a network await or a workspace deploy.
    private func withSubscriptionLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: paths.rimelingoDir, withIntermediateDirectories: true)
        let fd = open(paths.rimelingoDir.appendingPathComponent(".subscriptions.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    /// github.com/<o>/<r>/blob/<ref>/<path> → raw.githubusercontent.com/<o>/<r>/<ref>/<path>
    public static func normalize(_ string: String) -> URL? {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("https://github.com/"), text.contains("/blob/") {
            text = text.replacingOccurrences(of: "https://github.com/", with: "https://raw.githubusercontent.com/")
                .replacingOccurrences(of: "/blob/", with: "/")
        }
        guard let url = URL(string: text), ["http", "https", "file"].contains(url.scheme ?? "") else { return nil }
        return url
    }

    public struct Addition: Sendable {
        public var item: VocabularySubscription
        /// The address was subscribed to already; it has been checked again.
        public var alreadySubscribed: Bool
        public var contentChanged: Bool
    }

    @discardableResult
    public func add(url string: String, name: String?) async throws -> VocabularySubscription {
        try await subscribe(url: string, name: name, recheck: false).item
    }

    /// Subscribes to an address and downloads it. One subscribed to already is checked again
    /// with `recheck`, and left as it is without.
    public func subscribe(url string: String, name: String?, recheck: Bool = true) async throws -> Addition {
        guard let url = Self.normalize(string) else { throw SubscriptionError.invalidURL }
        let (subscription, inserted) = try withSubscriptionLock {
            var list = try readSubscriptions()
            if let existing = list.first(where: { $0.url == url }) { return (existing, false) }
            guard list.count < Self.maxSubscriptions else { throw SubscriptionError.limitReached(Self.maxSubscriptions) }
            let base = url.deletingPathExtension().lastPathComponent.lowercased().filter { $0.isLetter || $0.isNumber }
            var id = base.isEmpty ? "sub" : String(base.prefix(24))
            while list.contains(where: { $0.id == id }) { id += "x" }
            let subscription = VocabularySubscription(id: id, name: name?.isEmpty == false ? name! : url.lastPathComponent,
                                                      url: url, addedAt: Date())
            list.append(subscription)
            try save(list)
            return (subscription, true)
        }
        guard inserted || recheck else { return Addition(item: subscription, alreadySubscribed: true, contentChanged: false) }
        let result = try await update(id: subscription.id, force: true)
        return Addition(item: result?.item ?? subscription, alreadySubscribed: !inserted,
                        contentChanged: result?.contentChanged ?? false)
    }

    public func remove(id: String) throws {
        try withSubscriptionLock {
            try save(readSubscriptions().filter { $0.id != id })
            try? FileManager.default.removeItem(at: cacheURL(id))
        }
    }

    public func setInterval(id: String, _ interval: VocabularySubscription.UpdateInterval) throws {
        try withSubscriptionLock {
            var list = try readSubscriptions()
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            list[index].interval = interval
            try save(list)
        }
    }

    /// Updates one subscription. Without `force`, respects its update interval.
    /// contentChanged is true only after different cache bytes were successfully written.
    @discardableResult
    public func update(id: String, force: Bool = false, now: Date = Date()) async throws -> UpdateResult? {
        guard let requested = subscriptions().first(where: { $0.id == id }) else { return nil }
        if !force {
            guard let interval = requested.updateInterval.seconds else { return UpdateResult(item: requested, contentChanged: false) }
            if let last = requested.lastChecked, now.timeIntervalSince(last) < interval {
                return UpdateResult(item: requested, contentChanged: false)
            }
        }
        let cached = cacheURL(id)
        // A deleted cache cannot satisfy a conditional request's 304 response.
        let etag = FileManager.default.fileExists(atPath: cached.path) ? requested.etag : nil
        let fetched: Result<Response, any Error>
        var commitDate: Date?
        do {
            let response = try await fetch(requested.url, etag)
            guard (200..<300).contains(response.status) || response.status == 304 else { throw SubscriptionError.http(response.status) }
            if requested.url.host == "raw.githubusercontent.com" {
                commitDate = try? await fetchCommitDate(requested.url)
            }
            fetched = .success(response)
        } catch {
            fetched = .failure(error)
        }
        return try withSubscriptionLock {
            // No lock is held over either await. Re-read and commit under the shared
            // lock so removal, source edits and newer completed checks stay intact.
            var list = try readSubscriptions()
            guard let index = list.firstIndex(where: { $0.id == id }),
                  list[index].url == requested.url else { return nil }
            guard list[index].lastChecked == requested.lastChecked else {
                return UpdateResult(item: list[index], contentChanged: false)
            }
            var item = list[index]
            // Nothing was asked of the feed while the network was away: it is still due, and
            // the next pass tries again instead of a day or a week later. A server that cannot
            // be found is said as well: the network may be fine and the feed gone. So is
            // anything a check asked for by the user ran into.
            if case let .failure(error) = fetched, let reachability = Self.unreached(error) {
                if force || reachability == .server {
                    item.lastError = userText(error)
                    list[index] = item
                    try save(list)
                }
                return UpdateResult(item: item, contentChanged: false, unreached: true)
            }
            item.lastChecked = now
            var contentChanged = false
            do {
                let response = try fetched.get()
                let previousDigest = try? PackageManager.sha256(of: cached)
                if response.status == 304 {
                    guard previousDigest != nil,
                          let text = try? String(contentsOf: cached, encoding: .utf8),
                          !VocabularyParser.parse(text).isEmpty else { throw SubscriptionError.empty }
                    item.etag = response.etag ?? item.etag
                } else {
                    guard let data = response.data else { throw SubscriptionError.empty }
                    guard data.count <= Self.maxBytes else { throw SubscriptionError.tooLarge }
                    // Its source would read as a list of words.
                    guard !Self.isWebPage(data, contentType: response.contentType) else { throw SubscriptionError.webPage }
                    let digest = PackageManager.sha256(of: data)
                    let (entries, tooLong) = VocabularyParser.read(String(decoding: data, as: UTF8.self))
                    guard !entries.isEmpty else { throw SubscriptionError.empty }
                    if digest != previousDigest {
                        let previous = Set(VocabularyParser.parse((try? String(contentsOf: cached, encoding: .utf8)) ?? "").map(\.text))
                        let added = entries.map(\.text).filter { !previous.contains($0) }
                        try FileManager.default.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try data.write(to: cached, options: .atomic)
                        contentChanged = true
                        item.newEntries = previous.isEmpty ? 0 : added.count
                        item.recentWords = previous.isEmpty ? [] : Array(added.prefix(20))
                    }
                    item.entryCount = entries.count
                    item.tooLongCount = tooLong
                    item.etag = response.etag
                }
                item.remoteUpdated = commitDate ?? response.lastModified ?? item.remoteUpdated
                item.lastError = nil
            } catch {
                item.lastError = userText(error)
            }
            list[index] = item
            try save(list)
            return UpdateResult(item: item, contentChanged: contentChanged)
        }
    }

    /// Markup that opens like a page, or any markup the server calls a page. What the server
    /// calls it is not enough by itself: some send every file they do not know as `text/html`.
    static func isWebPage(_ data: Data, contentType: String?) -> Bool {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        var bytes = data[...]
        if bytes.starts(with: bom) { bytes = bytes.dropFirst(bom.count) }
        let head = String(decoding: bytes.drop { [0x20, 0x09, 0x0A, 0x0C, 0x0D].contains($0) }.prefix(9), as: UTF8.self).lowercased()
        if head.hasPrefix("<!doctype") || head.hasPrefix("<html") { return true }
        let type = contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
        return head.hasPrefix("<") && (type == "text/html" || type == "application/xhtml+xml")
    }

    private enum Unreached { case network, server }

    /// What was out of reach when the feed gave no answer at all; nil for any other error.
    private static func unreached(_ error: any Error) -> Unreached? {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost: .network
        case .dnsLookupFailed, .cannotFindHost, .cannotConnectToHost, .timedOut: .server
        default: nil
        }
    }

    /// Checks at most 32 feeds, oldest first. Existing longer lists are preserved and
    /// rotate through later batches. A failed download keeps the cached data.
    public func refresh(mode: RefreshMode, now: Date = Date()) async -> RefreshResult {
        let eligible = subscriptions().enumerated().filter { _, item in
            if mode == .manual { return true }
            guard let interval = item.updateInterval.seconds else { return false }
            return item.lastChecked.map { now.timeIntervalSince($0) >= interval } ?? true
        }.sorted { lhs, rhs in
            let left = lhs.element.lastChecked ?? .distantPast
            let right = rhs.element.lastChecked ?? .distantPast
            if left != right { return left < right }
            if lhs.element.addedAt != rhs.element.addedAt { return lhs.element.addedAt < rhs.element.addedAt }
            return lhs.offset < rhs.offset
        }
        let selected = eligible.prefix(Self.maxBatchSize).map(\.element)
        var result = RefreshResult()
        result.deferredCount = eligible.count - selected.count
        guard !selected.isEmpty else { return result }
        for item in selected {
            let before = try? PackageManager.sha256(of: cacheURL(item.id))
            do {
                if let after = try await update(id: item.id, force: mode == .manual, now: now) {
                    if after.unreached { result.unreachedIDs.append(item.id) }
                    if let error = after.lastError { result.errors[item.id] = error }
                }
            } catch {
                result.errors[item.id] = userText(error)
            }
            result.checkedIDs.append(item.id)
            let after = try? PackageManager.sha256(of: cacheURL(item.id))
            if before != after { result.changedIDs.append(item.id) }
        }
        return result
    }

    /// Compatibility wrapper for automatic callers.
    public func updateDue(now: Date = Date()) async -> Bool {
        await refresh(mode: .due, now: now).changed
    }

    // MARK: - Tables

    /// All vocabulary: bundled rimelingo_tech (SharedSupport/rimelingo/rimelingo_tech.tsv) + subscriptions.
    public func allEntries() -> [VocabularyEntry] {
        var entries: [VocabularyEntry] = []
        if let shipped = paths.sharedDataDir?.appendingPathComponent("rimelingo/rimelingo_tech.tsv"),
           let text = try? String(contentsOf: shipped, encoding: .utf8) {
            entries += VocabularyParser.parse(text)
        }
        for item in subscriptions() {
            if let text = try? String(contentsOf: cacheURL(item.id), encoding: .utf8) {
                entries += VocabularyParser.parse(text)
            }
        }
        return entries
    }

    public static func tableFileName(for layout: DoublePinyin?) -> String {
        layout.map { "\(tableName)_\($0.rawValue).txt" } ?? "\(tableName).txt"
    }

    /// Unknown or missing preferences retain the conservative default.
    static func subscriptionQuality(for priority: String?) -> Int {
        priority == "prefer" ? 6 : 1
    }

    private var subscriptionQuality: Int {
        let patch = try? ConfigLayers(paths: paths).composedPatch(.frontend)
        let priority = patch?.last { $0.key == "vocabulary/subscription_priority" }?.value.stringValue
        return Self.subscriptionQuality(for: priority)
    }

    /// Writes the per-layout tables and mounts them into `schemas` via the generated
    /// layer. Returns the number of entries written.
    @discardableResult
    public func rebuild(schemas: [String]) throws -> Int {
        // Same word from several sources: keep one row per (text, pinyin), highest weight.
        var seen: [String: Int] = [:]
        var entries: [VocabularyEntry] = []
        for entry in allEntries() {
            let key = entry.text + "\t" + entry.pinyin
            if let index = seen[key] {
                if entry.weight > entries[index].weight { entries[index] = entry }
            } else {
                seen[key] = entries.count
                entries.append(entry)
            }
        }
        let layouts = Self.layouts(of: schemas)
        // A layout no enabled scheme types with needs no table: an earlier one would only grow stale.
        for layout in DoublePinyin.allCases where !layouts.contains(layout) {
            try? FileManager.default.removeItem(at: paths.userDataDir.appendingPathComponent(Self.tableFileName(for: layout)))
        }
        for layout in layouts {
            var lines = [
                "# Rime table", "# coding: utf-8", "#@/db_name\t\(Self.tableFileName(for: layout))", "#@/db_type\ttabledb", "#",
                "# Generated by RimeLingo from bundled and subscribed vocabularies — do not edit.", "#", "# 此行之后不能写注释"
            ]
            for entry in entries {
                let isLatin = !entry.pinyin.contains(" ") && !entry.text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
                // The table is looked up by the keys as typed: one row for each spelling the scheme takes.
                let codes: [String] = if isLatin { [entry.pinyin] } else if let layout { layout.codes(forPinyin: entry.pinyin) } else { [entry.pinyin.replacingOccurrences(of: " ", with: "")] }
                for code in codes where !code.isEmpty { lines.append("\(entry.text)\t\(code)\t\(entry.weight)") }
            }
            try (lines.joined(separator: "\n") + "\n").write(
                to: paths.userDataDir.appendingPathComponent(Self.tableFileName(for: layout)), atomically: true, encoding: .utf8)
        }
        let layers = ConfigLayers(paths: paths)
        // Schemas whose codes are not pinyin (t9, shape-based, other double pinyin layouts)
        // cannot type these tables; make sure an older mount is gone.
        for schema in schemas where !Self.canMount(schema) && layers.generatedValue(.schema(schema), keypath: Self.tableName) != nil {
            try layers.updateGenerated(.schema(schema)) { patch in
                patch.removeAll { $0.key == Self.tableName }
                let translator = ConfigValue.string("table_translator@\(Self.tableName)")
                if let index = patch.firstIndex(where: { $0.key == "engine/translators/+" }) {
                    let rest = (patch[index].value.listValue ?? []).filter { $0 != translator }
                    if rest.isEmpty { patch.remove(at: index) } else { patch[index].value = .list(rest) }
                }
            }
        }
        let quality = subscriptionQuality
        for schema in schemas where Self.canMount(schema) {
            let file = Self.tableFileName(for: DoublePinyin.layout(forSchema: schema))
            try layers.updateGenerated(.schema(schema)) { patch in
                patch.removeAll { $0.key == Self.tableName }
                patch.append(.init(Self.tableName, .map([
                    .init("dictionary", ""), .init("user_dict", .string(String(file.dropLast(4)))), .init("db_class", "stabledb"),
                    .init("enable_completion", false), .init("enable_sentence", false),
                    .init("initial_quality", .int(quality)), .init("comment_format", .list([]))
                ])))
                let translator = ConfigValue.string("table_translator@\(Self.tableName)")
                if !patch.contains(where: { $0.key == "engine/translators/+" && ($0.value.listValue ?? []).contains(translator) }) {
                    let existing = patch.firstIndex { $0.key == "engine/translators/+" }
                    if let existing {
                        patch[existing].value = .list((patch[existing].value.listValue ?? []) + [translator])
                    } else {
                        patch.append(.init("engine/translators/+", .list([translator])))
                    }
                }
            }
        }
        return entries.count
    }

    /// The tables `schemas` read: full pinyin, and the layout of each double pinyin scheme among them.
    static func layouts(of schemas: [String]) -> [DoublePinyin?] {
        let used = Set(schemas.compactMap(DoublePinyin.layout(forSchema:)))
        return [nil] + DoublePinyin.allCases.filter(used.contains)
    }

    /// Full pinyin schemas and double pinyin layouts RimeLingo can convert to.
    public static func canMount(_ schema: String) -> Bool {
        if DoublePinyin.layout(forSchema: schema) != nil { return true }
        let nonPinyin = ["double_pinyin", "t9", "wubi", "cangjie", "stroke", "zhengma", "array", "bopomofo", "jyut"]
        return !nonPinyin.contains { schema.hasPrefix($0) }
    }

    /// Called before every deploy: (re)generates the tables and mounts when the inputs
    /// changed (bundled vocabulary, subscriptions, enabled schemas). Cheap when nothing did.
    @discardableResult
    public func ensureTables() throws -> Bool {
        let hasShipped = paths.sharedDataDir.map {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("rimelingo/rimelingo_tech.tsv").path)
        } ?? false
        let items = subscriptions()
        let signatureURL = paths.rimelingoDir.appendingPathComponent("subscriptions/.signature")
        guard hasShipped || !items.isEmpty else {
            // Nothing subscribed (any more): empty the tables once, keep the mounts cheap.
            guard FileManager.default.fileExists(atPath: signatureURL.path) else { return false }
            try rebuild(schemas: mountSchemas())
            try? FileManager.default.removeItem(at: signatureURL)
            return true
        }
        let schemas = mountSchemas()
        let signature = tableSignature(schemas: schemas, items: items)
        let tablesExist = Self.layouts(of: schemas).allSatisfy {
            FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent(Self.tableFileName(for: $0)).path)
        }
        // The generated layer can be deleted by hand ("safe to delete"): re-mount if needed.
        let layers = ConfigLayers(paths: paths)
        let mounted = schemas.filter(Self.canMount).allSatisfy {
            layers.generatedValue(.schema($0), keypath: Self.tableName) != nil
        }
        if tablesExist, mounted, (try? String(contentsOf: signatureURL, encoding: .utf8)) == signature { return false }
        try rebuild(schemas: schemas)
        try FileManager.default.createDirectory(at: signatureURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try signature.write(to: signatureURL, atomically: true, encoding: .utf8)
        return true
    }

    /// Enabled schemas; before the first build, the schema list of default.yaml.
    func mountSchemas() -> [String] {
        let pending = SettingsStore(paths: paths).pendingSchemas()
        if !pending.isEmpty { return pending }
        for dir in [paths.userDataDir, paths.sharedDataDir].compactMap(\.self) {
            if let config = try? ConfigValue.load(contentsOf: dir.appendingPathComponent("default.yaml")) {
                let list = (config.value(at: "schema_list")?.listValue ?? []).compactMap { $0["schema"]?.stringValue }
                if !list.isEmpty { return list }
            }
        }
        return []
    }

    func tableSignature(schemas: [String], items: [VocabularySubscription]) -> String {
        func digest(_ url: URL) -> String { (try? PackageManager.sha256(of: url)) ?? "missing" }
        var parts = ["v6", schemas.sorted().joined(separator: ","), "quality=\(subscriptionQuality)"]
        if let shipped = paths.sharedDataDir?.appendingPathComponent("rimelingo/rimelingo_tech.tsv") { parts.append(digest(shipped)) }
        for item in items.sorted(by: { $0.id < $1.id }) { parts.append("\(item.id)=\(digest(cacheURL(item.id)))") }
        return parts.joined(separator: "|")
    }

    // MARK: - Network

    static let liveFetch: @Sendable (URL, String?) async throws -> Response = { url, etag in
        if url.isFileURL {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= maxBytes else { throw SubscriptionError.tooLarge }
            return Response(data: try Data(contentsOf: url), etag: nil, lastModified: nil, status: 200)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        // Streamed so an oversized file is dropped at the limit instead of filling memory.
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if response.expectedContentLength > Int64(maxBytes) { throw SubscriptionError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxBytes { throw SubscriptionError.tooLarge }
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        let lastModified = (http?.value(forHTTPHeaderField: "Last-Modified")).flatMap(Self.httpDate)
        return Response(data: status == 304 ? nil : data, etag: http?.value(forHTTPHeaderField: "ETag"),
                        lastModified: lastModified, status: status,
                        contentType: http?.value(forHTTPHeaderField: "Content-Type"))
    }

    static func httpDate(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: string)
    }

    /// Last commit date of a raw.githubusercontent.com file (one API call).
    static func githubCommitDate(for url: URL) async throws -> Date? {
        guard url.host == "raw.githubusercontent.com" else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 4 else { return nil }
        let (owner, repo, ref) = (parts[0], parts[1], parts[2])
        let path = parts[3...].joined(separator: "/")
        var components = URLComponents(string: "https://api.github.com/repos/\(owner)/\(repo)/commits")!
        components.queryItems = [.init(name: "path", value: path), .init(name: "sha", value: ref), .init(name: "per_page", value: "1")]
        var request = URLRequest(url: components.url!, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let commit = array.first?["commit"] as? [String: Any],
              let committer = commit["committer"] as? [String: Any],
              let date = committer["date"] as? String else { return nil }
        return ISO8601DateFormatter().date(from: date)
    }
}
