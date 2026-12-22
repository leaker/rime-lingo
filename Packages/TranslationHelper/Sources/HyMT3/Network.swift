import Foundation
import MLX

/// The decoder of the Hy-MT3 models, for inference with one sequence.
///
/// The mixture of experts follows Tencent's reference (`HYV3` in Transformers): the expert bias
/// takes part in the choice of the experts only, and the router works in float32.
struct Network {
    private let embedding: Matrix
    private let layers: [Layer]
    private let norm: Norm
    private let head: Matrix

    var layerCount: Int { layers.count }

    init(_ configuration: Configuration, weights: Weights) throws {
        let size = configuration.hiddenSize
        embedding = try weights.matrix("model.embed_tokens", inputs: size)
        layers = try (0..<configuration.numHiddenLayers).map { try Layer(configuration, index: $0, weights: weights) }
        norm = try Norm(weights["model.norm.weight"], configuration)
        head = configuration.tieWordEmbeddings ? embedding : try weights.matrix("lm_head", inputs: size)
    }

    /// Adds the tokens to the caches; the result is the most likely token after them.
    func callAsFunction(_ tokens: MLXArray, caches: [Cache]) -> MLXArray {
        var state = embedding.rows(tokens).expandedDimensions(axis: 0)
        for (layer, cache) in zip(layers, caches) { state = layer(state, cache) }
        return argMax(head(norm(state[0..., -1, 0...])), axis: -1)
    }
}

/// The attention's keys and values of the tokens read so far.
final class Cache {
    private static let step = 256

    private var keys: MLXArray?
    private var values: MLXArray?
    /// The number of tokens that count. Lowering it forgets the ones after it.
    var count = 0

    var arrays: [MLXArray] { [keys, values].compactMap(\.self) }

    fileprivate func append(_ newKeys: MLXArray, _ newValues: MLXArray) -> (MLXArray, MLXArray) {
        let end = count + newKeys.dim(2)
        if end > (keys?.dim(2) ?? 0) {
            let capacity = (end + Self.step - 1) / Self.step * Self.step
            keys = grown(keys, like: newKeys, capacity: capacity)
            values = grown(values, like: newValues, capacity: capacity)
        }
        keys![.ellipsis, count..<end, 0...] = newKeys
        values![.ellipsis, count..<end, 0...] = newValues
        count = end
        return (keys![.ellipsis, ..<end, 0...], values![.ellipsis, ..<end, 0...])
    }

    private func grown(_ array: MLXArray?, like new: MLXArray, capacity: Int) -> MLXArray {
        var shape = new.shape
        shape[2] = capacity - count
        let room = MLXArray.zeros(shape, dtype: new.dtype)
        guard let array, count > 0 else { return room }
        return concatenated([array[.ellipsis, ..<count, 0...], room], axis: 2)
    }
}

private struct Layer {
    private let attention: Attention
    private let transform: any Transform
    private let attentionNorm: Norm
    private let transformNorm: Norm

    init(_ configuration: Configuration, index: Int, weights: Weights) throws {
        let name = "model.layers.\(index)"
        attention = try Attention(configuration, name: "\(name).self_attn", weights: weights)
        attentionNorm = try Norm(weights["\(name).input_layernorm.weight"], configuration)
        transformNorm = try Norm(weights["\(name).post_attention_layernorm.weight"], configuration)
        transform = if configuration.modelType == .mixture, index >= configuration.firstKDenseReplace ?? 0 {
            try Mixture(configuration, name: "\(name).mlp", weights: weights)
        } else {
            try Dense(name: "\(name).mlp", inputs: configuration.hiddenSize, hidden: configuration.intermediateSize, weights: weights)
        }
    }

    func callAsFunction(_ x: MLXArray, _ cache: Cache) -> MLXArray {
        let h = x + attention(attentionNorm(x), cache)
        return h + transform(transformNorm(h))
    }
}

private struct Attention {
    private let query, key, value, output: Matrix
    private let queryNorm, keyNorm: Norm
    private let heads, keyHeads, size: Int
    private let base: Float
    private let normsFirst: Bool

    init(_ configuration: Configuration, name: String, weights: Weights) throws {
        heads = configuration.numAttentionHeads
        keyHeads = configuration.numKeyValueHeads
        size = configuration.headDim
        base = configuration.ropeBase
        // The two kinds differ in this, and the norms have weights: the order matters.
        normsFirst = configuration.modelType == .mixture
        query = try weights.matrix("\(name).q_proj", inputs: configuration.hiddenSize)
        key = try weights.matrix("\(name).k_proj", inputs: configuration.hiddenSize)
        value = try weights.matrix("\(name).v_proj", inputs: configuration.hiddenSize)
        output = try weights.matrix("\(name).o_proj", inputs: heads * size)
        queryNorm = try Norm(weights["\(name).\(normsFirst ? "q_norm" : "query_layernorm").weight"], configuration)
        keyNorm = try Norm(weights["\(name).\(normsFirst ? "k_norm" : "key_layernorm").weight"], configuration)
    }

    func callAsFunction(_ x: MLXArray, _ cache: Cache) -> MLXArray {
        let length = x.dim(1)
        func split(_ array: MLXArray, _ heads: Int) -> MLXArray { array.reshaped(1, length, heads, size).transposed(0, 2, 1, 3) }
        func placed(_ array: MLXArray, _ norm: Norm) -> MLXArray {
            func rotated(_ array: MLXArray) -> MLXArray {
                RoPE(array, dimensions: size, traditional: false, base: base, scale: 1, offset: cache.count)
            }
            return normsFirst ? rotated(norm(array)) : norm(rotated(array))
        }
        let queries = placed(split(query(x), heads), queryNorm)
        let (keys, values) = cache.append(placed(split(key(x), keyHeads), keyNorm), split(value(x), keyHeads))
        let result = MLXFast.scaledDotProductAttention(
            queries: queries, keys: keys, values: values, scale: 1 / Float(size).squareRoot(), mask: length > 1 ? .causal : .none)
        return output(result.transposed(0, 2, 1, 3).reshaped(1, length, heads * size))
    }
}

private protocol Transform {
    func callAsFunction(_ x: MLXArray) -> MLXArray
}

/// SwiGLU's product, as one kernel.
private let gated: @Sendable (MLXArray, MLXArray) -> MLXArray = compile(shapeless: true) { gate, up in gate * sigmoid(gate) * up }

private struct Dense: Transform {
    private let gate, up, down: Matrix

    init(name: String, inputs: Int, hidden: Int, weights: Weights) throws {
        gate = try weights.matrix("\(name).gate_proj", inputs: inputs)
        up = try weights.matrix("\(name).up_proj", inputs: inputs)
        down = try weights.matrix("\(name).down_proj", inputs: hidden)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray { down(gated(gate(x), up(x))) }
}

private struct Mixture: Transform {
    private let router: MLXArray
    private let bias: MLXArray
    private let gate, up, down: Matrix
    private let shared: Dense
    private let chosen: Int
    private let scale: Float

    init(_ configuration: Configuration, name: String, weights: Weights) throws {
        guard let chosen = configuration.numExpertsPerTok, let hidden = configuration.moeIntermediateSize else { throw Weights.Mismatch() }
        self.chosen = chosen
        scale = configuration.routerScalingFactor ?? 1
        let size = configuration.hiddenSize
        router = try weights["\(name).router.gate.weight"].asType(.float32).T
        bias = try weights["\(name).expert_bias"].asType(.float32)
        gate = try weights.matrix("\(name).switch_mlp.gate_proj", inputs: size)
        up = try weights.matrix("\(name).switch_mlp.up_proj", inputs: size)
        down = try weights.matrix("\(name).switch_mlp.down_proj", inputs: hidden)
        shared = try Dense(name: "\(name).shared_mlp", inputs: size, hidden: hidden, weights: weights)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        let scores = sigmoid(x.asType(.float32).matmul(router))
        let experts = argPartition(-(scores + bias), kth: chosen - 1, axis: -1)[.ellipsis, ..<chosen]
        var shares = takeAlong(scores, experts, axis: -1)
        shares = (shares / shares.sum(axis: -1, keepDims: true) * scale).asType(x.dtype)
        let results = apply(experts, to: x)
        return (results * shares.expandedDimensions(axis: -1)).sum(axis: -2) + shared(x)
    }

    /// Every token's result from each of its experts, [1, tokens, experts, size].
    private func apply(_ experts: MLXArray, to x: MLXArray) -> MLXArray {
        guard experts.size > 64 else {
            let x = x.expandedDimensions(axes: [-2, -3])
            return down.pick(experts, gated(gate.pick(experts, x), up.pick(experts, x))).squeezed(axis: -2)
        }
        // With many tokens, the work for one expert is done together.
        let flat = experts.flattened()
        let order = argSort(flat), sorted = flat[order]
        let x = x.reshaped(-1, 1, x.dim(-1))[floorDivide(order, chosen)]
        let result = down.pick(sorted, gated(gate.pick(sorted, x, sorted: true), up.pick(sorted, x, sorted: true)), sorted: true)
        return result[argSort(order)].reshaped(experts.shape + [-1])
    }
}

private struct Norm {
    private let weight: MLXArray
    private let epsilon: Float

    init(_ weight: MLXArray, _ configuration: Configuration) {
        self.weight = weight
        epsilon = configuration.rmsNormEps
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray { rmsNorm(x, weight: weight, eps: epsilon) }
}

/// A quantized weight matrix, or one for each expert.
struct Matrix {
    let weight, scales, biases: MLXArray
    let groupSize, bits: Int

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        quantizedMM(x, weight, scales: scales, biases: biases, transpose: true, groupSize: groupSize, bits: bits)
    }

    /// The product with the matrices of these experts.
    func pick(_ experts: MLXArray, _ x: MLXArray, sorted: Bool = false) -> MLXArray {
        gatherQuantizedMM(
            x, weight, scales: scales, biases: biases, rhsIndices: experts, transpose: true,
            groupSize: groupSize, bits: bits, sortedIndices: sorted)
    }

    func rows(_ indices: MLXArray) -> MLXArray {
        dequantized(weight[indices], scales: scales[indices], biases: biases[indices], groupSize: groupSize, bits: bits)
    }

    func converted(to bits: Int) -> Matrix {
        let values = dequantized(
            weight, scales: scales.asType(.float32), biases: biases.asType(.float32), groupSize: groupSize, bits: self.bits)
        let (weight, scales, biases) = quantized(values, groupSize: groupSize, bits: bits)
        return Matrix(
            weight: weight, scales: scales.asType(self.scales.dtype), biases: biases!.asType(self.biases.dtype), groupSize: groupSize, bits: bits)
    }
}

/// The arrays of a model's `.safetensors` files.
final class Weights {
    struct Mismatch: Error {}

    private var arrays: [String: MLXArray]
    private let bits: Int

    /// `bits`: matrices with more are converted while the model is loaded.
    init(directory: URL, bits: Int) throws {
        self.bits = bits
        // The directory may be a link to another volume, which is not followed here by itself.
        let files = try FileManager.default.contentsOfDirectory(at: directory.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "safetensors" }
        arrays = try files.reduce(into: [:]) { arrays, file in arrays.merge(try loadArrays(url: file)) { $1 } }
    }

    var all: some Collection<MLXArray> { arrays.values }

    subscript(name: String) -> MLXArray {
        get throws {
            guard let array = arrays[name] else { throw Mismatch() }
            return array
        }
    }

    /// The shapes say how a matrix is quantized: conversions mix 4, 6 and 8 bits.
    func matrix(_ name: String, inputs: Int) throws -> Matrix {
        let weight = try self["\(name).weight"], scales = try self["\(name).scales"]
        let matrix = Matrix(
            weight: weight, scales: scales, biases: try self["\(name).biases"],
            groupSize: inputs / scales.dim(-1), bits: weight.dim(-1) * 32 / inputs)
        guard matrix.bits > bits else { return matrix }
        let smaller = matrix.converted(to: bits)
        (arrays["\(name).weight"], arrays["\(name).scales"], arrays["\(name).biases"]) = (smaller.weight, smaller.scales, smaller.biases)
        return smaller
    }
}
