import BonsaiEngine
import ClefFlash
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import MLX
import MLXLMCommon
import MLXVLM
import Tokenizers
import VaporMacCore

public enum NativeModelCatalog {
  public static func manifests() throws -> [String: ModelManifest] {
    guard let url = Bundle.module.url(forResource: "model-catalog", withExtension: "json") else {
      throw CocoaError(.fileNoSuchFile)
    }
    return try JSONDecoder().decode([String: ModelManifest].self, from: Data(contentsOf: url))
  }

  static func manifest(_ id: String) throws -> ModelManifest {
    guard let manifest = try manifests()[id] else { throw ModelStoreError.unavailable(id) }
    return manifest
  }

  public static func install(_ id: String) async throws {
    let store = ModelStore(root: ModelArtifactStore.shared.modelsRootURL)
    _ = try await ModelInstaller(store: store, manifest: manifest(id)).install()
    try ModelArtifactStore.shared.recordInstalledModels()
  }
}

/// Only the active model holds GPU memory. Separate requests cannot overlap an in-flight load.
actor NativeInference {
  static let shared = NativeInference()
  private enum Loaded {
    case embed(EmbeddingGemma2Embedding)
    case clef(any Sendable)
    case cerebellum(Cerebellum)
    case language(String, ModelContainer)
    case bonsai(URL)
  }
  private var loaded: Loaded?
  private var eviction: Task<Void, Never>?
  private var busy = false

  private func begin() throws {
    guard !busy else { throw ModelStoreError.unavailable("GPU busy") }
    busy = true
    eviction?.cancel()
  }

  private func finish() {
    busy = false
    eviction = Task {
      do { try await Task.sleep(for: .seconds(150)) } catch { return }
      unload()
    }
  }

  private func unload() {
    guard loaded != nil else { return }
    loaded = nil
    Memory.clearCache()
  }

  private func prepareKernels() throws {
    guard GPU.metallib == nil else { return }
    let bundles = [Bundle.main, Bundle.module] + Bundle.allBundles
    for bundle in bundles {
      let directories = [bundle.resourceURL, bundle.bundleURL, bundle.bundleURL.deletingLastPathComponent()].compactMap { $0 }
      for directory in directories {
        let container = directory.appendingPathComponent("mlx-swift_Cmlx.bundle", isDirectory: true)
        if let library = Bundle(url: container)?.url(forResource: "default", withExtension: "metallib") {
          GPU.metallib = library
          return
        }
      }
    }
    throw ModelArtifactStore.ArtifactError.missingArtifact("MLX Metal kernels")
  }

  private func directory(_ id: String) throws -> URL {
    let store = ModelStore(root: ModelArtifactStore.shared.modelsRootURL)
    let manifest = try NativeModelCatalog.manifest(id)
    guard let url = try store.verifiedEntry(for: manifest) else {
      throw ModelArtifactStore.ArtifactError.missingArtifact(id)
    }
    try prepareKernels()
    return url
  }

  func embed(_ request: MLEmbedRequest) async throws -> MLEmbedResponse {
    guard request.dimensions == 256, (1...32).contains(request.inputs.count),
      request.inputs.allSatisfy({ $0.utf8.count <= 32768 })
    else { throw URLError(.badURL) }
    try begin()
    defer { finish() }
    let model: EmbeddingGemma2Embedding
    if case .embed(let cached) = loaded {
      model = cached
    } else {
      unload()
      model = try await EmbeddingGemma2Embedding(
        modelDirectory: directory("embeddinggemma-2"),
        tokenizerLoader: LocalTokenizerLoader())
      loaded = .embed(model)
    }
    let vectors = try await model.embed(
      request.inputs.map { EmbeddingInput(text: $0) },
      task: request.purpose == .query ? .searchQuery : .document, dimensions: 256)
    return MLEmbedResponse(modelId: "embeddinggemma-2", embeddings: try vectors.map(Self.quantize))
  }

  static func quantize(_ vector: [Float]) throws -> MLEmbeddingItem {
    guard vector.count == 256, vector.allSatisfy({ $0.isFinite }),
      let peak = vector.map(abs).max(), peak > 0
    else { throw URLError(.cannotDecodeContentData) }
    var bits = [UInt8](repeating: 0, count: 32)
    let quantized = vector.enumerated().map { index, value -> Int8 in
      if value >= 0 { bits[index / 8] |= 1 << (index % 8) }
      return Int8((value / peak * 127).rounded())
    }
    return MLEmbeddingItem(
      vecInt8: quantized, vecBitsHex: bits.map { String(format: "%02x", $0) }.joined())
  }

  func decideWithCerebellum(_ request: MLDecideRequest) async throws -> MLDecideResponse {
    try begin()
    defer { finish() }
    let model: Cerebellum
    if case .cerebellum(let cached) = loaded {
      model = cached
    } else {
      unload()
      model = try await Cerebellum(directory: directory("cerebellum-2b"))
      loaded = .cerebellum(model)
    }
    return try model.decide(request)
  }

  @available(macOS 15, iOS 18, *)
  func decideWithClef(_ request: MLDecideRequest) async throws -> MLDecideResponse {
    try begin()
    defer { finish() }
    let manager: ClefFlashManager
    if case .clef(let cached) = loaded, let reused = cached as? ClefFlashManager {
      manager = reused
    } else {
      unload()
      manager = try await ClefFlashManager.load(from: directory("clef-flash-9b"))
      loaded = .clef(manager)
    }
    let criteria = Dictionary(uniqueKeysWithValues: request.candidates.map { ($0, $0) })
    let result = try await manager.answer(
      state: request.context,
      questions: [("action", .choice(instructions: try request.instruction(), criteria: criteria))])
    guard let answer = result.answers.first, answer.optionIDs.count == answer.probabilities.count
    else {
      throw URLError(.cannotParseResponse)
    }
    let probabilities = Dictionary(
      uniqueKeysWithValues: zip(answer.optionIDs, answer.probabilities.map(Double.init)))
    return MLDecideResponse(
      selected: answer.choice, probabilities: probabilities, modelId: "clef-flash-9b",
      latencyMs: result.totalMilliseconds)
  }

  func complete(_ request: MLCompleteRequest, model id: String) async throws -> MLCompleteResponse {
    guard (1...2048).contains(request.maxTokens), (0...2).contains(request.temperature),
      !request.prompt.isEmpty,
      request.prompt.utf8.count + (request.systemPrompt?.utf8.count ?? 0) <= 65536
    else { throw URLError(.badURL) }
    try begin()
    defer { finish() }
    let start = ContinuousClock.now
    let model: ModelContainer
    if case .language(let name, let cached) = loaded, name == id {
      model = cached
    } else {
      unload()
      model = try await VLMModelFactory.shared.loadContainer(
        from: directory(id), using: LocalTokenizerLoader())
      loaded = .language(id, model)
    }
    let session = ChatSession(
      model, instructions: request.systemPrompt,
      generateParameters: GenerateParameters(
        maxTokens: request.maxTokens, temperature: Float(request.temperature)),
      additionalContext: id == "inkling-2-mini" ? ["reasoning_effort": "none"] : nil)
    let text = try await session.respond(to: request.prompt)
    let latency = (ContinuousClock.now - start).components
    return MLCompleteResponse(
      text: text, modelId: id,
      latencyMs: Double(latency.seconds) * 1e3 + Double(latency.attoseconds) * 1e-15)
  }

  func icon(_ request: MLIconRequest, fallback: LocalIconGenerator) throws -> MLIconResponse {
    try begin()
    defer { finish() }
    let url: URL
    if case .bonsai(let cached) = loaded {
      url = cached
    } else {
      // Keep the inexpensive fallback available before an explicit weight install.
      let store = ModelStore(root: ModelArtifactStore.shared.modelsRootURL)
      if try store.installedEntry(for: NativeModelCatalog.manifest("bonsai-image")) == nil {
        return try fallback.generateResponse(request)
      }
      unload()
      url = try directory("bonsai-image")
      loaded = .bonsai(url)
    }
    guard request.sizePx == 128, request.prompt.utf8.count <= 4096 else { throw URLError(.badURL) }
    let seed = SHA256.hash(data: Data(request.seedKey.utf8)).prefix(8).reduce(UInt64(0)) {
      ($0 << 8) | UInt64($1)
    }
    let (rgb, w, h) = try BonsaiPipeline(modelDir: url.path).generate(
      prompt: request.prompt, height: 128, width: 128, seed: seed)
    guard w == 128, h == 128, rgb.count == w * h * 3,
      let provider = CGDataProvider(data: rgb as CFData),
      let image = CGImage(
        width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: w * 3,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
        decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { throw CocoaError(.fileWriteUnknown) }
    let png = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil) else {
      throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    let data = png as Data
    let sha = try ModelArtifactStore.shared.storeBlob(data)
    return MLIconResponse(
      sha256: sha, pngBase64: data.base64EncodedString(),
      generator: "prism-ml/bonsai-image-ternary-4B-mlx-2bit")
  }
}
