import CryptoKit
import Foundation
import WhistleRuntime

private enum WhistleError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case let .invalid(message): return message }
    }
}

private final class WhistleSession {
    let handle: OpaquePointer
    init(_ model: Data) throws {
        guard let handle = model.withUnsafeBytes({ bytes in
            vapor_whistle_create(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }) else { throw WhistleError.invalid("Could not load the bundled speech model.") }
        self.handle = handle
    }
    deinit { vapor_whistle_destroy(handle) }

    func decode(_ samples: UnsafeBufferPointer<Float>) throws -> String {
        struct Transcript: Decodable { let text: String }
        var json = Data(count: 32768)
        let length = json.withUnsafeMutableBytes { buffer in
            vapor_whistle_transcribe(handle, samples.baseAddress, samples.count,
                                     buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
        guard length > 0 else { throw WhistleError.invalid("The bundled speech decoder could not finish this recording.") }
        return try JSONDecoder().decode(Transcript.self, from: json.prefix(Int(length))).text
    }
}

/// Local CPU speech inference using the bundled, ahead-of-time compiled Cactus runtime.
public actor BundledWhistle {
    public static let shared = BundledWhistle()
    private var loaded: WhistleSession?
    private var eviction: Task<Void, Never>?
    private static let digest = "b6e02f048568ac5d01a2042556c658061e699acbc0aa2a1439f52f3d461dffeb"

    public static var isAvailable: Bool {
        Bundle.module.url(forResource: "whistle", withExtension: "cact") != nil
    }

    private func scheduleEviction() {
        eviction = Task {
            do { try await Task.sleep(for: .seconds(150)) } catch { return }
            guard !Task.isCancelled else { return }
            loaded = nil
        }
    }

    private func load() throws -> WhistleSession {
        if let loaded { return loaded }
        guard let url = Bundle.module.url(forResource: "whistle", withExtension: "cact") else {
            throw WhistleError.invalid("Bundled speech weights are missing.")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count == 16_919_407, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == Self.digest else {
            throw WhistleError.invalid("Bundled speech weights failed verification.")
        }
        let session = try WhistleSession(data)
        loaded = session
        return session
    }

    public func transcribe(_ samples: [Float]) throws -> String {
        guard samples.count <= 960_000, samples.allSatisfy(\.isFinite) else {
            throw WhistleError.invalid("Expected at most one minute of finite 16 kHz audio.")
        }
        guard samples.count >= 320 else { return "" }
        eviction?.cancel()
        defer { scheduleEviction() }
        let session = try load()
        var transcript: [Substring] = []
        var start = 0
        while start < samples.count {
            try Task.checkCancellation()
            let end = min(start + 480_000, samples.count)
            let text: String
            do {
                text = try samples.withUnsafeBufferPointer { audio in
                    try session.decode(UnsafeBufferPointer(rebasing: audio[start..<end]))
                }
            } catch {
                loaded = nil
                throw error
            }
            let next = text.split(whereSeparator: \.isWhitespace)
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
