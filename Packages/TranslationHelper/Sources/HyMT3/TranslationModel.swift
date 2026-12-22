public import Foundation
import MLX

/// One loaded model with one conversation. The text two requests have in common stays in the
/// caches, so while a draft grows only its new part is read again.
///
/// Belongs to the thread that made it: MLX keeps its queues per thread.
public final class TranslationModel {
    public enum Failure: Error, Equatable {
        case promptTooLong
        /// The model failed, or did not come to an end.
        case failed
        case cancelled
    }

    /// The longest selection (2000 characters) and its translation fit. The caches grow with the
    /// text, so nothing is taken for it in advance.
    private static let contextLength = 8192
    /// Tokens read between two looks at the cancellation.
    private static let batchLength = 512

    private let network: Network
    private let tokenizer: Tokenizer
    private let ends: Set<Int32>
    private let head: [Int32]
    private let tail: [Int32]
    private let caches: [Cache]
    /// What the caches hold, in order.
    private var held: [Int32] = []
    private var residency: WiredMemoryTicket?

    /// `head` and `tail`: the model's chat format around the only message of a request.
    public init(directory: URL, head: String, tail: String) throws {
        // For `stayResident`: asked once, the system lets go of the memory after a pause all the
        // same. MLX reads this when it is first used, and then asks again every second.
        setenv("MLX_METAL_RESIDENCY_REFRESH_INTERVAL_MS", "1000", 1)
        // Buffers kept for reuse. The answer is the same speed with much less than the default,
        // which is most of the memory there is.
        Memory.cacheLimit = 256 << 20
        let configuration = try Configuration(contentsOf: directory.appendingPathComponent("config.json"))
        (network, tokenizer) = try withError {
            // The published 4-bit files of the mixture have 8 bits outside the experts. Those parts are
            // read for every token, so that costs a quarter of the speed; blind comparisons found the
            // translations no better for it.
            let weights = try Weights(directory: directory, bits: configuration.modelType == .mixture ? 4 : 8)
            let network = try Network(configuration, weights: weights)
            // The disk is busy with the weights while the tokenizer is prepared.
            asyncEval(weights.all)
            let tokenizer = try Tokenizer(contentsOf: directory.appendingPathComponent("tokenizer.json"))
            eval(weights.all)
            return (network, tokenizer)
        }
        ends = configuration.eosTokenId.ids
        self.head = tokenizer.encodeTemplate(head)
        self.tail = tokenizer.encodeTemplate(tail)
        caches = (0..<network.layerCount).map { _ in Cache() }
    }

    /// Reads the fixed part of a request ahead of the first one, which also has the kernels prepared.
    public func warmUp() {
        _ = reply(to: "", limit: 1) { false }
    }

    /// Keeps the model where the GPU can use it at once. Otherwise the system takes it back after
    /// two seconds without work, and the next request waits for all of it to be mapped again:
    /// half as long again for a short sentence with the largest model. Other applications cannot
    /// have the memory meanwhile, so this is for the time the model is in use.
    public func stayResident(_ isOn: Bool) {
        guard isOn != (residency != nil) else { return }
        let ticket = residency ?? WiredMemoryTicket(size: GPU.maxRecommendedWorkingSetBytes() ?? 0, policy: WiredSumPolicy())
        residency = isOn ? ticket : nil
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            _ = isOn ? await ticket.start() : await ticket.end()
            done.signal()
        }
        done.wait()
    }

    /// The most likely translation: the same text always gives the same one, so what is on
    /// screen does not change while the user reads it.
    public func reply(to prompt: String, isCancelled: () -> Bool) -> Result<String, Failure> {
        reply(to: prompt, limit: nil, isCancelled: isCancelled)
    }

    private func reply(to prompt: String, limit: Int?, isCancelled: () -> Bool) -> Result<String, Failure> {
        do {
            return .success(try withError { error in try translate(prompt, limit: limit, isCancelled: isCancelled, check: error.check) })
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            forget(after: 0)
            return .failure(.failed)
        }
    }

    private func translate(_ prompt: String, limit: Int?, isCancelled: () -> Bool, check: () throws -> Void) throws -> String {
        let body = tokenizer.encode(prompt)
        let request = head + body + tail
        // Chinese takes one token for one or two characters, Burmese several for one. A translation
        // that is longer than that has started to repeat itself.
        let room = Self.contextLength - request.count
        let limit = limit ?? min(body.count * 12 + 64, room)
        guard limit > body.count / 2 else { throw Failure.promptTooLong }

        // The last token is always read again: its result is what the first word is taken from.
        forget(after: min(zip(held, request).prefix { $0 == $1 }.count, request.count - 1))
        var rest = request[held.count...]
        var next = MLXArray(0)
        while !rest.isEmpty {
            if isCancelled() { throw Failure.cancelled }
            next = network(MLXArray(Array(rest.prefix(Self.batchLength))), caches: caches)
            eval([next] + caches.flatMap(\.arrays))
            try check()
            held += rest.prefix(Self.batchLength)
            rest = rest.dropFirst(Self.batchLength)
        }

        // The GPU works on the token after the one that is looked at here. The caches are ahead
        // by one then, which `forget` puts right.
        defer { forget(after: held.count) }
        var bytes: [UInt8] = []
        while true {
            if isCancelled() { throw Failure.cancelled }
            let following = network(next, caches: caches)
            asyncEval([following])
            let token = next.item(Int32.self)
            try check()
            if ends.contains(token) { break }
            // The end may follow the last word there is room for.
            guard held.count < request.count + limit else { throw limit == room ? Failure.promptTooLong : .failed }
            held.append(token)
            bytes += tokenizer.bytes(of: token)
            next = following
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func forget(after count: Int) {
        held.removeSubrange(min(count, held.count)...)
        for cache in caches { cache.count = min(count, cache.count) }
    }
}
