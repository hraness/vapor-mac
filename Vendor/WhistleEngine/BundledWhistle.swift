import CryptoKit
import Foundation
import MLX

/// First-use speech inference on a CPU stream, independent of the generative models' GPU stream.
public actor BundledWhistle {
    public static let shared = BundledWhistle()
    private var loaded: (WhistleModel, WhistleVocabulary)?
    private var eviction: Task<Void, Never>?
    private static let digest = "b6e02f048568ac5d01a2042556c658061e699acbc0aa2a1439f52f3d461dffeb"

    public static var isAvailable: Bool {
        #if arch(arm64)
        Bundle.module.url(forResource: "whistle", withExtension: "cact") != nil
        #else
        false
        #endif
    }

    private func scheduleEviction() {
        eviction = Task {
            do { try await Task.sleep(for: .seconds(150)) } catch { return }
            guard !Task.isCancelled else { return }
            loaded = nil
        }
    }

    private func load() throws -> (WhistleModel, WhistleVocabulary) {
        if let loaded { return loaded }
        guard let url = Bundle.module.url(forResource: "whistle", withExtension: "cact") else {
            throw WhistleError.invalid("bundled speech weights are missing")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count == 16_919_407, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == Self.digest else {
            throw WhistleError.invalid("bundled speech weights failed verification")
        }
        let weights = try WhistleWeights.load(cact: data)
        weights.evaluate()
        let result = (WhistleModel(weights: weights), try WhistleVocabulary(cact: data))
        loaded = result
        return result
    }

    public func transcribe(_ samples: [Float], preview: Bool) throws -> String {
        guard samples.count <= 960_000, samples.allSatisfy(\.isFinite) else {
            throw WhistleError.invalid("expected at most one minute of finite 16 kHz audio")
        }
        guard samples.count >= 320 else { return "" }
        eviction?.cancel()
        defer { scheduleEviction() }
        return try Device.withDefaultDevice(.cpu) {
            let (model, vocabulary) = try load()
            var transcript: [Substring] = []
            var start = 0
            while start < samples.count {
                try Task.checkCancellation()
                let end = min(start + 480_000, samples.count)
                let audio = Array(samples[start..<end])
                let mel = try WhistleFeatures(filterbank: vocabulary.filterbank).extract(audio)
                let context = try model.encode(mel)
                var cache = WhistleDecoderCache()
                let logits = try model.decode(token: 2, audio: context, cache: &cache)
                let language = argMax(logits[8192..<8199]).item(Int.self)
                let tokens = try model.search(audio: context, language: language, maxTokens: min(318, 16 + audio.count / 1000),
                                              beams: preview ? 1 : 5, depth: 8)
                let next = try vocabulary.decode(tokens).split(whereSeparator: \.isWhitespace)
                let limit = min(32, min(transcript.count, next.count))
                let overlap = (0...limit).reversed().first {
                    transcript.suffix($0).map { $0.lowercased() } == next.prefix($0).map { $0.lowercased() }
                } ?? 0
                transcript.append(contentsOf: next.dropFirst(overlap))
                if end == samples.count { break }
                start = end - 16_000
            }
            return transcript.joined(separator: " ")
        }
    }
}
