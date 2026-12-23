public import Foundation

/// The log files librime writes into the log folder by itself
/// (`rime.<name>.<host>.<user>.log.<LEVEL>.<date>-<time>.<pid>.log`), with one
/// `rime.<name>.<LEVEL>` link per level. It never removes them, so this keeps them to the
/// same seven days as the input method's own log. Other files are left alone.
public struct EngineLogFiles: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    /// Removes files last written more than the kept days ago. The newest file of each
    /// level stays, as does one whose process still runs: a quiet engine may not have
    /// written for longer than that and still has it open.
    public func prune(now: Date = Date(), isRunning: (Int32) -> Bool = Self.isRunning) {
        let files = FileManager.default
        let cutoff = now.addingTimeInterval(-Double(DebugLogFiles.keptDays) * 24 * 60 * 60)
        let names = (try? files.contentsOfDirectory(atPath: directory.path)) ?? []
        var levels: [String: [(url: URL, modified: Date, pid: Int32)]] = [:]
        var links: [URL] = []
        for name in names {
            let url = directory.appendingPathComponent(name)
            guard let attributes = try? files.attributesOfItem(atPath: url.path),
                  let type = attributes[.type] as? FileAttributeType else { continue }
            if type == .typeSymbolicLink {
                if name.range(of: #"^rime\..+\.(INFO|WARNING|ERROR|FATAL)$"#, options: .regularExpression) != nil { links.append(url) }
            } else if type == .typeRegular, let file = Self.parse(name), let modified = attributes[.modificationDate] as? Date {
                levels[file.level, default: []].append((url, modified, file.pid))
            }
        }
        for group in levels.values {
            for file in group.sorted(by: { $0.modified > $1.modified }).dropFirst()
            where file.modified < cutoff && !isRunning(file.pid) {
                try? files.removeItem(at: file.url)
            }
        }
        // A link whose file is gone says nothing.
        for link in links where !files.fileExists(atPath: link.path) { try? files.removeItem(at: link) }
    }

    public static func isRunning(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    /// The program and severity of an engine log file, and the process that wrote it.
    private static func parse(_ name: String) -> (level: String, pid: Int32)? {
        let pattern = /^(rime\.[^.]+)\..*log\.(INFO|WARNING|ERROR|FATAL)\.[0-9]{8}-[0-9]{6}\.([0-9]+)(\.log)?$/
        guard let match = name.wholeMatch(of: pattern), let pid = Int32(match.3) else { return nil }
        return ("\(match.1) \(match.2)", pid)
    }
}
