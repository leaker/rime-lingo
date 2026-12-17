public import Foundation

/// The files behind the debug log: one per local day (`ime-debug-2026-12-17.log`), the last
/// seven days kept. A day is bounded in size too: a full file is set aside once, so at
/// least the latest `maximumBytes` of the day survive.
public struct DebugLogFiles: Sendable {
    /// Today and the six days before it.
    public static let keptDays = 7

    public let directory: URL
    /// A file of this size is set aside and a new one started.
    public let maximumBytes: UInt64
    private let calendar: Calendar
    private var currentDay: String?

    public init(directory: URL, maximumBytes: UInt64 = 5 * 1024 * 1024, timeZone: TimeZone = .autoupdatingCurrent) {
        self.directory = directory
        self.maximumBytes = maximumBytes
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    /// Appends one line, stamped with the local time of `date`. The first line of a day
    /// removes what is older than the kept days. A log that cannot be written is not an error.
    public mutating func append(_ message: String, at date: Date) {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        let day = Self.padded(parts.year, 4) + "-" + Self.padded(parts.month, 2) + "-" + Self.padded(parts.day, 2)
        if day != currentDay {
            currentDay = day
            prune(now: date)
        }
        let time = [parts.hour, parts.minute, parts.second].map { Self.padded($0, 2) }.joined(separator: ":")
        write("\(time).\(Self.padded((parts.nanosecond ?? 0) / 1_000_000, 3)) \(message)\n", day: day)
    }

    /// Removes the files of days no longer kept, and the single unbounded file of 0.2.6 and earlier.
    public func prune(now: Date) {
        remove { !keeps($0, now: now) }
    }

    /// Removes the whole log, when it is turned off.
    public func removeAll() { remove { _ in true } }

    private func remove(where condition: (String) -> Bool) {
        let files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: directory.path)) ?? [] where Self.isDebugLog(name) && condition(name) {
            try? files.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Whether `name` is a file of this log from one of the kept days.
    public func keeps(_ name: String, now: Date) -> Bool {
        guard Self.isDebugLog(name), let day = day(of: name),
              let age = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day else { return false }
        // In both directions: a clock that was once far ahead must not leave files for good.
        return abs(age) < Self.keptDays
    }

    /// Whether `name` is a file of this log, in the current or the earlier naming.
    public static func isDebugLog(_ name: String) -> Bool {
        name.range(of: #"^ime-debug(-[0-9]{4}-[0-9]{2}-[0-9]{2}(\.1)?|\.previous)?\.log$"#, options: .regularExpression) != nil
    }

    private func day(of name: String) -> Date? {
        guard let range = name.range(of: #"[0-9]{4}-[0-9]{2}-[0-9]{2}"#, options: .regularExpression) else { return nil }
        let numbers = name[range].split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2]))
    }

    private func write(_ line: String, day: String) {
        let files = FileManager.default
        let url = directory.appendingPathComponent("ime-debug-\(day).log")
        let size = (try? files.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if size >= maximumBytes {
            let aside = directory.appendingPathComponent("ime-debug-\(day).1.log")
            try? files.removeItem(at: aside)
            try? files.moveItem(at: url, to: aside)
        }
        let data = Data(line.utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            guard (try? handle.seekToEnd()) != nil else { return }
            try? handle.write(contentsOf: data)
        } else {
            try? files.createDirectory(at: directory, withIntermediateDirectories: true)
            // Which applications were used when is nobody else's business.
            files.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }

    private static func padded(_ number: Int?, _ width: Int) -> String {
        let digits = String(number ?? 0)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}
