import CryptoKit
public import Foundation

/// The downloaded translation models: one directory with one file per model. A download that
/// was stopped stays beside them as `<file>.part` and is continued later.
public struct LocalTranslationModelStore: Sendable {
    public enum State: Sendable, Equatable {
        case absent
        /// Bytes received so far.
        case partial(Int64)
        case ready
    }

    public struct Progress: Sendable, Equatable {
        public enum Phase: Sendable, Equatable {
            /// Reading again what an earlier download left.
            case checking
            case receiving
        }

        public var phase: Phase
        public var completed: Int64
        public var total: Int64

        public init(phase: Phase, completed: Int64, total: Int64) {
            self.phase = phase
            self.completed = completed
            self.total = total
        }
    }

    public enum DownloadError: Error, Sendable, Equatable {
        /// Bytes missing on the volume.
        case noSpace(Int64)
        /// None of the sources could be reached, or the connection broke off again and again.
        case connection
        case server(Int)
        /// What arrived is not the file asked for.
        case damaged
        case notWritable
        /// Another process is downloading the same file.
        case busy

        /// Short reason for Settings.
        public var message: String {
            switch self {
            case let .noSpace(bytes): "磁盘空间不够，还差 \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
            case .connection: "下载中断：连不上下载服务器。已下载的部分会保留"
            case let .server(status): "下载失败：服务器返回 \(status)"
            case .damaged: "下载的文件不完整，请重新下载"
            case .notWritable: "无法写入模型文件"
            case .busy: "这个模型正在另一个设置窗口里下载"
            }
        }
    }

    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public init(paths: RimeLingoPaths = .standard) { self.init(directory: paths.modelsDir) }

    public func file(of model: LocalTranslationModel) -> URL { directory.appendingPathComponent(model.fileName) }

    func partialFile(of model: LocalTranslationModel) -> URL { directory.appendingPathComponent(model.fileName + ".part") }

    /// The content was verified when it was downloaded; from then on the size is enough.
    public func state(of model: LocalTranslationModel) -> State {
        if Self.size(of: file(of: model)) == model.byteCount { return .ready }
        let received = Self.size(of: partialFile(of: model)) ?? 0
        return received > 0 ? .partial(received) : .absent
    }

    /// The file and whatever an unfinished download left.
    public func delete(_ model: LocalTranslationModel) throws {
        for url in [file(of: model), partialFile(of: model)] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Download

    /// Downloads and verifies the file, continuing where an earlier download stopped.
    /// Throws `CancellationError` when the calling task is cancelled and `DownloadError`
    /// otherwise; what was received is kept in both cases, unless it is damaged.
    public func download(
        _ model: LocalTranslationModel, configuration: URLSessionConfiguration = Self.configuration,
        progress: @escaping @Sendable (Progress) -> Void
    ) async throws {
        guard state(of: model) != .ready else { return }
        try prepareDirectory()
        let partial = try PartialModelFile(url: partialFile(of: model), model: model) {
            progress(Progress(phase: .checking, completed: $0, total: model.byteCount))
        }
        try checkSpace(for: model.byteCount - partial.count)

        // The next source takes over when one gives nothing at all or a file with other
        // content; one that broke off is asked again. The files are identical, so any of them
        // can continue any other.
        var source = 0, fruitless = 0, damaged = 0
        var failure = DownloadError.connection
        while true {
            try Task.checkCancellation()
            if partial.count == model.byteCount {
                if try partial.finish(movingTo: file(of: model)) { return }
                damaged += 1
                source += 1
                guard damaged < model.sources.count else {
                    partial.discard()
                    throw DownloadError.damaged
                }
                try partial.restart()
            }
            guard fruitless < model.sources.count else { throw failure }
            let before = partial.count
            do {
                try await ModelTransfer(partial: partial) {
                    progress(Progress(phase: .receiving, completed: $0, total: model.byteCount))
                }.run(from: model.sources[source % model.sources.count], configuration: configuration)
            } catch let error as DownloadError {
                if error == .notWritable { throw error }
                failure = error
            }
            if partial.count == model.byteCount { continue }
            if partial.count > before {
                fruitless = 0
                try await Task.sleep(for: .seconds(1))
            } else {
                fruitless += 1
                source += 1
            }
        }
    }

    /// Nothing of a download is worth a cache or cookies. A source that stays silent gives
    /// way to the next one.
    public static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        return configuration
    }

    /// Kept out of Time Machine: the files can be downloaded again.
    private func prepareDirectory() throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var url = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch { throw DownloadError.notWritable }
    }

    /// Leaves a gigabyte free for everything else.
    private func checkSpace(for bytes: Int64) throws {
        guard let free = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage else { return }
        let missing = bytes + 1_000_000_000 - free
        if missing > 0 { throw DownloadError.noSpace(missing) }
    }

    private static func size(of url: URL) -> Int64? {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
    }
}

/// The file a download is written to, with the hash of its content so far.
/// Not synchronised: used by the download, or by the one transfer it waits for.
private final class PartialModelFile: @unchecked Sendable {
    private let url: URL
    private let model: LocalTranslationModel
    private let handle: FileHandle
    private var hasher = SHA256()
    private(set) var count: Int64 = 0

    var total: Int64 { model.byteCount }

    /// Reads what is there already.
    init(url: URL, model: LocalTranslationModel, progress: (Int64) -> Void) throws {
        self.url = url
        self.model = model
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forUpdating: url) else { throw LocalTranslationModelStore.DownloadError.notWritable }
        self.handle = handle
        // Two processes writing the same file would each verify what they received, not what is
        // there. The lock belongs to the file, so the path has to lead to it still: it does not
        // after the other process finished.
        guard flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0, Self.isSameFile(handle, url) else {
            throw LocalTranslationModelStore.DownloadError.busy
        }
        while true {
            try Task.checkCancellation()
            let length = autoreleasepool { () -> Int in
                guard let data = try? handle.read(upToCount: 1 << 23), !data.isEmpty else { return 0 }
                hasher.update(data: data)
                return data.count
            }
            guard length > 0 else { break }
            count += Int64(length)
            progress(count)
        }
        if count > total { try restart() }
    }

    func append(_ data: Data) throws {
        guard count + Int64(data.count) <= total else { throw LocalTranslationModelStore.DownloadError.damaged }
        do { try handle.write(contentsOf: data) } catch { throw LocalTranslationModelStore.DownloadError.notWritable }
        hasher.update(data: data)
        count += Int64(data.count)
    }

    func restart() throws {
        do {
            try handle.truncate(atOffset: 0)
            try handle.seek(toOffset: 0)
        } catch { throw LocalTranslationModelStore.DownloadError.notWritable }
        hasher = SHA256()
        count = 0
    }

    /// Verifies the content and gives the file its name. False when it is another file.
    func finish(movingTo destination: URL) throws -> Bool {
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == model.sha256 else { return false }
        // On the disk before it has the name that says it is complete. The lock is held until
        // the end of the download.
        guard (try? handle.synchronize()) != nil, Self.isSameFile(handle, url), rename(url.path, destination.path) == 0
        else { throw LocalTranslationModelStore.DownloadError.notWritable }
        return true
    }

    func discard() { try? FileManager.default.removeItem(at: url) }

    private static func isSameFile(_ handle: FileHandle, _ url: URL) -> Bool {
        var open = stat(), named = stat()
        return fstat(handle.fileDescriptor, &open) == 0 && stat(url.path, &named) == 0
            && open.st_ino == named.st_ino && open.st_dev == named.st_dev
    }
}

/// One request for the rest of a file. Everything after `run` happens on the session's
/// serial delegate queue.
private final class ModelTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private typealias DownloadError = LocalTranslationModelStore.DownloadError

    private let partial: PartialModelFile
    private let progress: (Int64) -> Void
    private var continuation: CheckedContinuation<Void, any Error>?
    /// Set when the transfer is over before anybody waits for it.
    private var result: Result<Void, any Error>?
    /// Why the transfer was ended from here.
    private var failure: DownloadError?
    private var reported = ContinuousClock.now

    init(partial: PartialModelFile, progress: @escaping @Sendable (Int64) -> Void) {
        self.partial = partial
        self.progress = progress
    }

    func run(from url: URL, configuration: URLSessionConfiguration) async throws {
        var request = URLRequest(url: url)
        if partial.count > 0 { request.setValue("bytes=\(partial.count)-", forHTTPHeaderField: "Range") }
        // A compressed reply would have no length to compare.
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        defer { session.finishTasksAndInvalidate() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.delegateQueue.addOperation { [self] in
                    if let result { return continuation.resume(with: result) }
                    self.continuation = continuation
                    progress(partial.count)
                    task.resume()
                }
            }
        } onCancel: {
            // Also before `resume`: the task may then be over before the continuation is there.
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        do {
            guard let http = response as? HTTPURLResponse else { throw DownloadError.connection }
            switch http.statusCode {
            case 206:
                guard http.value(forHTTPHeaderField: "Content-Range") == "bytes \(partial.count)-\(partial.total - 1)/\(partial.total)" else {
                    throw DownloadError.damaged
                }
            case 200:
                // The whole file, whatever was asked for.
                guard http.expectedContentLength == partial.total else { throw DownloadError.damaged }
                if partial.count > 0 { try partial.restart() }
            default:
                throw DownloadError.server(http.statusCode)
            }
            completionHandler(.allow)
        } catch {
            failure = error as? DownloadError
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            try partial.append(data)
        } catch {
            failure = error as? DownloadError
            return dataTask.cancel()
        }
        let now = ContinuousClock.now
        if now - reported > .milliseconds(200) || partial.count == partial.total {
            reported = now
            progress(partial.count)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let result: Result<Void, any Error> = if let failure {
            .failure(failure)
        } else if let error {
            .failure((error as? URLError)?.code == .cancelled ? CancellationError() : DownloadError.connection)
        } else {
            // One that ends early is asked for the rest by the download.
            .success(())
        }
        self.result = result
        continuation?.resume(with: result)
        continuation = nil
    }
}
