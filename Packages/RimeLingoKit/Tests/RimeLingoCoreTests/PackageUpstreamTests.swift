import Foundation
@testable import RimeLingoCore
import Testing

/// Installs at the newest upstream version (`PackageUpstream`, `PackageManager.installLatest`),
/// against canned GitHub API answers.
extension PackageManagerTests {
    static let commitA = String(repeating: "a", count: 40)
    static let commitB = String(repeating: "b", count: 40)

    func releasePackage(archive: URL, tag: String = "1.0") throws -> DictionaryPackage {
        DictionaryPackage(
            id: "demo", title: "demo", summary: "", homepage: "", license: "MIT", kind: .schema, schemas: ["demo"], requires: [],
            source: .init(type: "github-release", repo: "o/r", tag: tag, asset: "pack.zip"),
            sha256: try PackageManager.sha256(of: archive), size: nil
        )
    }

    func releaseJSON(tag: String, archive: URL?, digest: String? = nil, asset: String = "pack.zip") throws -> Data {
        var file: [String: Any] = ["name": asset, "size": 10, "updated_at": "2026-12-14T05:29:35Z"]
        if let archive { file["digest"] = "sha256:" + (try PackageManager.sha256(of: archive)) } else if let digest { file["digest"] = digest }
        return try JSONSerialization.data(withJSONObject: ["tag_name": tag, "assets": [file]])
    }

    func upstream(_ answers: [String: Data]) -> PackageUpstream {
        PackageUpstream { url in
            guard let data = answers[url.absoluteString] else { throw PackageUpstream.UpstreamError.http(404) }
            return data
        }
    }

    /// Serves `files` (remote URL → local file) as downloads.
    func manager(_ packages: [DictionaryPackage], serving files: [String: URL]) -> PackageManager {
        PackageManager(paths: paths, registry: DictionaryRegistry(version: 1, packages: packages)) { url in
            guard let file = files[url.absoluteString] else { throw PackageError.downloadFailed("no fixture for \(url)") }
            return try Data(contentsOf: file)
        }
    }

    static let latestURL = "https://api.github.com/repos/o/r/releases/latest"
    static func download(_ tag: String) -> String { "https://github.com/o/r/releases/download/\(tag)/pack.zip" }

    @Test func latestReleaseMovesToTheNewestAsset() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let v2 = try makeArchive("v2", files: ["demo.schema.yaml": "v2\n"])
        let pinned = try releasePackage(archive: v1)
        let latest = try await upstream([Self.latestURL: try releaseJSON(tag: "2.0", archive: v2)]).latest(pinned)
        #expect(latest.version == "2.0")
        #expect(latest.sha256 == (try PackageManager.sha256(of: v2)))
        #expect(latest.size == 10)
        #expect(latest.source.downloadURL?.absoluteString == Self.download("2.0"))
        // The registry's own version stays as it is.
        let same = try await upstream([Self.latestURL: try releaseJSON(tag: "1.0", archive: v1)]).latest(pinned)
        #expect(same == pinned)
    }

    @Test func rollingReleaseIsToldApartByTheDayItWasBuilt() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let v2 = try makeArchive("v2", files: ["demo.schema.yaml": "v2\n"])
        let latest = try await upstream([Self.latestURL: try releaseJSON(tag: "nightly", archive: v2)]).latest(try releasePackage(archive: v1))
        #expect(latest.version == "nightly 2026-12-14")
        let record = InstalledPackage(id: "demo", version: "nightly 2026-12-14", sha256: try PackageManager.sha256(of: v1),
                                      installedAt: Date(), files: [:])
        // Same tag and day, another file: still an update.
        #expect(record.isOutdated(comparedTo: latest))
        #expect(!record.isOutdated(comparedTo: try releasePackage(archive: v1)))
    }

    @Test func latestNeedsTheAssetItsDigestAndAPlainTag() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let pinned = try releasePackage(archive: v1)
        await #expect(throws: PackageUpstream.UpstreamError.noAsset(release: "2.0", asset: "pack.zip")) {
            try await upstream([Self.latestURL: try releaseJSON(tag: "2.0", archive: v1, asset: "other.zip")]).latest(pinned)
        }
        await #expect(throws: PackageUpstream.UpstreamError.noDigest("pack.zip")) {
            try await upstream([Self.latestURL: try releaseJSON(tag: "2.0", archive: nil)]).latest(pinned)
        }
        await #expect(throws: PackageUpstream.UpstreamError.noDigest("pack.zip")) {
            try await upstream([Self.latestURL: try releaseJSON(tag: "2.0", archive: nil, digest: "md5:abc")]).latest(pinned)
        }
        await #expect(throws: PackageUpstream.UpstreamError.malformed("tag ../x")) {
            try await upstream([Self.latestURL: try releaseJSON(tag: "../x", archive: v1)]).latest(pinned)
        }
    }

    @Test func installLatestInstallsTheNewestVersion() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let v2 = try makeArchive("v2", files: ["demo.schema.yaml": "v2\n", "demo.dict.yaml": "dict\n"])
        let pinned = try releasePackage(archive: v1)
        let result = try await manager([pinned], serving: [Self.download("2.0"): v2])
            .installLatest("demo", upstream: upstream([Self.latestURL: try releaseJSON(tag: "2.0", archive: v2)]))
        #expect(result.fallback == nil)
        #expect(result.record.version == "2.0")
        #expect(result.record.sha256 == (try PackageManager.sha256(of: v2)))
        #expect(try String(contentsOf: paths.userDataDir.appendingPathComponent("demo.schema.yaml"), encoding: .utf8) == "v2\n")
    }

    @Test func installLatestFallsBackWhenGitHubCannotBeAsked() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let pinned = try releasePackage(archive: v1)
        let result = try await manager([pinned], serving: [Self.download("1.0"): v1]).installLatest("demo", upstream: upstream([:]))
        #expect(result.fallback == .unavailable(String(describing: PackageUpstream.UpstreamError.http(404))))
        #expect(result.record.version == "1.0")
        #expect(result.package == pinned)
    }

    @Test func installLatestFallsBackWhenTheNewestVersionDropsASchema() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let v2 = try makeArchive("v2", files: ["demo_next.schema.yaml": "v2\n", "demo_next.dict.yaml": "dict\n"])
        let pinned = try releasePackage(archive: v1)
        let result = try await manager([pinned], serving: [Self.download("1.0"): v1, Self.download("2.0"): v2])
            .installLatest("demo", upstream: upstream([Self.latestURL: try releaseJSON(tag: "2.0", archive: v2)]))
        #expect(result.fallback == .missingSchemas(version: "2.0", schemas: ["demo"]))
        #expect(result.record.version == "1.0")
        // Nothing of the newest version was written.
        #expect(!FileManager.default.fileExists(atPath: paths.userDataDir.appendingPathComponent("demo_next.dict.yaml").path))
        #expect(try String(contentsOf: paths.userDataDir.appendingPathComponent("demo.schema.yaml"), encoding: .utf8) == "v1\n")
    }

    @Test func gitBlobHashIsWhatGitComputes() throws {
        let file = root.appendingPathComponent("hello.txt")
        try "hello\n".write(to: file, atomically: true, encoding: .utf8)
        // `printf 'hello\n' | git hash-object --stdin`
        #expect(try PackageManager.gitBlobSHA1(of: file) == "ce013625030ba8dba906f756967f9e9ca394464a")
    }

    @Test func rawFileMovesToItsLatestCommitAndIsVerifiedByItsBlob() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let v1 = root.appendingPathComponent("essay-v1.txt"), v2 = root.appendingPathComponent("essay-v2.txt")
        try "一\t1\n".write(to: v1, atomically: true, encoding: .utf8)
        try "一\t2\n二\t1\n".write(to: v2, atomically: true, encoding: .utf8)
        let raw = "https://raw.githubusercontent.com/o/r/"
        let pinned = DictionaryPackage(
            id: "essay", title: "essay", summary: "", homepage: "", license: "LGPL-3.0", kind: .dictionary, schemas: [], requires: [],
            source: .init(type: "raw", tag: String(Self.commitA.prefix(7)), url: raw + Self.commitA + "/data/essay.txt", filename: "essay.txt"),
            sha256: try PackageManager.sha256(of: v1), size: nil
        )
        let path = "data/essay.txt".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        func answers(blob: String) throws -> [String: Data] {
            [
                "https://api.github.com/repos/o/r/commits?path=\(path)&per_page=1": try JSONSerialization.data(withJSONObject: [
                    ["sha": Self.commitB, "commit": ["committer": ["date": "2026-12-01T00:00:00Z"]]]
                ]),
                "https://api.github.com/repos/o/r/contents/data/essay.txt?ref=\(Self.commitB)": try JSONSerialization.data(withJSONObject: [
                    "sha": blob, "size": 12
                ])
            ]
        }
        let blob = try PackageManager.gitBlobSHA1(of: v2)
        let latest = try await upstream(try answers(blob: blob)).latest(pinned)
        #expect(latest.version == String(Self.commitB.prefix(7)))
        #expect(latest.source.url == raw + Self.commitB + "/data/essay.txt")
        #expect(latest.source.gitBlob == blob && latest.sha256.isEmpty)

        let serving = [raw + Self.commitB + "/data/essay.txt": v2]
        let result = try await manager([pinned], serving: serving).installLatest("essay", upstream: upstream(try answers(blob: blob)))
        #expect(result.fallback == nil)
        #expect(result.record.sha256 == (try PackageManager.sha256(of: v2)))
        #expect(try String(contentsOf: paths.userDataDir.appendingPathComponent("essay.txt"), encoding: .utf8) == "一\t2\n二\t1\n")

        // A file that is not the one GitHub describes is refused.
        let wrong = String(repeating: "c", count: 40)
        await #expect(throws: PackageError.checksumMismatch(expected: wrong, actual: blob)) {
            try await manager([pinned], serving: serving).installLatest("essay", upstream: upstream(try answers(blob: wrong)))
        }
    }

    @Test func batchLookupAsksOncePerRepositoryAndStopsAtTheRateLimit() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let v2 = try makeArchive("v2", files: ["demo.schema.yaml": "v2\n"])
        var second = try releasePackage(archive: v1)
        second.id = "demo-dicts"
        let counter = RequestCounter()
        let json = try releaseJSON(tag: "2.0", archive: v2)
        let found = await PackageUpstream { url in
            await counter.add(url)
            return json
        }.latest([try releasePackage(archive: v1), second])
        #expect(found.keys.sorted() == ["demo", "demo-dicts"])
        #expect(await counter.urls == [Self.latestURL])

        var other = try releasePackage(archive: v1)
        other.id = "other"
        other.source.repo = "o/other"
        let limited = RequestCounter()
        let none = await PackageUpstream { url in
            await limited.add(url)
            throw PackageUpstream.UpstreamError.http(403)
        }.latest([try releasePackage(archive: v1), other])
        #expect(none.isEmpty)
        #expect(await limited.urls.count == 1)
    }
}

private actor RequestCounter {
    private(set) var urls: [String] = []
    func add(_ url: URL) { urls.append(url.absoluteString) }
}
