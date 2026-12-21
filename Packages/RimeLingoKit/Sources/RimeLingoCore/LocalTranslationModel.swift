public import Foundation

/// A translation model that runs on this Mac: Tencent's Hy-MT3 in its official GGUF files.
/// The file is pinned by its SHA-256, so it is the same wherever it is downloaded from.
public struct LocalTranslationModel: Sendable, Equatable, Identifiable {
    /// The value stored in `RimeLingoFeatures.translationModel`.
    public let id: String
    public let name: String
    /// What to expect of it, for Settings.
    public let summary: String
    public let fileName: String
    public let byteCount: Int64
    public let sha256: String
    /// Where the file can be fetched, in the order tried. Hugging Face cannot be reached
    /// from everywhere; ModelScope has the same files.
    public let sources: [URL]
    /// Physical memory in GB below which the model does not fit beside other applications.
    public let minimumMemory: Int
    /// Physical memory in GB from which it is the one to recommend.
    public let recommendedMemory: Int
    /// The model's chat format around the only message of a request.
    public let promptHead: String
    public let promptTail: String

    /// Best translation first.
    public static let all = [large, medium, small]

    public static let large = LocalTranslationModel(
        id: "hy-mt3-30b-a3b", name: "Hy-MT3 30B", summary: "最准，比 7B 快",
        repository: "Hy-MT3-30B-A3B-GGUF", revision: "f42e8581c94e4d1b2259d6171fa199a7fae56edd",
        fileName: "Hy-MT3-30B-A3B-Q4_K_M.gguf", byteCount: 19_502_694_048,
        sha256: "6e301af0e6d374ff16953dd61665c53e2993ef0b439e2d5ee28f1b6f6570bfea",
        minimumMemory: 36, recommendedMemory: 48,
        promptHead: "<｜hy_begin▁of▁sentence｜><｜reasoning_mode｜>reasoning_effort:no_think<｜hy_User｜>",
        promptTail: "<｜hy_Assistant｜><think></think>")

    public static let medium = LocalTranslationModel(
        id: "hy-mt3-7b", name: "Hy-MT3 7B", summary: "准确率和占用较均衡",
        repository: "Hy-MT3-7B-GGUF", revision: "4447cb3fa166b0a9b7219fe942a7fa979ac46423",
        fileName: "Hy-MT3-7B-Q4_K_M.gguf", byteCount: 5_145_531_232,
        sha256: "e08a5098918c6615e1a84fbe714637237bfdc832e17761bdde4bb65878eb17c9",
        minimumMemory: 16, recommendedMemory: 16,
        promptHead: "<|startoftext|>",
        promptTail: "<|extra_0|>")

    public static let small = LocalTranslationModel(
        id: "hy-mt3-1.8b", name: "Hy-MT3 1.8B", summary: "占用最小，也最快，准确率明显低一些",
        repository: "Hy-MT3-1.8B-GGUF", revision: "02969629feae5b30a9c084179517a5de188f8862",
        fileName: "Hy-MT3-1.8B-Q8_0.gguf", byteCount: 1_908_528_448,
        sha256: "03e246991a57d31fe01ac203331e032eabd327ffd0098e570411b811f6119af8",
        minimumMemory: 8, recommendedMemory: 8,
        promptHead: "<｜hy_begin▁of▁sentence｜><｜hy_User｜>",
        promptTail: "<｜hy_Assistant｜>")

    private init(id: String, name: String, summary: String, repository: String, revision: String, fileName: String,
                 byteCount: Int64, sha256: String, minimumMemory: Int, recommendedMemory: Int,
                 promptHead: String, promptTail: String) {
        self.init(
            id: id, name: name, summary: summary, fileName: fileName, byteCount: byteCount, sha256: sha256,
            sources: [
                "https://huggingface.co/tencent/\(repository)/resolve/\(revision)/\(fileName)",
                "https://modelscope.cn/models/Tencent-Hunyuan/\(repository)/resolve/master/\(fileName)"
            ].compactMap(URL.init(string:)),
            minimumMemory: minimumMemory, recommendedMemory: recommendedMemory,
            promptHead: promptHead, promptTail: promptTail)
    }

    init(id: String, name: String, summary: String, fileName: String, byteCount: Int64, sha256: String, sources: [URL],
         minimumMemory: Int, recommendedMemory: Int, promptHead: String, promptTail: String) {
        self.id = id
        self.name = name
        self.summary = summary
        self.fileName = fileName
        self.byteCount = byteCount
        self.sha256 = sha256
        self.sources = sources
        self.minimumMemory = minimumMemory
        self.recommendedMemory = recommendedMemory
        self.promptHead = promptHead
        self.promptTail = promptTail
    }

    public static func model(id: String) -> LocalTranslationModel? { all.first { $0.id == id } }

    /// The best model for a Mac with this much memory (bytes).
    public static func recommended(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> LocalTranslationModel {
        all.first { $0.recommendedMemory <= gigabytes(memory) } ?? small
    }

    public func fits(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        Self.gigabytes(memory) >= minimumMemory
    }

    private static func gigabytes(_ bytes: UInt64) -> Int { Int(bytes >> 30) }
}
