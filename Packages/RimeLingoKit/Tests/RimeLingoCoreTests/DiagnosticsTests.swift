import Foundation
@testable import RimeLingoCore
import Testing

@Suite struct DiagnosticsTests {
    @Test func exportedZipExcludesPrivateFilesAndRedactsLogs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("Rime"))
        func put(_ relative: String, _ text: String) throws {
            let url = paths.userDataDir.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try put("private.userdb/data", "PRIVATE_USERDB_SENTINEL")
        try put("custom_phrase.txt", "PRIVATE_PHRASE_SENTINEL")
        try put("rimelingo/snippets.json", "PRIVATE_SNIPPET_SENTINEL")
        try put("stats.json", "PRIVATE_STATS_SENTINEL")
        try put("credentials.json", #"{"openai-compatible":"PRIVATE_CREDENTIAL_SENTINEL"}"#)
        try put("rimelingo/generated/default.yaml", "patch:\n  phrase: PRIVATE_YAML_SENTINEL\n")
        try put("rimelingo/imported/default.custom.yaml", "PRIVATE_IMPORTED_SENTINEL")
        try put("user.yaml", "var:\n  previously_selected_schema: rime_ice\nprivate: PRIVATE_USER_YAML_SENTINEL\n")
        try put("rimelingo/features.json", #"{"aiBaseURL":"https://PRIVATE_BASE_SENTINEL.example/v1"}"#)
        try put("rimelingo/update.json", #"{"schema":2,"automaticUpdates":false,"phase":"failed","notes":"PRIVATE_NOTE_SENTINEL","release":{"version":"0.3.0","build":21,"notes":"PRIVATE_REMOTE_SENTINEL"},"failure":{"code":"unsupportedLocation","detail":"/Users/PRIVATE_PATH_SENTINEL"}}"#)
        try put("logs/rime.rimelingo.x.log.INFO.20261217-000000.1.log", (0..<600).map { "line-\($0)" }.joined(separator: "\n") + "\nRunning on machine: PRIVATE_HOST.local\nopen '/Users/PRIVATE_NAME/Library/x.yaml'\nsk-PRIVATE_LOG_KEY\nBearer PRIVATE_BEARER\nhttps://user:PRIVATE_PASS@example.com/PRIVATE_PATH?key=PRIVATE_QUERY\ninput: PRIVATE_INPUT_SENTINEL\nPRIVATE_CREDENTIAL_SENTINEL\nhttps://PRIVATE_BASE_SENTINEL.example/v1/PRIVATE_SUFFIX?secret=PRIVATE_SUFFIX_QUERY\n")
        try FileManager.default.createSymbolicLink(at: paths.logDir.appendingPathComponent("secret.log"), withDestinationURL: paths.userDataDir.appendingPathComponent("credentials.json"))
        var report = Diagnostics(paths: paths, librimeVersion: "1.17.0", settingsURL: root.appendingPathComponent("Settings.app"))
        report.credentialsURL = paths.userDataDir.appendingPathComponent("credentials.json")
        report.appURLs = [root.appendingPathComponent("user/RimeLingo.app"), root.appendingPathComponent("system/RimeLingo.app")]
        for app in report.appURLs { try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true) }
        let zip = root.appendingPathComponent("diagnostics.zip")
        try report.export(to: zip)
        let unpacked = root.appendingPathComponent("unpacked")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, unpacked.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let files = try FileManager.default.contentsOfDirectory(at: unpacked, includingPropertiesForKeys: nil)
        #expect(Set(files.map(\.lastPathComponent)) == ["system.json", "update.json", "log-0-rime-INFO.txt"])
        let contents = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        #expect(!contents.contains("PRIVATE_"))
        #expect(contents.contains("重复安装"))
        #expect(contents.contains("rime_ice"))
        #expect(contents.contains("example.com/[已脱敏]"))
        #expect(contents.contains("default.custom.yaml"))
        #expect(!contents.contains("line-0\n"))
        #expect(contents.contains("line-599\n"))
        for file in files where file.pathExtension == "json" {
            _ = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        }
        let update = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: unpacked.appendingPathComponent("update.json"))) as? [String: Any])
        #expect(update["automaticUpdates"] as? Bool == false && update["phase"] as? String == "failed")
        #expect((update["release"] as? [String: Any])?["version"] as? String == "0.3.0")
        #expect(update["failure"] as? [String: String] == ["code": "unsupportedLocation"])
        let log = try String(contentsOf: unpacked.appendingPathComponent("log-0-rime-INFO.txt"), encoding: .utf8)
        #expect(log.hasPrefix("# rime INFO\n"))
        #expect(log.split(separator: "\n").count == 501)
    }

    @Test func takesEveryDayOfTheDebugLogAndTheNote() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("Rime"))
        try FileManager.default.createDirectory(at: paths.logDir, withIntermediateDirectories: true)
        let lines = (0..<2000).map { "10:00:00.000 keyDown \($0)" }.joined(separator: "\n")
        for day in ["2026-12-10", "2026-12-16", "2026-12-17", "2026-12-17.1"] {
            try (lines + "\nsk-PRIVATE_LOG_KEY\n").write(to: paths.logDir.appendingPathComponent("ime-debug-\(day).log"), atomically: true, encoding: .utf8)
        }
        var report = Diagnostics(paths: paths, settingsURL: root.appendingPathComponent("Settings.app"))
        report.credentialsURL = root.appendingPathComponent("absent.json")
        report.appURLs = []
        report.now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        #expect(report.includesDebugLog)
        #expect(report.disclosure.contains("最近 7 天的输入法日志"))
        var empty = Diagnostics(paths: RimeLingoPaths(userDataDir: root.appendingPathComponent("elsewhere/Rime")),
                                settingsURL: report.settingsURL)
        empty.now = report.now
        #expect(!empty.includesDebugLog)
        #expect(empty.disclosure.contains("现在没有输入法日志可带"))
        let zip = root.appendingPathComponent("diagnostics.zip")
        try report.export(to: zip, note: " 菜单打不开\n" + String(repeating: "长", count: 3000))
        let unpacked = root.appendingPathComponent("unpacked")
        let process = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", zip.path, unpacked.path])
        process.waitUntilExit()
        let names = try FileManager.default.contentsOfDirectory(atPath: unpacked.path)
        #expect(Set(names) == ["system.json", "update.json", "note.txt", "ime-debug-2026-12-16.log",
                               "ime-debug-2026-12-17.log", "ime-debug-2026-12-17.1.log"])
        let log = try String(contentsOf: unpacked.appendingPathComponent("ime-debug-2026-12-16.log"), encoding: .utf8)
        #expect(log == lines + "\n[已脱敏]\n")
        let note = try String(contentsOf: unpacked.appendingPathComponent("note.txt"), encoding: .utf8)
        #expect(note.hasPrefix("菜单打不开\n长") && note.count == Diagnostics.maximumNoteLength)
    }

    @Test func picksTheNewestLogsOfEachSeverity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var files: [URL] = []
        func put(_ name: String, minutesAgo: Double) throws {
            let url = root.appendingPathComponent(name)
            try name.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -minutesAgo * 60)], ofItemAtPath: url.path)
            files.append(url)
        }
        // Names sort oldest-first in glog; give the alphabetically first INFO file the newest date.
        for day in 10..<35 { try put("rime.rimelingo.x.log.INFO.202609\(day)-000000.1.log", minutesAgo: day == 10 ? 1 : Double(100 - day)) }
        for day in 10..<15 { try put("rime.rimelingo.x.log.WARNING.202609\(day)-000000.1.log", minutesAgo: Double(100 - day)) }
        try put("probe.log", minutesAgo: 5)
        for day in 10..<17 { try put("ime-debug-2026-12-\(day).log", minutesAgo: 1) }
        let picked = Diagnostics.recentLogs(files.shuffled())
        #expect(picked.count == 4)
        #expect(picked.map(\.kind) == ["rime WARNING", "rime WARNING", "rime INFO", "rime INFO"])
        #expect(picked[2].url.lastPathComponent.contains("INFO.20260910"))
        #expect(picked[3].url.lastPathComponent.contains("INFO.20260934"))
        #expect(picked[0].url.lastPathComponent.contains("WARNING.20260914"))
    }

    @Test func findsTheCompanionSettingsForAZipInstallation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("RimeLingo.app")
        let settings = app.appendingPathComponent("Contents/Applications/RimeLingo Settings.app")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        #expect(Diagnostics.locateSettings(current: app.appendingPathComponent("Contents/Helpers"), inputMethodApps: []).path == settings.path)
        #expect(Diagnostics.locateSettings(current: root, inputMethodApps: [app]).path == settings.path)
    }

    @Test func missingWorkspaceIsReadOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = RimeLingoPaths(userDataDir: root.appendingPathComponent("absent"))
        var report = Diagnostics(paths: paths, settingsURL: root.appendingPathComponent("Settings.app"))
        report.credentialsURL = root.appendingPathComponent("absent-credentials.json")
        report.appURLs = [root.appendingPathComponent("RimeLingo.app")]
        try report.export(to: root.appendingPathComponent("report.zip"))
        #expect(!FileManager.default.fileExists(atPath: paths.userDataDir.path))
    }
}
