import ClefHalfPrecision
import CoreML
import Foundation

enum ClefVisionHost {
    static func headInputs(
        record: ClefEncodedRecord, states: MLMultiArray, length: Int, maxQ: Int, maxO: Int,
        embeddings: UnsafeBufferPointer<UInt16>, hidden: Int
    ) throws -> (MLFeatureProvider, Int) {
        let n = record.inputIDs.count
        let nQ = record.questions.count
        let nO = record.questions.reduce(0) { $0 + $1.optionSpans.count }
        guard nQ <= maxQ, nO <= maxO else { throw ClefVisionError.tooManyFields(questions: nQ, options: nO) }
        func zeros(_ dims: [Int]) throws -> MLMultiArray {
            let a = try MLMultiArray(shape: dims.map { NSNumber(value: $0) }, dataType: .float32)
            a.dataPointer.assumingMemoryBound(to: Float.self).initialize(repeating: 0, count: dims.reduce(1, *))
            return a
        }
        let memMask = try zeros([length]), last = try zeros([length]), qMean = try zeros([maxQ, length])
        let oMean = try zeros([maxO, length]), o2q = try zeros([maxO, maxQ]), lexical = try zeros([maxO, hidden])
        let typeOH = try zeros([maxQ, 3]), qMask = try zeros([maxQ]), oMask = try zeros([maxO])
        let mm = memMask.dataPointer.assumingMemoryBound(to: Float.self)
        for position in n..<length { mm[position] = -1e4 }
        last.dataPointer.assumingMemoryBound(to: Float.self)[n - 1] = 1
        let qm = qMean.dataPointer.assumingMemoryBound(to: Float.self)
        let om = oMean.dataPointer.assumingMemoryBound(to: Float.self)
        let oq = o2q.dataPointer.assumingMemoryBound(to: Float.self)
        let lex = lexical.dataPointer.assumingMemoryBound(to: Float.self)
        let ty = typeOH.dataPointer.assumingMemoryBound(to: Float.self)
        let qmk = qMask.dataPointer.assumingMemoryBound(to: Float.self)
        let omk = oMask.dataPointer.assumingMemoryBound(to: Float.self)
        for q in 0..<maxQ { qmk[q] = -1e4 }
        for o in 0..<maxO { omk[o] = -1e4 }
        var j = 0
        for (i, question) in record.questions.enumerated() {
            let span = question.span
            for position in span { qm[i * length + position] = 1 / Float(span.count) }
            ty[i * 3 + question.typeIndex] = 1
            qmk[i] = 0
            for optionSpan in question.optionSpans {
                for position in optionSpan { om[j * length + position] = 1 / Float(optionSpan.count) }
                oq[j * maxQ + i] = 1
                omk[j] = 0
                let dst = lex + j * hidden
                for position in optionSpan {
                    let src = embeddings.baseAddress! + record.inputIDs[position] * hidden
                    for d in 0..<hidden { dst[d] += vapor_clef_decode_half(src[d]) }
                }
                for d in 0..<hidden { dst[d] /= Float(optionSpan.count) }
                j += 1
            }
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            "states": states, "mem_mask": memMask, "last": last, "q_mean": qMean, "o_mean": oMean, "o2q": o2q,
            "lexical": lexical, "type_oh": typeOH, "q_mask": qMask, "o_mask": oMask,
        ])
        return (provider, nO)
    }
}
