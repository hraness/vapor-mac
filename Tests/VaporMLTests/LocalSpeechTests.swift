import Foundation
import XCTest
import AVFoundation
import VaporMacCore
@testable import VaporML

private struct SilentTranscriber: TranscriberBackend {
    let modelId = "meter-test"
    let attribution: String? = nil
    func transcribe(samples16kHz: [Float], isPartial: Bool) async throws -> String { "" }
}

final class LocalSpeechTests: XCTestCase, @unchecked Sendable {
    func testUnixSocketHealthAndRestartInSharedStateDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("ml.sock").path
        let server = VaporMLServer()
        defer { server.stop() }
        for _ in 0..<2 {
            try server.startUnixSocket(path: path)
            let permissions = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
            XCTAssertEqual(permissions, 0o600)
            let competing = VaporMLServer()
            XCTAssertThrowsError(try competing.startUnixSocket(path: path))
            let client = Process()
            let output = Pipe()
            client.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            client.arguments = ["--silent", "--fail", "--max-time", "4", "--unix-socket", path, "http://localhost/v1/health"]
            client.standardOutput = output
            try client.run()
            client.waitUntilExit()
            XCTAssertEqual(client.terminationStatus, 0)
            let response = try JSONDecoder().decode(HealthResponse.self, from: output.fileHandleForReading.readDataToEndOfFile())
            XCTAssertEqual(response.status, "ok")
            server.stop()
        }
    }

    func testSpeechCannotSucceedWithoutWeights() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let server = VaporMLServer(store: ModelArtifactStore(modelsRootURL: temp))
        let samples = [Float](repeating: 0.1, count: 16_000)
        let audio = samples.withUnsafeBytes { Data($0).base64EncodedString() }
        let response = await server.dispatchHTTP(method: "POST", path: "/v1/ml/transcribe",
            body: try JSONEncoder().encode(MLTranscribeRequest(pcmBase64: audio)))
        XCTAssertEqual(response.status, 503)
    }

    @MainActor
    func testWaveformMeasuresPCMAndRetainsOnlyTheLatestTwentyFourBars() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = RealtimeDictationEngine(backend: SilentTranscriber(), recoveryDirectoryURL: dir)
        try engine.beginSyntheticSession()
        await engine.ingestSamples(Array(repeating: 0, count: 24 * 800))
        await engine.ingestSamples(Array(repeating: 0.25, count: 800))
        XCTAssertEqual(engine.waveformLevels, Array(repeating: 0, count: 23) + [0.5])
        _ = await engine.finishRecording()
    }

    func testMalformedAudioIsRejectedBeforeRecognition() async throws {
        let server = VaporMLServer()
        for payload in [MLTranscribeRequest(pcmBase64: "???"), MLTranscribeRequest(pcmBase64: "AQ=="),
                        MLTranscribeRequest(pcmBase64: "AAAAAA==", sampleRateHz: 44_100)] {
            let response = await server.dispatchHTTP(method: "POST", path: "/v1/ml/transcribe", body: try JSONEncoder().encode(payload))
            XCTAssertEqual(response.status, 400)
        }
    }

    /// Opt-in qualification against pinned model bytes and an owned 16 kHz mono speech fixture.
    func testPinnedParakeetRecognizesSpokenPhrase() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let root = environment["VAPOR_SPEECH_QUALIFICATION_STORE"],
              let input = environment["VAPOR_SPEECH_QUALIFICATION_FILE"] else {
            throw XCTSkip("Requires explicit qualification model store and speech fixture")
        }
        let store = ModelArtifactStore(modelsRootURL: URL(fileURLWithPath: root))
        try await store.installDictationModel()
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: input), commonFormat: .pcmFormatFloat32, interleaved: false)
        XCTAssertEqual(file.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(file.processingFormat.channelCount, 1)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData?[0])
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        let text = try await CoreMLParakeetBackend(store: store).transcribe(samples16kHz: samples, isPartial: false)
        XCTAssertTrue(text.lowercased().contains("silver"), text)
        XCTAssertTrue(text.lowercased().contains("river"), text)
    }
}
