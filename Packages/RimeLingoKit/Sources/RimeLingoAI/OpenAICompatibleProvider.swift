public import Foundation
import Security

/// Any OpenAI-compatible `/chat/completions` endpoint with a user-supplied key.
public struct OpenAICompatibleProvider: AIProvider {
    public let id = "openai-compatible"
    public var displayName: String { "OpenAI 兼容接口（\(model)）" }
    public var baseURL: URL
    public var model: String
    /// User-supplied JSON object merged into every request body (top-level keys
    /// only; `model`, `messages` and `stream` are never overridden). Invalid JSON
    /// is ignored.
    public let extraFieldsJSON: String
    let credentials: CredentialStore
    let session: URLSession

    public init(baseURL: URL, model: String, keychainAccount: String = "openai-compatible",
                credentials: CredentialStore? = nil, session: URLSession = .shared, extraFieldsJSON: String = "") {
        self.baseURL = baseURL
        self.model = model
        self.extraFieldsJSON = extraFieldsJSON
        self.credentials = credentials ?? CredentialStore(account: keychainAccount)
        self.session = session
    }

    public func availability() async -> AIAvailability {
        credentials.read(for: baseURL) == nil && !Self.worksWithoutKey(baseURL) ? .unavailable(reason: "尚未配置 API Key") : .available
    }

    /// Model servers on this Mac or in the local network (Ollama, LM Studio…) ask for no key.
    public static func worksWithoutKey(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return false }
        if host == "localhost" || host == "::1" || host.hasSuffix(".local") || host.hasSuffix(".localhost") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        // A name without a dot is one of the local network.
        guard parts.count == 4, let first = parts[0], let second = parts[1], parts[2] != nil, parts[3] != nil else {
            return !host.contains(".") && !host.contains(":")
        }
        return switch first {
        case 127, 10: true
        case 172: (16...31).contains(second)
        case 192: second == 168
        case 169: second == 254
        default: false
        }
    }

    /// The address as the user means it: nothing around it, a scheme, and without the path
    /// every request adds. Nil when it is no web address.
    public static func normalizedAddress(_ text: String) -> String? {
        var address = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.contains("://") {
            guard let guess = URL(string: "http://\(address)") else { return nil }
            address = (worksWithoutKey(guess) ? "http://" : "https://") + address
        }
        while address.hasSuffix("/") { address.removeLast() }
        if address.lowercased().hasSuffix("/chat/completions") { address.removeLast("/chat/completions".count) }
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host()?.isEmpty == false else { return nil }
        return address
    }

    /// The address requests go to, also for one saved before addresses were put in order.
    public static func endpoint(_ address: String) -> URL? { normalizedAddress(address).flatMap { URL(string: $0) } }

    /// Whether two addresses are the same server, which consent and the key are given for.
    public static func isSameServer(_ one: String, _ other: String) -> Bool {
        endpoint(one).map(CredentialStore.origin) == endpoint(other).map(CredentialStore.origin)
    }

    public func complete(instructions: String, prompt: String) async throws -> String {
        try await send(messages: [["role": "system", "content": instructions], ["role": "user", "content": prompt]],
                       temperature: 0.2, maxTokens: nil, timeout: Self.timeout(45, for: baseURL)).content
    }

    /// A model served on this Mac or in the local network may have to be loaded before its
    /// first answer: it gets longer than a service on the internet.
    static func timeout(_ remote: TimeInterval, for url: URL) -> TimeInterval {
        worksWithoutKey(url) ? 120 : remote
    }

    /// What a successful check found.
    public struct Verification: Sendable, Equatable {
        /// Model name the endpoint reports (a router may answer with a different one).
        public var model: String
        public var seconds: Double
        public var reply: String
    }

    /// One tiny request to confirm the address, key and model work together.
    public func verify() async throws -> Verification {
        let start = Date()
        let result = try await send(messages: [["role": "user", "content": "只回复两个字母：OK"]], temperature: 0, maxTokens: 16, timeout: Self.timeout(25, for: baseURL))
        return Verification(model: result.model ?? model, seconds: Date().timeIntervalSince(start),
                            reply: String(result.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)))
    }

    private func send(messages: [[String: String]], temperature: Double, maxTokens: Int?, timeout: TimeInterval) async throws
        -> (content: String, model: String?) {
        let key = credentials.read(for: baseURL)
        guard key != nil || Self.worksWithoutKey(baseURL) else { throw AIError.missingAPIKey }
        var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        var body: [String: Any] = ["model": model, "temperature": temperature, "messages": messages]
        if let maxTokens { body["max_tokens"] = maxTokens }
        for (key, value) in Self.extraFields(from: extraFieldsJSON) where !Self.reservedKeys.contains(key) {
            body[key] = value
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw AIError.unreachable(Self.explain(error, host: baseURL.host() ?? baseURL.absoluteString))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw AIError.http(status, Self.explain(status: status, body: String(decoding: data.prefix(400), as: UTF8.self)))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else { throw AIError.badResponse("接口返回的不是 chat/completions 格式") }
        return (content, json["model"] as? String)
    }

    /// Top-level keys the program always sets itself; the user's extra JSON can
    /// never override them (`stream` included: the client cannot parse SSE).
    public static let reservedKeys: Set<String> = ["model", "messages", "stream"]

    /// Parses the user's extra-fields JSON. Anything that is not a JSON object
    /// (or is invalid) contributes nothing.
    static func extraFields(from json: String) -> [String: Any] {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }

    /// Plain-language reason for an HTTP error, so "524" is not all the user sees.
    static func explain(status: Int, body: String) -> String {
        let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
        switch status {
        case 401, 403: return "API Key 无效或没有权限"
        case 404: return "接口地址或模型名不对（地址应以 /v1 结尾，不含 /chat/completions）"
        case 408, 504, 522, 524: return "服务端超时：接口在限定时间内没有响应，稍后再试或换一个模型"
        case 429: return "请求过于频繁或额度不足"
        case 500...599: return "服务端出错" + (detail.isEmpty ? "" : "：\(detail.prefix(80))")
        default: return detail.isEmpty ? "请求被拒绝" : String(detail.prefix(120))
        }
    }

    static func explain(_ error: URLError, host: String) -> String {
        switch error.code {
        case .timedOut: "\(host) 没有及时回应（本机模型可能还在载入），请稍后再试"
        case .cannotFindHost, .dnsLookupFailed: "找不到主机 \(host)，检查接口地址"
        case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet: "无法连接 \(host)，检查网络，或那边的服务有没有启动"
        case .secureConnectionFailed, .serverCertificateUntrusted: "与 \(host) 的安全连接失败"
        case .cancelled: "已取消"
        default: "网络错误（\(error.code.rawValue)）"
        }
    }
}

/// Where the user's API key lives: a small owner-only file shared by RimeLingo Settings
/// (writes) and the input method (reads). Not the system Keychain — an item written by
/// one app makes macOS ask for the login password when the other app reads it.
public struct CredentialStore: Sendable {
    public let account: String
    let fileURL: URL

    public init(account: String, fileURL: URL = CredentialStore.defaultURL) {
        self.account = account
        self.fileURL = fileURL
    }

    public static var defaultURL: URL {
        if let override = ProcessInfo.processInfo.environment["RIMELINGO_CREDENTIALS_FILE"] { return URL(fileURLWithPath: override) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RimeLingo/credentials.json")
    }

    private func load() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    public func read() -> String? {
        let value = load()[account]
        return value?.isEmpty == false ? value : nil
    }

    /// The key, only for the server it was entered for: a new address never gets the old key.
    public func read(for url: URL) -> String? {
        let all = load()
        guard let key = all[account], !key.isEmpty, all[originAccount] == Self.origin(of: url) else { return nil }
        return key
    }

    /// Ties a key saved before keys remembered their server to the address in use now. Called
    /// when either app starts, before the address can be changed.
    public func bind(toAddress address: String) {
        guard let key = read(), load()[originAccount] == nil,
              let url = OpenAICompatibleProvider.normalizedAddress(address).flatMap({ URL(string: $0) }) else { return }
        write(key, for: url)
    }

    private var originAccount: String { account + ".origin" }

    static func origin(of url: URL) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        return "\(scheme)://\(url.host()?.lowercased() ?? ""):\(url.port ?? (scheme == "http" ? 80 : 443))"
    }

    /// Saves (or, with nil / empty, removes) the key, for the server at `url` only when given.
    /// Directory 0700, file 0600.
    @discardableResult
    public func write(_ value: String?, for url: URL? = nil) -> Bool {
        var all = load()
        let value = value?.isEmpty == false ? value : nil
        all[account] = value
        all[originAccount] = value == nil ? nil : url.map(Self.origin)
        let fm = FileManager.default
        do {
            let directory = fileURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: directory.path) {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            try JSONEncoder().encode(all).write(to: fileURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            return true
        } catch {
            return false
        }
    }

    /// Moves a key saved by an earlier version from the login Keychain into the file
    /// and removes the Keychain item. Call from RimeLingo Settings only: it wrote the item,
    /// so reading it there does not prompt.
    @discardableResult
    public func migrateFromKeychain() -> Bool {
        guard read() == nil else { return false }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.leelib.rimelingo.ai",
                                    kSecAttrAccount as String: account]
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty, write(value) else { return false }
        SecItemDelete(query as CFDictionary)
        return true
    }
}
