public import Foundation

// What the input method and the helper process that holds a translation model say to each
// other: one JSON object per line, commands on the helper's standard input and replies on
// its standard output. The helper ends when its input is closed.

/// Translate `prompt`, or stop working on `id` when there is none.
public struct TranslationHelperCommand: Sendable, Codable, Equatable {
    public var id: UInt64
    public var prompt: String?

    public init(id: UInt64, prompt: String? = nil) {
        self.id = id
        self.prompt = prompt
    }
}

/// The end of one request. The first reply has the id 0: the model is loaded, or is not.
public struct TranslationHelperReply: Sendable, Codable, Equatable {
    public enum Failure: String, Sendable, Codable {
        /// The file is damaged or there is not enough memory. The helper ends.
        case modelNotLoaded
        case promptTooLong
        /// The model failed, or did not come to an end.
        case failed
        case cancelled
    }

    public var id: UInt64
    public var text: String?
    public var failure: Failure?

    public init(id: UInt64, text: String) {
        self.id = id
        self.text = text
    }

    public init(id: UInt64, failure: Failure) {
        self.id = id
        self.failure = failure
    }

    public static let ready = TranslationHelperReply(id: 0, text: "")
}

/// Cuts a byte stream into the lines of the protocol. JSON escapes line feeds, so one ends
/// a message and nothing else does (U+2028 and the like are part of it).
public struct TranslationHelperLines: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func append<Message: Decodable>(_ data: Data, as type: Message.Type) -> [Message] {
        pending.append(data)
        var messages: [Message] = []
        while let end = pending.firstIndex(of: 0x0A) {
            if let message = try? JSONDecoder().decode(type, from: pending[pending.startIndex..<end]) { messages.append(message) }
            pending.removeSubrange(pending.startIndex...end)
        }
        return messages
    }

    public static func encode(_ message: some Encodable) throws -> Data { try JSONEncoder().encode(message) + [0x0A] }
}
