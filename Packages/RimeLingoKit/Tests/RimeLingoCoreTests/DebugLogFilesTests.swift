import Foundation
import RimeLingoCore
import Testing

struct DebugLogFilesTests {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    /// 2026-12-17 00:00:05.250 in Tokyo, still the 16th in UTC.
    private let midnight = Date(timeIntervalSince1970: 1_797_433_205.25)
    private let day: TimeInterval = 24 * 60 * 60

    private func withLog(maximumBytes: UInt64 = 1000, _ body: (inout DebugLogFiles) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // The folder does not exist yet: the first line creates it.
        var log = DebugLogFiles(directory: root, maximumBytes: maximumBytes, timeZone: tokyo)
        try body(&log)
    }

    private func names(_ log: DebugLogFiles) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: log.directory.path)) ?? []).sorted()
    }

    private func text(_ log: DebugLogFiles, _ name: String) -> String? {
        try? String(contentsOf: log.directory.appendingPathComponent(name), encoding: .utf8)
    }

    @Test func writesOneFilePerLocalDay() throws {
        try withLog { log in
            log.append("before", at: midnight.addingTimeInterval(-10))
            log.append("one", at: midnight)
            log.append("two", at: midnight.addingTimeInterval(3600))
            #expect(names(log) == ["ime-debug-2026-12-16.log", "ime-debug-2026-12-17.log"])
            #expect(text(log, "ime-debug-2026-12-16.log") == "23:59:55.250 before\n")
            #expect(text(log, "ime-debug-2026-12-17.log") == "00:00:05.250 one\n01:00:05.250 two\n")
            let attributes = try FileManager.default.attributesOfItem(atPath: log.directory.appendingPathComponent("ime-debug-2026-12-17.log").path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }
    }

    @Test func keepsSevenDays() throws {
        try withLog { log in
            for offset in 0..<10 { log.append("x", at: midnight.addingTimeInterval(Double(offset) * day)) }
            #expect(names(log) == (20...26).map { "ime-debug-2026-12-\($0).log" })
        }
    }

    @Test func prunesOldFilesOnTheFirstLineAndLeavesOthersAlone() throws {
        try withLog { log in
            try FileManager.default.createDirectory(at: log.directory, withIntermediateDirectories: true)
            for name in ["ime-debug.log", "ime-debug.previous.log", "ime-debug-2026-12-01.log", "ime-debug-2026-12-01.1.log",
                         "ime-debug-2030-01-01.log", "ime-debug-2026-12-11.log", "probe.log", "rime.rimelingo.INFO"] {
                try Data("old".utf8).write(to: log.directory.appendingPathComponent(name))
            }
            log.append("new", at: midnight)
            #expect(names(log) == ["ime-debug-2026-12-11.log", "ime-debug-2026-12-17.log", "probe.log", "rime.rimelingo.INFO"])
        }
    }

    @Test func removesEverythingWhenTurnedOff() throws {
        try withLog { log in
            log.append("x", at: midnight)
            for name in ["ime-debug.log", "probe.log"] { try Data("old".utf8).write(to: log.directory.appendingPathComponent(name)) }
            log.removeAll()
            #expect(names(log) == ["probe.log"])
        }
    }

    @Test func boundsADay() throws {
        try withLog(maximumBytes: 30) { log in
            for line in ["a", "b", "c", "d", "e"] { log.append(line, at: midnight) }
            #expect(text(log, "ime-debug-2026-12-17.log") == "00:00:05.250 e\n")
            #expect(text(log, "ime-debug-2026-12-17.1.log") == "00:00:05.250 c\n00:00:05.250 d\n")
        }
    }
}
