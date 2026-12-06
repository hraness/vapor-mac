import AVFoundation
import Foundation
import VaporMacCore
import XCTest
@testable import VaporML

final class FirstRunSpeechTests: XCTestCase, @unchecked Sendable {
    func testFirstRunWorksWithoutInstallingParakeet() async throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModelArtifactStore(modelsRootURL: empty)
        #if arch(arm64)
        XCTAssertTrue(NativeSpeechBackend.isAvailable(in: store))
        let backend = NativeSpeechBackend.current(in: store)
        XCTAssertEqual(backend.modelId, "Cactus-Compute/whistle")
        let result = try await backend.transcribe(samples16kHz: [Float](repeating: 0, count: 16_000), isPartial: false)
        XCTAssertEqual(result, "")
        #else
        XCTAssertFalse(NativeSpeechBackend.isAvailable(in: store))
        #endif
    }

    func testBundledModelRecognizesSpeechThroughTheLocalService() async throws {
        #if !arch(arm64)
        throw XCTSkip("Bundled Whistle requires Apple silicon")
        #else
        guard let fixture = ProcessInfo.processInfo.environment["VAPOR_WHISTLE_QUALIFICATION_FILE"] else {
            throw XCTSkip("Requires an owned spoken 16 kHz fixture containing silver river")
        }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: fixture), commonFormat: .pcmFormatFloat32, interleaved: false)
        XCTAssertEqual(file.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(file.processingFormat.channelCount, 1)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        let bytes = Data(bytes: channel, count: Int(buffer.frameLength) * MemoryLayout<Float>.size)
        let input = MLTranscribeRequest(pcmBase64: bytes.base64EncodedString(), sampleRateHz: 16_000)
        let store = ModelArtifactStore(modelsRootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let response = await VaporMLServer(store: store).dispatchHTTP(method: "POST", path: "/v1/ml/transcribe", body: try JSONEncoder().encode(input))
        XCTAssertEqual(response.status, 200, String(decoding: response.data, as: UTF8.self))
        let spoken = try JSONDecoder().decode(MLTranscribeResponse.self, from: response.data)
        XCTAssertEqual(spoken.modelId, "Cactus-Compute/whistle")
        XCTAssertTrue(spoken.text.lowercased().contains("silver river"), spoken.text)
        #endif
    }
}
