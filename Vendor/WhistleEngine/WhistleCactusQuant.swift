import Foundation
import MLX

/// A row-major CQ2/CQ4 matrix. Only requested embedding rows are expanded.
struct WhistleCactusQuant {
    let packed: MLXArray
    let norms: MLXArray
    let codebook: MLXArray
    let columns: Int
    let rows: Int
    let bits: Int
    var rowOffset = 0

    func slice(_ range: Range<Int>) -> Self {
        var result = self
        result.rowOffset += range.lowerBound
        return Self(packed: packed, norms: norms, codebook: codebook, columns: columns,
                    rows: range.count, bits: bits, rowOffset: result.rowOffset)
    }

    static func rotate(_ input: MLXArray) -> MLXArray {
        var x = input.reshaped(-1, 128)
        for width in [1, 2, 4, 8, 16, 32, 64] {
            let pairs = x.reshaped(-1, 2, width)
            let a = pairs[0..., 0, 0...]
            let b = pairs[0..., 1, 0...]
            x = stacked([a + b, a - b], axis: 1).reshaped(-1, 128)
        }
        return x.reshaped(input.shape) / sqrt(Float(128))
    }

    func gather(_ indices: MLXArray) -> MLXArray {
        portableGather(indices)
    }

    /// The normalized Walsh-Hadamard transform is self-inverse. Expand just the matrices
    /// used for projection into ordinary CPU BLAS weights once, outside token generation.
    func projectionWeights() -> MLXArray {
        let coefficients = rotatedRows(MLXArray(0..<rows))
        let weights = contiguous(Self.rotate(coefficients).T)
        eval(weights)
        return weights
    }

    func portableGather(_ indices: MLXArray) -> MLXArray {
        Self.rotate(rotatedRows(indices))
    }

    private func rotatedRows(_ indices: MLXArray) -> MLXArray {
        let column = MLXArray(0..<columns).asType(.int32)
        let stored = (indices.asType(.int32) + rowOffset).reshaped(-1, 1)
        let bitPosition = column * bits
        let byteIndices = stored * (columns * bits / 8) + floorDivide(bitPosition, 8)
        let bytes = take(packed, byteIndices, axis: 0).asType(.int32)
        let codes = bitwiseAnd(rightShift(bytes, bitPosition % 8), (1 << bits) - 1)
        let scaleIndices = stored * (columns / 128) + floorDivide(column, 128)
        return take(codebook, codes, axis: 0) * take(norms, scaleIndices, axis: 0)
    }

}
