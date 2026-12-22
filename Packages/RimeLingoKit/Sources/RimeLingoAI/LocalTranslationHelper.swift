public import Foundation
public import RimeLingoCore

/// The process that holds the local translation model (`rimelingo-translate`): started when
/// it is needed first, ended when it was not needed for a while, started again when it died.
/// It works on one request at a time, in the order they were made.
public actor LocalTranslationHelper {
    /// The one that is part of this application.
    public static let shared = LocalTranslationHelper(
        executable: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/rimelingo-translate"))

    private struct Running {
        let number: Int
        let process: Process
        let input: FileHandle
        let model: LocalTranslationModel
    }

    private let executable: URL
    private let idleLimit: Duration
    private let replyLimit: Duration
    private var running: Running?
    private var started = 0
    private var requests: [UInt64: CheckedContinuation<String, any Error>] = [:]
    private var lastRequest: UInt64 = 0
    private var idle: Task<Void, Never>?

    /// `replyLimit` is beyond the longest selection on the slowest Mac: a process that says
    /// nothing for so long is stuck.
    public init(executable: URL, idleLimit: Duration = .seconds(600), replyLimit: Duration = .seconds(300)) {
        self.executable = executable
        self.idleLimit = idleLimit
        self.replyLimit = replyLimit
    }

    /// Loads the model ahead of the first request.
    public func warmUp(_ model: LocalTranslationModel, directory: URL) {
        _ = try? run(model, directory: directory)
        startIdleTimer()
    }

    /// The model's reply to `prompt`. Throws `CancellationError` at once when the calling
    /// task is cancelled, and `TranslationFailure` otherwise.
    public func reply(to prompt: String, model: LocalTranslationModel, directory: URL) async throws -> String {
        try Task.checkCancellation()
        let helper = try run(model, directory: directory)
        idle?.cancel()
        lastRequest += 1
        let id = lastRequest
        let deadline = Task { [replyLimit] in
            guard (try? await Task.sleep(for: replyLimit)) != nil, requests[id] != nil else { return }
            ended(helper.number)
        }
        defer {
            deadline.cancel()
            if requests.isEmpty { startIdleTimer() }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                requests[id] = continuation
                send(TranslationHelperCommand(id: id, prompt: prompt), to: helper)
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    /// Ends the process and gives its memory back.
    public func stop() {
        idle?.cancel()
        guard let running else { return }
        ended(running.number)
    }

    /// Ends the process unless it holds this model.
    public func keepOnly(_ id: String) {
        if let running, running.model.id != id { stop() }
    }

    var processIdentifier: Int32? { running?.process.processIdentifier }

    // MARK: - Process

    private func run(_ model: LocalTranslationModel, directory: URL) throws -> Running {
        if let running {
            if running.model == model, running.process.isRunning { return running }
            ended(running.number)
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = [directory.path, model.promptHead, model.promptTail]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        // Writing to a process that died is an error here, not the end of the input method, and
        // writing to one that does not read never waits.
        let descriptor = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        do { try process.run() } catch { throw TranslationFailure.providerUnavailable }

        started += 1
        let running = Running(number: started, process: process, input: input.fileHandleForWriting, model: model)
        self.running = running
        let (chunks, chunk) = AsyncStream.makeStream(of: Data.self)
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard data.isEmpty else { return _ = chunk.yield(data) }
            handle.readabilityHandler = nil
            chunk.finish()
        }
        Task { [number = running.number] in
            var lines = TranslationHelperLines()
            for await data in chunks {
                for reply in lines.append(data, as: TranslationHelperReply.self) { received(reply, from: number) }
            }
            ended(number)
        }
        return running
    }

    private func received(_ reply: TranslationHelperReply, from number: Int) {
        guard running?.number == number else { return }
        // Loaded, or not: then the process ends by itself and takes every request with it.
        if reply.id == 0 {
            if reply.failure != nil { ended(number, failure: .providerUnavailable) }
            return
        }
        guard let request = requests.removeValue(forKey: reply.id) else { return }
        switch reply.failure {
        case nil: request.resume(returning: reply.text ?? "")
        case .promptTooLong: request.resume(throwing: TranslationFailure.sourceTooLong)
        case .cancelled: request.resume(throwing: CancellationError())
        case .modelNotLoaded, .failed: request.resume(throwing: TranslationFailure.requestFailed)
        }
    }

    /// One that is gone, or left so much unread that nothing more fits, is given up.
    private func send(_ command: TranslationHelperCommand, to helper: Running) {
        guard let line = try? TranslationHelperLines.encode(command) else { return ended(helper.number) }
        let isSent = line.withUnsafeBytes { bytes in
            var rest = bytes[...]
            while !rest.isEmpty {
                let count = write(helper.input.fileDescriptor, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count)
                if count > 0 { rest = rest.dropFirst(count) } else if errno != EINTR { return false }
            }
            return true
        }
        if !isSent { ended(helper.number) }
    }

    /// The process is given up or gone, and nothing it still says counts. It has nothing to
    /// save, so it is not asked: its memory is needed for the next model.
    private func ended(_ number: Int, failure: TranslationFailure = .requestFailed) {
        guard let running, running.number == number else { return }
        self.running = nil
        try? running.input.close()
        if running.process.isRunning { kill(running.process.processIdentifier, SIGKILL) }
        let abandoned = requests.values
        requests = [:]
        for request in abandoned { request.resume(throwing: failure) }
    }

    private func cancel(_ id: UInt64) {
        guard let request = requests.removeValue(forKey: id) else { return }
        request.resume(throwing: CancellationError())
        if let running { send(TranslationHelperCommand(id: id), to: running) }
    }

    private func startIdleTimer() {
        idle?.cancel()
        idle = Task { [idleLimit] in
            try? await Task.sleep(for: idleLimit)
            if !Task.isCancelled, requests.isEmpty { stop() }
        }
    }
}
