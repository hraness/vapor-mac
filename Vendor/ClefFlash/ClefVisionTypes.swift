import Foundation

/// A typed question in Clef's schema (same contract as Jev / SystemOne).
public enum ClefQuestion: Sendable, Equatable {
    /// Yes / no. `criteria` optionally describes the `true` and `false` options.
    case noul(instructions: String?, criteria: [String: String] = [:])
    /// Named options: option id → description. Options are scored in sorted-id order, like Clef.
    case choice(instructions: String?, criteria: [String: String])
    /// Ordered options indexed from 0; the answer is the expected index.
    case score(instructions: String?, criteria: [String])

    var typeName: String {
        switch self {
        case .noul: return "noul"
        case .choice: return "choice"
        case .score: return "score"
        }
    }

    /// 0 = noul, 1 = choice, 2 = score (the head's type embedding index).
    var typeIndex: Int {
        switch self {
        case .noul: return 0
        case .choice: return 1
        case .score: return 2
        }
    }

    var instructions: String? {
        switch self {
        case .noul(let i, _), .choice(let i, _): return i
        case .score(let i, _): return i
        }
    }

    /// (option id, description) in Clef's scoring order.
    func options() -> [(id: String, description: String?)] {
        switch self {
        case .noul(_, let criteria):
            var merged = [
                "true": "The proposition is true or the answer is yes.",
                "false": "The proposition is false or the answer is no.",
            ]
            merged.merge(criteria) { _, new in new }
            return [("true", merged["true"]), ("false", merged["false"])]
        case .choice(_, let criteria):
            return criteria.keys.sorted().map { ($0, criteria[$0]) }
        case .score(_, let criteria):
            return criteria.enumerated().map { (String($0.offset), $0.element) }
        }
    }
}

/// One question's answer: probability per option id in Clef's option order.
public struct ClefAnswer: Sendable, Equatable {
    public let questionID: String
    public let optionIDs: [String]
    public let logits: [Float]
    public let probabilities: [Float]

    /// Highest-probability option id (questions always have at least one option; the encoder rejects empty ones).
    public var choice: String {
        guard let best = probabilities.indices.max(by: { probabilities[$0] < probabilities[$1] }) else { return "" }
        return optionIDs[best]
    }
    /// For `noul` questions: probability of `true`.
    public var noul: Float? { optionIDs.firstIndex(of: "true").map { probabilities[$0] } }
    /// For `score` questions: expected index.
    public var score: Float {
        zip(probabilities.indices, probabilities).reduce(0) { $0 + Float($1.0) * $1.1 }
    }
}

public struct ClefVisionResult: Sendable {
    public let answers: [ClefAnswer]
    public let inputTokens: Int
    public let imageTokens: Int
    public let visionMilliseconds: Double
    public let languageMilliseconds: Double
    public let headMilliseconds: Double
    public var totalMilliseconds: Double { visionMilliseconds + languageMilliseconds + headMilliseconds }
}

public enum ClefVisionError: Error, LocalizedError, Sendable {
    case invalidAsset(String)
    case invalidInput(String)
    case tooLong(tokens: Int, bucket: Int)
    case tooManyFields(questions: Int, options: Int)
    case checksumMismatch(String)
    case download(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAsset(let m): return "Invalid asset: \(m)"
        case .invalidInput(let m): return "Invalid input: \(m)"
        case .tooLong(let tokens, let bucket):
            return "Record needs \(tokens) tokens; the largest bucket holds \(bucket)"
        case .tooManyFields(let q, let o): return "Record has \(q) questions / \(o) options; the head holds 16 / 64"
        case .checksumMismatch(let m): return "Checksum mismatch: \(m)"
        case .download(let m): return "Download failed: \(m)"
        }
    }
}
