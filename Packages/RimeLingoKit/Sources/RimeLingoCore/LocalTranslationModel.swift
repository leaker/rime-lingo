public import Foundation

/// A translation model that runs on this Mac: Tencent's Hy-MT3, converted for MLX by Xylolabs.
/// The files are pinned by their SHA-256, so they are the same wherever they come from.
public struct LocalTranslationModel: Sendable, Equatable, Identifiable {
    public struct File: Sendable, Equatable {
        public let name: String
        public let byteCount: Int64
        public let sha256: String
    }

    /// The value stored in `RimeLingoFeatures.translationModel`.
    public let id: String
    public let name: String
    /// What to expect of it, for Settings.
    public let summary: String
    public let files: [File]
    /// The directories the files can be fetched from, in the order tried. Hugging Face cannot
    /// be reached from everywhere; ModelScope has the same files.
    let sources: [URL]
    /// Physical memory in GB below which the model does not fit beside other applications.
    public let minimumMemory: Int
    /// Physical memory in GB from which it is the one to recommend.
    public let recommendedMemory: Int
    /// The model's chat format around the only message of a request.
    public let promptHead: String
    public let promptTail: String

    public var byteCount: Int64 { files.reduce(0) { $0 + $1.byteCount } }

    /// Best translation first.
    public static let all = [large, medium, small]

    public static let large = LocalTranslationModel(
        id: "hy-mt3-30b-a3b", name: "Hy-MT3 30B", summary: "最准，比 7B 快",
        files: [
            File(name: "config.json", byteCount: 79_543,
                 sha256: "c408e281a77cfffa1e61e850e712e0f4b76f8aefc99f7222b71d6c9f5ab2a0ae"),
            File(name: "tokenizer.json", byteCount: 9_527_108,
                 sha256: "ad96ef9f641b79bb63807bea87cecf1dd0534325b463dad44cccbb3d0c571db7"),
            File(name: "model-00001-of-00004.safetensors", byteCount: 5_324_671_154,
                 sha256: "53f80a59eeed03725c95528a76bd1e2a3cdf72a21ffc72d87f0817630853ab3a"),
            File(name: "model-00002-of-00004.safetensors", byteCount: 5_366_912_201,
                 sha256: "3328a342a6c377c4a703595a2c8d39a6f98f57a5e00e49979ee774d438579dee"),
            File(name: "model-00003-of-00004.safetensors", byteCount: 5_366_912_161,
                 sha256: "40c9e66008bd788891487812d22e991bd7ee92c9515e31550a541dc1567ba646"),
            File(name: "model-00004-of-00004.safetensors", byteCount: 1_703_720_962,
                 sha256: "92e6266ec22ebfb976ff5a9e7f3cfb506ba17ff18908d4ef73b698ff83f33189")
        ],
        sources: sources("Hy-MT3-30B-A3B-MLX-4bit", huggingFace: "99e4c70abfdb6ebc0aefd8cc658ca9cf2cb0528c", modelScope: "04eb7bc7caff5c89c785c35ab940f49c5a16aa96"),
        minimumMemory: 32, recommendedMemory: 36,
        promptHead: "<｜hy_begin▁of▁sentence｜><｜reasoning_mode｜>reasoning_effort:no_think<｜hy_User｜>",
        promptTail: "<｜hy_Assistant｜><think></think>")

    public static let medium = LocalTranslationModel(
        id: "hy-mt3-7b", name: "Hy-MT3 7B", summary: "准确率和占用较均衡",
        files: [
            File(name: "config.json", byteCount: 63_399,
                 sha256: "8719cdc9fcfa532187bce507b71eef52c03b78313acba03af9c26cb4c099fb61"),
            File(name: "tokenizer.json", byteCount: 16_388_221,
                 sha256: "4185389a69284fdd3ebf737c6120bbeee36cbed9763151fa5bac5986a39e05d4"),
            File(name: "model.safetensors", byteCount: 4_347_635_136,
                 sha256: "ef34a521560738f6f68f4b91b7928125149336a9dad5de22994226e9d34e80e5")
        ],
        sources: sources("Hy-MT3-7B-MLX-4bit", huggingFace: "7356fdbcb42569007fc5807ca948e63abcab98ef", modelScope: "45655b5fec6ad47576cddc78db447d302db05cde"),
        minimumMemory: 16, recommendedMemory: 16,
        promptHead: "<|startoftext|>",
        promptTail: "<|extra_0|>")

    public static let small = LocalTranslationModel(
        id: "hy-mt3-1.8b", name: "Hy-MT3 1.8B", summary: "占用最小，也最快，准确率明显低一些",
        files: [
            File(name: "config.json", byteCount: 1_688,
                 sha256: "599a9941637ec31d03c86e1452ed3a78776a6b74efa54bd2ddbe7bbbebf776f0"),
            File(name: "tokenizer.json", byteCount: 9_527_287,
                 sha256: "b475bbef1b0b2fd57dcb865332b546475bd1ede2deb3bb91bafd0c047a8a530a"),
            File(name: "model.safetensors", byteCount: 1_903_246_030,
                 sha256: "2ee37ba4307b1e7e6d21d84878a78cbaade7b216ae4672d9c52a218541308330")
        ],
        sources: sources("Hy-MT3-1.8B-MLX-8bit", huggingFace: "2aed16ea03812dba09b14c4d328d19ab4de6c531", modelScope: "bbda55263c800c7e5ea64bbeab197511f6250b8f"),
        minimumMemory: 8, recommendedMemory: 8,
        promptHead: "<｜hy_begin▁of▁sentence｜><｜hy_User｜>",
        promptTail: "<｜hy_Assistant｜>")

    /// Both hosts keep a file as long as its revision is asked for.
    private static func sources(_ repository: String, huggingFace: String, modelScope: String) -> [URL] {
        [
            "https://huggingface.co/Xylolabs/\(repository)/resolve/\(huggingFace)",
            "https://modelscope.cn/models/Xylolabs/\(repository)/resolve/\(modelScope)"
        ].compactMap(URL.init(string:))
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
