import Foundation
@testable import RimeLingoCore
import Testing

/// Installs at the newest upstream version (`PackageUpstream`, `PackageManager.installLatest`),
/// against canned GitHub API answers.
extension PackageManagerTests {
    static let commitA = String(repeating: "a", count: 40)
    static let commitB = String(repeating: "b", count: 40)
    static let commitC = String(repeating: "c", count: 40)

    func releasePackage(archive: URL, tag: String = "1.0") throws -> DictionaryPackage {
        DictionaryPackage(
            id: "demo", title: "demo", summary: "", homepage: "", license: "MIT", kind: .schema, schemas: ["demo"], requires: [],
            source: .init(type: "github-release", repo: "o/r", tag: tag, asset: "pack.zip"),
            sha256: try PackageManager.sha256(of: archive), size: nil
        )
    }

    /// What the tests count as now; `old` has waited the three days, `young` has not.
    static let today = Date(timeIntervalSince1970: 1_797_552_000) // 2026-12-18T00:00:00Z
    static let old = "2026-12-01T00:00:00Z"
    static let young = "2026-12-17T00:00:00Z"

    func release(tag: String, archive: URL?, digest: String? = nil, asset: String = "pack.zip", published: String = old,
                 updated: String = "2026-12-14T05:29:35Z", prerelease: Bool = false) throws -> [String: Any] {
        var file: [String: Any] = ["name": asset, "size": 10, "updated_at": updated]
        if let archive { file["digest"] = "sha256:" + (try PackageManager.sha256(of: archive)) } else if let digest { file["digest"] = digest }
        return ["tag_name": tag, "published_at": published, "draft": false, "prerelease": prerelease, "assets": [file]]
    }

    func releaseJSON(tag: String, archive: URL?, digest: String? = nil, asset: String = "pack.zip", published: String = old,
                     updated: String = "2026-12-14T05:29:35Z") throws -> Data {
        try JSONSerialization.data(withJSONObject: release(tag: tag, archive: archive, digest: digest, asset: asset, published: published, updated: updated))
    }

    func upstream(_ answers: [String: Data], counter: RequestCounter? = nil) -> PackageUpstream {
        var upstream = PackageUpstream { url in
            await counter?.add(url)
            guard let data = answers[url.absoluteString] else { throw PackageUpstream.UpstreamError.http(404) }
            return data
        }
        upstream.now = { Self.today }
        return upstream
    }

    /// Serves `files` (remote URL → local file) as downloads.
    func manager(_ packages: [DictionaryPackage], serving files: [String: URL]) -> PackageManager {
        PackageManager(paths: paths, registry: DictionaryRegistry(version: 1, packages: packages)) { url in
            guard let file = files[url.absoluteString] else { throw PackageError.downloadFailed("no fixture for \(url)") }
            return try Data(contentsOf: file)
        }
    }

    static let latestURL = "https://api.github.com/repos/o/r/releases/latest"
    static let releasesURL = "https://api.github.com/repos/o/r/releases?per_page=30"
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

    @Test func aVersionIsTakenOnlyOnceItHasBeenPublicForThreeDays() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let v2 = try makeArchive("v2", files: ["demo.schema.yaml": "v2\n"])
        let v3 = try makeArchive("v3", files: ["demo.schema.yaml": "v3\n"])
        let pinned = try releasePackage(archive: v1)
        let newest = try releaseJSON(tag: "3.0", archive: v3, published: Self.young, updated: Self.young)
        func latest(_ releases: [[String: Any]], counter: RequestCounter? = nil) async throws -> DictionaryPackage {
            try await upstream([Self.latestURL: newest, Self.releasesURL: try JSONSerialization.data(withJSONObject: releases)], counter: counter)
                .latest(pinned)
        }
        let counter = RequestCounter()
        let waited = try await latest([
            try release(tag: "3.0", archive: v3, published: Self.young, updated: Self.young),
            try release(tag: "2.0", archive: v2), try release(tag: "1.0", archive: v1)
        ], counter: counter)
        #expect(waited.version == "2.0")
        #expect(waited.sha256 == (try PackageManager.sha256(of: v2)))
        #expect(await counter.urls == [Self.latestURL, Self.releasesURL])
        // Nothing newer than the pinned version has waited: the pinned one.
        #expect(try await latest([
            try release(tag: "3.0", archive: v3, published: Self.young, updated: Self.young),
            try release(tag: "2.0", archive: v2, published: Self.young, updated: Self.young), try release(tag: "1.0", archive: v1)
        ]) == pinned)
        // Never a prerelease, nor one older than the pinned version.
        #expect(try await latest([
            try release(tag: "3.0", archive: v3, published: Self.young, updated: Self.young),
            try release(tag: "2.5", archive: v2, prerelease: true), try release(tag: "1.0", archive: v1), try release(tag: "0.9", archive: v2)
        ]) == pinned)
        // Nor one created after the latest that the repository did not mark as its latest.
        #expect(try await latest([
            try release(tag: "9.0", archive: v2),
            try release(tag: "3.0", archive: v3, published: Self.young, updated: Self.young), try release(tag: "1.0", archive: v1)
        ]) == pinned)
    }

    @Test func aReplacedAssetWaitsFromItsUpload() async throws {
        let v1 = try makeArchive("v1", files: ["demo.schema.yaml": "v1\n"])
        let v2 = try makeArchive("v2", files: ["demo.schema.yaml": "v2\n"])
        let pinned = try releasePackage(archive: v1)
        let listed = try JSONSerialization.data(withJSONObject: [try release(tag: "1.0", archive: v1)])
        // A rolling build published long ago, rebuilt yesterday.
        let rebuilt = try releaseJSON(tag: "nightly", archive: v2, published: "2024-01-01T00:00:00Z", updated: Self.young)
        #expect(try await upstream([Self.latestURL: rebuilt, Self.releasesURL: listed]).latest(pinned) == pinned)
        let settled = try releaseJSON(tag: "nightly", archive: v2, published: "2024-01-01T00:00:00Z")
        #expect(try await upstream([Self.latestURL: settled, Self.releasesURL: listed]).latest(pinned).version == "nightly 2026-12-14")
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
                "https://api.github.com/repos/o/r/commits?path=\(path)&per_page=30": try JSONSerialization.data(withJSONObject: [
                    ["sha": Self.commitC, "commit": ["committer": ["date": Self.young]]],
                    ["sha": Self.commitB, "commit": ["committer": ["date": Self.old]]],
                    ["sha": Self.commitA, "commit": ["committer": ["date": "2026-11-01T00:00:00Z"]]]
                ]),
                "https://api.github.com/repos/o/r/contents/data/essay.txt?ref=\(Self.commitB)": try JSONSerialization.data(withJSONObject: [
                    "sha": blob, "size": 12
                ])
            ]
        }
        let blob = try PackageManager.gitBlobSHA1(of: v2)
        // The newest commit is a day old: the one before it, which has waited three days.
        let latest = try await upstream(try answers(blob: blob)).latest(pinned)
        #expect(latest.version == String(Self.commitB.prefix(7)))
        #expect(latest.source.url == raw + Self.commitB + "/data/essay.txt")
        #expect(latest.source.gitBlob == blob && latest.sha256.isEmpty)

        let serving = [raw + Self.commitB + "/data/essay.txt": v2]
        let result = try await manager([pinned], serving: serving).installLatest("essay", upstream: upstream(try answers(blob: blob)))
        #expect(result.fallback == nil)
        #expect(result.record.sha256 == (try PackageManager.sha256(of: v2)))
        #expect(try String(contentsOf: paths.userDataDir.appendingPathComponent("essay.txt"), encoding: .utf8) == "一\t2\n二\t1\n")

        // Never back past the pinned commit.
        var pinnedAtB = pinned
        pinnedAtB.source.url = raw + Self.commitB + "/data/essay.txt"
        pinnedAtB.source.tag = String(Self.commitB.prefix(7))
        #expect(try await upstream(try answers(blob: blob)).latest(pinnedAtB) == pinnedAtB)

        // A file that is not the one GitHub describes is refused.
        let wrong = String(repeating: "d", count: 40)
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
        let found = await upstream([Self.latestURL: try releaseJSON(tag: "2.0", archive: v2)], counter: counter)
            .latest([try releasePackage(archive: v1), second])
        #expect(found.keys.sorted() == ["demo", "demo-dicts"])
        #expect(await counter.urls == [Self.latestURL])
        // While the latest release is too new, its list too, once.
        let waiting = RequestCounter()
        let listed = try JSONSerialization.data(withJSONObject: [try release(tag: "1.0", archive: v1)])
        let young = try releaseJSON(tag: "2.0", archive: v2, published: Self.young, updated: Self.young)
        let pinned = await upstream([Self.latestURL: young, Self.releasesURL: listed], counter: waiting)
            .latest([try releasePackage(archive: v1), second])
        #expect(pinned.values.map(\.version) == ["1.0", "1.0"])
        #expect(await waiting.urls == [Self.latestURL, Self.releasesURL])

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

actor RequestCounter {
    private(set) var urls: [String] = []
    func add(_ url: URL) { urls.append(url.absoluteString) }
}
