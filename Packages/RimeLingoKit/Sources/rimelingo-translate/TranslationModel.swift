import Foundation
import RimeLingoCore
import llama

/// One loaded GGUF model with one conversation. The text two requests have in common stays
/// in the context, so while a draft grows only its new part is read again.
final class TranslationModel {
    /// The longest selection (2000 characters) and its translation fit, except in scripts that take
    /// several tokens a character, like Thai. Twice the length would cost another half gigabyte.
    private static let contextLength: Int32 = 4096
    /// Tokens read between two looks at the cancellation.
    private static let batchLength = 512

    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocabulary: OpaquePointer
    private let batch: OpaquePointer
    private let head: [llama_token]
    private let tail: [llama_token]
    /// What the context holds, in order.
    private var held: [llama_token] = []

    /// Nil when the file is not a model this build knows, or does not fit into memory.
    init?(path: String, head: String, tail: String) {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
        guard let model = llama_model_load_from_file(path, llama_model_default_params()) else { return nil }
        var parameters = llama_context_default_params()
        parameters.n_ctx = UInt32(Self.contextLength)
        parameters.n_batch = UInt32(Self.batchLength)
        parameters.n_ubatch = UInt32(Self.batchLength)
        // The GPU does the work; the CPU only hands it over.
        parameters.n_threads = 4
        parameters.n_threads_batch = 4
        guard let context = llama_init_from_model(model, parameters) else {
            llama_model_free(model)
            return nil
        }
        guard let vocabulary = llama_model_get_vocab(model), let batch = llama_batch_ext_init(context) else {
            llama_free(context)
            llama_model_free(model)
            return nil
        }
        self.model = model
        self.context = context
        self.vocabulary = vocabulary
        self.batch = batch
        self.head = Self.tokens(head, special: true, vocabulary)
        self.tail = Self.tokens(tail, special: true, vocabulary)
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
        llama_backend_free()
    }

    /// Reads the fixed part of a request ahead of the first one, which also makes the
    /// system bring the model into memory.
    func warmUp() {
        guard read(head) != nil else { return }
        _ = next()
    }

    /// The most likely translation: the same text always gives the same one, so what is on
    /// screen does not change while the user reads it.
    func reply(to prompt: String, isCancelled: () -> Bool) -> Result<String, HelperError> {
        let body = Self.tokens(prompt, special: false, vocabulary)
        let request = head + body + tail
        // Chinese takes one token for one or two characters, Burmese several for one. A translation
        // that is longer than that has started to repeat itself.
        let room = Int(Self.contextLength) - request.count
        let limit = min(body.count * 12 + 64, room)
        guard limit > body.count / 2 else { return .failure(.init(.promptTooLong)) }

        let common = zip(held, request).prefix { $0 == $1 }.count
        // The last token is always read again: its result is what the first word is taken from.
        let kept = min(common, request.count - 1)
        if kept < held.count {
            if llama_memory_seq_rm(llama_get_memory(context), 0, Int32(kept), -1) {
                held.removeSubrange(kept...)
            } else {
                llama_memory_clear(llama_get_memory(context), true)
                held = []
            }
        }
        var rest = request[held.count...]
        while !rest.isEmpty {
            if isCancelled() { return .failure(.init(.cancelled)) }
            guard read(rest.prefix(Self.batchLength)) != nil else { return .failure(.init(.failed)) }
            rest = rest.dropFirst(Self.batchLength)
        }

        var bytes: [UInt8] = []
        while true {
            if isCancelled() { return .failure(.init(.cancelled)) }
            let token = next()
            if llama_vocab_is_eog(vocabulary, token) { return .success(String(decoding: bytes, as: UTF8.self)) }
            // The end may follow the last word there is room for.
            guard held.count < request.count + limit else { return .failure(.init(limit == room ? .promptTooLong : .failed)) }
            bytes += piece(token)
            guard read([token]) != nil else { return .failure(.init(.failed)) }
        }
    }

    /// Adds tokens to the context. Nil when the model fails; the context is empty then.
    private func read(_ tokens: some Collection<llama_token>) -> Void? {
        llama_batch_ext_clear(batch)
        var position = llama_pos(held.count)
        var isComplete = true
        for token in tokens {
            let index = llama_batch_ext_add_token(batch, 0, token)
            isComplete = isComplete && index >= 0 && llama_batch_ext_set_pos(batch, index, &position)
            position += 1
        }
        // Only what follows the last token is asked for.
        isComplete = isComplete && llama_batch_ext_set_output_logits(batch, Int32(tokens.count) - 1, true)
        guard isComplete, llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else {
            llama_memory_clear(llama_get_memory(context), true)
            held = []
            return nil
        }
        held += tokens
        return ()
    }

    /// The most likely token after what the context holds.
    private func next() -> llama_token {
        let count = Int(llama_vocab_n_tokens(vocabulary))
        guard let logits = llama_get_logits_ith(context, -1) else { return llama_vocab_eos(vocabulary) }
        var best = 0
        for index in 1..<count where logits[index] > logits[best] { best = index }
        return llama_token(best)
    }

    /// A token may be a part of a character only.
    private func piece(_ token: llama_token) -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: 64)
        var length = llama_token_to_piece(vocabulary, token, &buffer, Int32(buffer.count), 0, false)
        if length < 0 {
            buffer = [CChar](repeating: 0, count: Int(-length))
            length = llama_token_to_piece(vocabulary, token, &buffer, Int32(buffer.count), 0, false)
        }
        return buffer.prefix(Int(max(length, 0))).map(UInt8.init(bitPattern:))
    }

    /// `special`: the text may contain the model's control tokens. What the user wrote never
    /// does: there they are plain text.
    private static func tokens(_ text: String, special: Bool, _ vocabulary: OpaquePointer) -> [llama_token] {
        var tokens = [llama_token](repeating: 0, count: text.utf8.count + 8)
        let count = llama_tokenize(vocabulary, text, Int32(text.utf8.count), &tokens, Int32(tokens.count), false, special)
        return Array(tokens.prefix(Int(max(count, 0))))
    }
}

struct HelperError: Error {
    let failure: TranslationHelperReply.Failure

    init(_ failure: TranslationHelperReply.Failure) { self.failure = failure }
}
