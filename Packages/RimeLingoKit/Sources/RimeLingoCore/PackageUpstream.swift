public import Foundation

/// The newest upstream version of a registry package. The registry bundled with the app pins
/// the version a release was tested with; installs ask GitHub for the newest one instead
/// (`PackageManager.installLatest`), so that they get it while the app stays as it is.
///
/// * `github-release`: the release the repository marks as its latest (never a draft or a
///   prerelease; it may be a rolling build such as rime-ice's "nightly"), and in it the asset
///   the registry names. The download is verified against the SHA-256 digest GitHub publishes
///   for that asset.
/// * `raw` on raw.githubusercontent.com: the latest commit that changed the file, verified
///   against the file's git blob hash at that commit.
///
/// GitHub REST API requests with nothing but the repository and file names in them: one per
/// repository, two for a raw file that changed. Unauthenticated (60 an hour per address)
/// unless GITHUB_TOKEN is set, as it may be for the command-line tool; it is sent to
/// api.github.com only.
public struct PackageUpstream: Sendable {
    public enum UpstreamError: Error, Equatable, CustomStringConvertible {
        case http(Int)
        case unsupported(String)
        case noAsset(release: String, asset: String)
        case noDigest(String)
        case malformed(String)

        public var description: String {
            switch self {
            case let .http(status): status == 403 || status == 429 ? "GitHub rate limit (HTTP \(status))" : "GitHub answered HTTP \(status)"
            case let .unsupported(what): "no upstream lookup for \(what)"
            case let .noAsset(release, asset): "release \(release) has no \(asset)"
            case let .noDigest(asset): "GitHub publishes no SHA-256 for \(asset)"
            case let .malformed(what): "unexpected answer from GitHub: \(what)"
            }
        }
    }

    /// GET of a GitHub API URL; injectable for tests.
    public var fetch: @Sendable (URL) async throws -> Data

    public init(fetch: (@Sendable (URL) async throws -> Data)? = nil) {
        self.fetch = fetch ?? { url in
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            if url.host == "api.github.com", let token = ProcessInfo.processInfo.environment["GITHUB_TOKEN"], !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await URLSession.shared.data(for: request, delegate: KeepAuthorization())
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw UpstreamError.http(http.statusCode)
            }
            return data
        }
    }

    /// A renamed repository answers with a redirect to api.github.com/repositories/<id>/…,
    /// which URLSession follows without the Authorization header.
    private final class KeepAuthorization: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            var request = request
            if request.url?.host == "api.github.com", let token = task.originalRequest?.value(forHTTPHeaderField: "Authorization") {
                request.setValue(token, forHTTPHeaderField: "Authorization")
            }
            return request
        }
    }

    public static func supports(_ package: DictionaryPackage) -> Bool {
        package.source.type == "github-release" || package.source.type == "raw"
    }

    /// `package` with its source moved to the newest upstream version, or `package` itself
    /// when that is the version it already names.
    public func latest(_ package: DictionaryPackage) async throws -> DictionaryPackage {
        var releases: [String: Release] = [:]
        return try await latest(package, releases: &releases)
    }

    /// The newest version of each package GitHub can tell; the others are left out. One
    /// request per repository; it stops asking once GitHub refuses for its rate limit.
    public func latest(_ packages: [DictionaryPackage]) async -> [String: DictionaryPackage] {
        var releases: [String: Release] = [:]
        var found: [String: DictionaryPackage] = [:]
        for package in packages where Self.supports(package) {
            do {
                found[package.id] = try await latest(package, releases: &releases)
            } catch UpstreamError.http(let status) where status == 403 || status == 429 {
                break
            } catch {
                continue
            }
        }
        return found
    }

    // MARK: - GitHub

    struct Release: Decodable {
        struct Asset: Decodable {
            var name: String
            var size: Int
            var digest: String?
            var updatedAt: String?
        }
        var tagName: String
        var assets: [Asset]
    }

    private struct Commit: Decodable {
        struct Detail: Decodable {
            struct Person: Decodable { var date: String? }
            var committer: Person?
        }
        var sha: String
        var commit: Detail
    }

    private struct Content: Decodable {
        var sha: String
        var size: Int
    }

    private func latest(_ package: DictionaryPackage, releases: inout [String: Release]) async throws -> DictionaryPackage {
        switch package.source.type {
        case "github-release": return try await latestRelease(package, releases: &releases)
        case "raw": return try await latestRawFile(package)
        default: throw UpstreamError.unsupported(package.source.type)
        }
    }

    private func latestRelease(_ package: DictionaryPackage, releases: inout [String: Release]) async throws -> DictionaryPackage {
        guard let repo = package.source.repo, Self.isRepository(repo), let name = package.source.asset else {
            throw UpstreamError.unsupported(package.id)
        }
        let release: Release
        if let known = releases[repo] {
            release = known
        } else {
            release = try decode(Release.self, try await fetch(Self.api("repos/\(repo)/releases/latest")))
            releases[repo] = release
        }
        // The tag goes into the download URL's path.
        guard !release.tagName.isEmpty, release.tagName.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) else {
            throw UpstreamError.malformed("tag \(release.tagName)")
        }
        guard let asset = release.assets.first(where: { $0.name == name }) else {
            throw UpstreamError.noAsset(release: release.tagName, asset: name)
        }
        guard let digest = asset.digest, digest.hasPrefix("sha256:"), Self.isHex(digest.dropFirst(7), count: 64) else {
            throw UpstreamError.noDigest(name)
        }
        let sha256 = digest.dropFirst(7).lowercased()
        if sha256 == package.sha256 { return package }
        var latest = package
        latest.source.tag = release.tagName
        latest.source.updated = asset.updatedAt.flatMap(Self.day)
        latest.sha256 = sha256
        latest.size = asset.size
        return latest
    }

    private func latestRawFile(_ package: DictionaryPackage) async throws -> DictionaryPackage {
        let prefix = "https://raw.githubusercontent.com/"
        guard let url = package.source.url, url.hasPrefix(prefix) else { throw UpstreamError.unsupported(package.id) }
        let parts = url.dropFirst(prefix.count).split(separator: "/", maxSplits: 3).map(String.init)
        guard parts.count == 4, Self.isRepository("\(parts[0])/\(parts[1])"), Self.isHex(parts[2], count: 40),
              let path = parts[3].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw UpstreamError.unsupported(package.id)
        }
        let repo = "\(parts[0])/\(parts[1])"
        let query = parts[3].addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? path
        let commits = try decode([Commit].self, try await fetch(Self.api("repos/\(repo)/commits?path=\(query)&per_page=1")))
        guard let head = commits.first, Self.isHex(head.sha, count: 40) else { throw UpstreamError.malformed("no commit for \(parts[3])") }
        if head.sha.lowercased() == parts[2].lowercased() { return package }
        let content = try decode(Content.self, try await fetch(Self.api("repos/\(repo)/contents/\(path)?ref=\(head.sha)")))
        guard Self.isHex(content.sha, count: 40) else { throw UpstreamError.malformed("blob \(content.sha)") }
        var latest = package
        latest.source.url = "\(prefix)\(repo)/\(head.sha)/\(parts[3])"
        latest.source.tag = String(head.sha.prefix(7))
        latest.source.updated = head.commit.committer?.date.flatMap(Self.day)
        latest.source.gitBlob = content.sha.lowercased()
        // Known once downloaded (`PackageManager.installLatest`).
        latest.sha256 = ""
        latest.size = content.size
        return latest
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: data) } catch { throw UpstreamError.malformed(String(describing: type)) }
    }

    static func api(_ path: String) throws -> URL {
        guard let url = URL(string: "https://api.github.com/\(path)") else { throw UpstreamError.malformed(path) }
        return url
    }

    static func isRepository(_ repo: String) -> Bool {
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".." && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
        }
    }

    static func isHex(_ text: some StringProtocol, count: Int) -> Bool {
        text.count == count && text.allSatisfy(\.isHexDigit)
    }

    /// "2026-12-14T05:29:35Z" → "2026-12-14".
    static func day(_ timestamp: String) -> String? {
        let day = timestamp.prefix(10)
        let digits = day.filter(\.isNumber)
        return day.count == 10 && digits.count == 8 && day.dropFirst(4).first == "-" ? String(day) : nil
    }
}
