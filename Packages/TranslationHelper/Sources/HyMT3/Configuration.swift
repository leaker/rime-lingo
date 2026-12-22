import Foundation

/// What the network needs to know from a model's `config.json`: the dense models
/// (`hunyuan_v1_dense`) and the one with a mixture of experts (`hy_v3`).
struct Configuration: Decodable {
    struct RopeScaling: Decodable {
        var alpha: Float?
    }

    enum Kind: String, Decodable {
        case dense = "hunyuan_v1_dense"
        case mixture = "hy_v3"
    }

    /// One id or several.
    struct EndTokens: Decodable {
        var ids: Set<Int32>

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            ids = if let id = try? container.decode(Int32.self) { [id] } else { Set(try container.decode([Int32].self)) }
        }
    }

    var modelType: Kind
    var hiddenSize: Int
    var intermediateSize: Int
    var numHiddenLayers: Int
    var numAttentionHeads: Int
    var numKeyValueHeads: Int
    var headDim: Int
    var rmsNormEps: Float
    var ropeTheta: Float
    var ropeScaling: RopeScaling?
    var tieWordEmbeddings: Bool
    var eosTokenId: EndTokens
    // The mixture of experts.
    var firstKDenseReplace: Int?
    var numExpertsPerTok: Int?
    var moeIntermediateSize: Int?
    var routerScalingFactor: Float?

    init(contentsOf url: URL) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self = try decoder.decode(Self.self, from: Data(contentsOf: url))
    }

    /// NTK scaling with a fixed alpha only changes the base.
    var ropeBase: Float {
        guard let alpha = ropeScaling?.alpha else { return ropeTheta }
        return ropeTheta * pow(alpha, Float(headDim) / Float(headDim - 2))
    }
}
