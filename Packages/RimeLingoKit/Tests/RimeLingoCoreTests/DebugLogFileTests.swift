import Foundation
import RimeLingoCore
import Testing

struct DebugLogFileTests {
    private func withLog(maximumBytes: UInt64, _ body: (DebugLogFile) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // The folder does not exist yet: the first line creates it.
        try body(DebugLogFile(url: root.appendingPathComponent("ime-debug.log"), maximumBytes: maximumBytes))
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @Test func appendsLines() throws {
        try withLog(maximumBytes: 100) { log in
            log.append("one")
            log.append("two")
            #expect(text(log.url) == "one\ntwo\n")
            #expect(text(log.previousURL) == nil)
        }
    }

    @Test func keepsOnePredecessor() throws {
        try withLog(maximumBytes: 8) { log in
            #expect(log.previousURL.lastPathComponent == "ime-debug.previous.log")
            for line in ["aaa", "bbb", "ccc", "ddd", "eee"] { log.append(line) }
            #expect(text(log.url) == "eee\n")
            #expect(text(log.previousURL) == "ccc\nddd\n")
        }
    }

    @Test func dropsAFileWrittenBeforeThereWasALimit() throws {
        try withLog(maximumBytes: 8) { log in
            try FileManager.default.createDirectory(at: log.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try String(repeating: "x", count: 100).write(to: log.url, atomically: true, encoding: .utf8)
            log.append("new")
            #expect(text(log.url) == "new\n")
            #expect(text(log.previousURL) == nil)
        }
    }

    @Test func removesBothFiles() throws {
        try withLog(maximumBytes: 4) { log in
            log.append("aaa")
            log.append("bbb")
            #expect(text(log.previousURL) == "aaa\n")
            log.remove()
            #expect(text(log.url) == nil && text(log.previousURL) == nil)
        }
    }

    @Test func expiresAfterItsLifetime() {
        let start = Date(timeIntervalSince1970: 1_000_000_000)
        #expect(!DebugLogFile.hasExpired(since: start, now: start.addingTimeInterval(DebugLogFile.lifetime - 1)))
        #expect(DebugLogFile.hasExpired(since: start, now: start.addingTimeInterval(DebugLogFile.lifetime)))
        // The clock was far ahead when the log was turned on.
        #expect(DebugLogFile.hasExpired(since: start, now: start.addingTimeInterval(-DebugLogFile.lifetime)))
    }
}
