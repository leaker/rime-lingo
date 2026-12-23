import Foundation
import RimeLingoCore
import Testing

struct EngineLogFilesTests {
    private let now = Date(timeIntervalSince1970: 1_797_433_205)
    private let day: TimeInterval = 24 * 60 * 60

    private func name(_ level: String, _ stamp: String, pid: Int = 123) -> String {
        "rime.rimelingo.example-host.alice.log.\(level).\(stamp)-000000.\(pid).log"
    }

    @Test func removesOldEngineLogsAndKeepsWhatMayBeInUse() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        func write(_ name: String, daysAgo: Double) throws {
            let url = root.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            try files.setAttributes([.modificationDate: now.addingTimeInterval(-daysAgo * day)], ofItemAtPath: url.path)
        }
        try write(name("INFO", "20261101"), daysAgo: 40)
        try write(name("INFO", "20261212"), daysAgo: 8)
        try write(name("INFO", "20261214"), daysAgo: 6)
        // The only error file, however old, is the newest of its level.
        try write(name("ERROR", "20261101"), daysAgo: 40)
        // Older than another file of its level, but its process is still running.
        try write(name("WARNING", "20261102", pid: 77), daysAgo: 39)
        try write(name("WARNING", "20261103"), daysAgo: 38)
        try write("notes.log", daysAgo: 40)
        try write("ime-debug-2026-11-01.log", daysAgo: 40)
        try files.createSymbolicLink(atPath: root.appendingPathComponent("rime.rimelingo.INFO").path,
                                     withDestinationPath: name("INFO", "20261214"))
        try files.createSymbolicLink(atPath: root.appendingPathComponent("rime.rimelingo.FATAL").path,
                                     withDestinationPath: name("FATAL", "20261001"))

        EngineLogFiles(directory: root).prune(now: now) { $0 == 77 }

        #expect(Set(try files.contentsOfDirectory(atPath: root.path)) == [
            name("INFO", "20261214"), name("ERROR", "20261101"), name("WARNING", "20261102", pid: 77),
            name("WARNING", "20261103"), "notes.log", "ime-debug-2026-11-01.log", "rime.rimelingo.INFO"])
    }
}
