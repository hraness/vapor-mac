import Foundation
import WhistleEngine

public enum NativeSpeechBackend {
    public static func isAvailable(in store: ModelArtifactStore = .shared) -> Bool {
        store.isParakeetInstalled() || BundledWhistle.isAvailable
    }

    public static func current(in store: ModelArtifactStore = .shared) -> any TranscriberBackend {
        if !store.isParakeetInstalled(), BundledWhistle.isAvailable { return WhistleBackend() }
        return store === ModelArtifactStore.shared ? CoreMLParakeetBackend.shared : CoreMLParakeetBackend(store: store)
    }
}

private struct WhistleBackend: TranscriberBackend {
    let modelId = "Cactus-Compute/whistle"
    let attribution: String? = "Whistle by Cactus Compute (Apache-2.0)"

    func transcribe(samples16kHz: [Float], isPartial: Bool) async throws -> String {
        guard SpeechEvidenceGuard.analyze(samples16kHz: samples16kHz).hasSpeechEvidence else { return "" }
        return try await BundledWhistle.shared.transcribe(samples16kHz, preview: isPartial)
    }
}
