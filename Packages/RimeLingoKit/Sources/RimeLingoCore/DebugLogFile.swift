public import Foundation

/// The file behind the opt-in debug log. It is turned on for one investigation and easily
/// forgotten, so it is bounded twice: in size (the file and one predecessor) and in time
/// (the host turns the log off and removes it once `hasExpired`).
public struct DebugLogFile: Sendable {
    /// How long the log stays on after it was turned on.
    public static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    public let url: URL
    /// A file of this size is set aside and a new one started.
    public let maximumBytes: UInt64

    public init(url: URL, maximumBytes: UInt64 = 10 * 1024 * 1024) {
        self.url = url
        self.maximumBytes = maximumBytes
    }

    /// The file set aside last; the one before it is dropped.
    public var previousURL: URL {
        url.deletingPathExtension().appendingPathExtension("previous").appendingPathExtension(url.pathExtension)
    }

    /// Whether a log turned on at `start` is over. The distance counts in both directions:
    /// a clock that was set back must not keep the log on for good.
    public static func hasExpired(since start: Date, now: Date) -> Bool {
        abs(now.timeIntervalSince(start)) >= lifetime
    }

    /// Appends `line` and a line break. A log that cannot be written is not an error.
    public func append(_ line: String) {
        let files = FileManager.default
        let size = (try? files.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if size >= maximumBytes {
            try? files.removeItem(at: previousURL)
            // A file far over the limit was written before there was one: not worth keeping.
            if size >= 2 * maximumBytes {
                try? files.removeItem(at: url)
            } else {
                try? files.moveItem(at: url, to: previousURL)
            }
        }
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            guard (try? handle.seekToEnd()) != nil else { return }
            try? handle.write(contentsOf: data)
        } else {
            try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }

    /// Removes the log and its predecessor.
    public func remove() {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: previousURL)
    }
}
