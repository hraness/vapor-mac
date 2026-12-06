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

private actor DelayedSpeechConsumer: TranscriberBackend {
    nonisolated let modelId = "queue-test"
    nonisolated let attribution: String? = nil
    private var paused = true
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var frames: [Int] = []

    func resume() {
        paused = false
        waiting?.resume()
        waiting = nil
    }

    func transcribe(samples16kHz: [Float], isPartial: Bool) async throws -> String {
        guard !isPartial else { return "" }
        if paused { await withCheckedContinuation { waiting = $0 } }
        frames.append(samples16kHz.count)
        return "segment" + String(Int(((samples16kHz.first ?? 0) * 16).rounded()))
    }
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

    func testExplicitParakeetCannotSucceedWithoutItsWeights() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModelArtifactStore(modelsRootURL: temp)
        let server = VaporMLServer(store: store, transcriber: CoreMLParakeetBackend(store: store))
        let samples = [Float](repeating: 0.1, count: 16_000)
        let audio = samples.withUnsafeBytes { Data($0).base64EncodedString() }
        let response = await server.dispatchHTTP(method: "POST", path: "/v1/ml/transcribe",
            body: try JSONEncoder().encode(MLTranscribeRequest(pcmBase64: audio)))
        XCTAssertEqual(response.status, 503)
    }

    @MainActor
    func testSlowRecognitionDrainsTenMinutesInBoundedSegmentsAndCaptureOrder() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let consumer = DelayedSpeechConsumer()
        let engine = RealtimeDictationEngine(backend: consumer, recoveryDirectoryURL: dir)
        try engine.beginSyntheticSession()
        let limit = 6 * 16_000
        let values = (0..<100).map { $0 % 15 + 1 }
        func segment(_ value: Int) -> [Float] { Array(repeating: Float(value) / 16, count: limit) }
        // Exercise oversized producer chunks and normal incremental input with the consumer stalled.
        await engine.ingestSamples(values.prefix(2).flatMap(segment))
        for value in values.dropFirst(2) { await engine.ingestSamples(segment(value)) }
        // The persistent crash-recovery file is the only named file even under backpressure.
        let directoryContents = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(directoryContents.count, 1)
        XCTAssertTrue(directoryContents[0].hasSuffix(".caf"))
        await consumer.resume()
        let text = await engine.finishRecording()
        XCTAssertEqual(text, values.map { "segment" + String($0) }.joined(separator: " "))
        let frames = await consumer.frames
        XCTAssertEqual(frames, Array(repeating: limit, count: 100))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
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
