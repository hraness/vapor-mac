import Foundation
import VaporMacCore

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// MARK: - Hardware-Aware Model Tiering (`Inkling 2 Mini` / `Gemma 4` + `Cerebellum-2B` / `clef-flash`)

public struct VaporMLHardwareProfile: Equatable, Sendable {
  public let physicalMemoryBytes: UInt64
  public let isIOS: Bool

  public var ramGigabytes: Int {
    Int((Double(physicalMemoryBytes) / Double(1_024 * 1_024 * 1_024)).rounded())
  }

  public init(physicalMemoryBytes: UInt64, isIOS: Bool) {
    self.physicalMemoryBytes = physicalMemoryBytes
    self.isIOS = isIOS
  }

  public static var current: VaporMLHardwareProfile {
    #if os(iOS)
      return VaporMLHardwareProfile(
        physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
        isIOS: true
      )
    #else
      return VaporMLHardwareProfile(
        physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
        isIOS: false
      )
    #endif
  }
}

public struct LocalModelSelection: Equatable, Sendable {
  /// Primary local generative model (`inkling-2-mini`, `gemma-4-e4b`, or `gemma-4-e2b`).
  public let primaryLLM: String
  /// Alternate frontier MoE model on `>= 32 GB` Macs (`gemma-4-26b-a4b`).
  public let alternateLLM: String?
  /// Single-Pass Decision Router (`cerebellum-2b` on `< 24 GB` / iOS, `clef-flash-9b` on `>= 24 GB` Mac).
  public let decisionRouterModel: String
  /// Quantized memory footprint estimate in MB.
  public let estimatedFootprintMB: Int

  public init(
    primaryLLM: String,
    alternateLLM: String? = nil,
    decisionRouterModel: String,
    estimatedFootprintMB: Int
  ) {
    self.primaryLLM = primaryLLM
    self.alternateLLM = alternateLLM
    self.decisionRouterModel = decisionRouterModel
    self.estimatedFootprintMB = estimatedFootprintMB
  }
}

/// Hardware-aware local LLM & Single-Pass Decision Router (`/v1/ml/decide` & `/v1/ml/complete`).
public final class LocalLLMRouter: @unchecked Sendable {
  public static let shared = LocalLLMRouter()

  private static let gb: UInt64 = 1_024 * 1_024 * 1_024

  public let hardware: VaporMLHardwareProfile
  private let endpointURL: URL?
  private let session: URLSession

  public init(
    hardware: VaporMLHardwareProfile = .current,
    endpointURL: URL? = nil,
    session: URLSession? = nil
  ) {
    self.hardware = hardware
    if let endpointURL {
      self.endpointURL = endpointURL
    } else if let raw = ProcessInfo.processInfo.environment["VAPOR_LOCAL_MLX_URL"],
      !raw.isEmpty,
      let parsed = URL(string: raw)
    {
      self.endpointURL = parsed
    } else {
      self.endpointURL = nil
    }
    let cfg = URLSessionConfiguration.ephemeral
    cfg.timeoutIntervalForRequest = 8
    self.session = session ?? URLSession(configuration: cfg)
  }

  /// Selects the exact Apache-2.0 local LLM and Single-Pass Decision Router tier for the host's RAM.
  ///
  /// - `>= 32 GB` Mac: `inkling-2-mini` (`gemma-4-26b-a4b` alt) + `clef-flash-9b`
  /// - `24–31 GB` Mac: `gemma-4-e4b` + `clef-flash-9b`
  /// - `16–23 GB` Mac: `gemma-4-e4b` + `cerebellum-2b`
  /// - `8 GB` Mac & iOS: `gemma-4-e2b` + `cerebellum-2b`
  public static func selectModels(for profile: VaporMLHardwareProfile) -> LocalModelSelection {
    if profile.isIOS {
      return LocalModelSelection(
        primaryLLM: "gemma-4-e2b",
        alternateLLM: nil,
        decisionRouterModel: "cerebellum-2b",
        estimatedFootprintMB: 1_300 + 1_200
      )
    }

    let ram = profile.physicalMemoryBytes
    let decisionModel = ram >= (24 * gb) ? "clef-flash-9b" : "cerebellum-2b"
    let decisionMB = ram >= (24 * gb) ? 5_500 : 1_200

    if ram >= (32 * gb) {
      return LocalModelSelection(
        primaryLLM: "inkling-2-mini",
        alternateLLM: "gemma-4-26b-a4b",
        decisionRouterModel: decisionModel,
        estimatedFootprintMB: 18_000 + decisionMB
      )
    } else if ram >= (16 * gb) {
      return LocalModelSelection(
        primaryLLM: "gemma-4-e4b",
        alternateLLM: nil,
        decisionRouterModel: decisionModel,
        estimatedFootprintMB: 2_500 + decisionMB
      )
    } else {
      return LocalModelSelection(
        primaryLLM: "gemma-4-e2b",
        alternateLLM: nil,
        decisionRouterModel: decisionModel,
        estimatedFootprintMB: 1_300 + decisionMB
      )
    }
  }

  public var activeSelection: LocalModelSelection {
    Self.selectModels(for: hardware)
  }

  public func decide(_ request: MLDecideRequest) async throws -> MLDecideResponse {
    let options = Set(request.candidates)
    guard (2...32).contains(options.count), options.count == request.candidates.count,
      request.candidates.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 2048 }),
      request.context.utf8.count <= 65536, try request.instruction().utf8.count <= 8192
    else {
      throw URLError(.badURL)
    }
    let result: MLDecideResponse
    if endpointURL != nil {
      result = try await infer("decide", request)
    } else if activeSelection.decisionRouterModel == "clef-flash-9b" {
      guard #available(macOS 15, iOS 18, *) else {
        throw ModelArtifactStore.ArtifactError.missingArtifact("Clef requires macOS 15 or newer")
      }
      result = try await NativeInference.shared.decideWithClef(request)
    } else {
      result = try await NativeInference.shared.decideWithCerebellum(request)
    }
    guard !options.isEmpty, options.contains(result.selected),
      options == Set(result.probabilities.keys),
      result.probabilities.values.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
      abs(result.probabilities.values.reduce(0, +) - 1) < 0.001
    else { throw URLError(.cannotParseResponse) }
    return result
  }

  /// A larger machine can use an already-installed smaller model. Explicit choices are preserved.
  static func completionModel(_ requested: String?, selection: LocalModelSelection,
                              installed: (String) -> Bool) throws -> String {
    var supported = [selection.primaryLLM]
    if let alternate = selection.alternateLLM { supported.append(contentsOf: [alternate, "gemma-4-e4b"]) }
    if selection.primaryLLM != "gemma-4-e2b" { supported.append("gemma-4-e2b") }
    if let requested {
      guard supported.contains(requested) else { throw URLError(.badURL) }
      return requested
    }
    return supported.first(where: installed) ?? selection.primaryLLM
  }

  public func complete(_ request: MLCompleteRequest) async throws -> MLCompleteResponse {
    if endpointURL == nil {
      let catalog = try NativeModelCatalog.manifests()
      let store = ModelStore(root: ModelArtifactStore.shared.modelsRootURL)
      let id = try Self.completionModel(request.modelId, selection: activeSelection) { id in
        guard let manifest = catalog[id] else { return false }
        return store.installedEntry(for: manifest) != nil
      }
      return try await NativeInference.shared.complete(request, model: id)
    }
    return try await infer("complete", request)
  }

  public func embed(_ request: MLEmbedRequest) async throws -> MLEmbedResponse {
    if endpointURL == nil { return try await NativeInference.shared.embed(request) }
    let result: MLEmbedResponse = try await infer("embed", request)
    guard request.dimensions == result.dimensions, result.dimensions == 256,
      result.embeddings.count == request.inputs.count,
      result.embeddings.allSatisfy({
        $0.vecInt8.count == 256 && $0.vecBitsHex.utf8.count == 64
          && $0.vecBitsHex.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
      })
    else {
      throw URLError(.cannotParseResponse)
    }
    return result
  }

  public func icon(_ request: MLIconRequest, fallback: LocalIconGenerator) async throws
    -> MLIconResponse
  {
    try await NativeInference.shared.icon(request, fallback: fallback)
  }

  private func infer<Input: Encodable, Output: Decodable>(_ operation: String, _ input: Input)
    async throws -> Output
  {
    guard let endpointURL,
      endpointURL.scheme == "http", ["127.0.0.1", "[::1]"].contains(endpointURL.host),
      endpointURL.user == nil, endpointURL.password == nil,
      let url = URL(string: "/v1/ml/" + operation, relativeTo: endpointURL)
    else {
      throw ModelArtifactStore.ArtifactError.missingArtifact("local inference worker")
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode(input)
    let (data, response) = try await session.data(for: request, delegate: LocalOnly())
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw URLError(.badServerResponse)
    }
    return try JSONDecoder().decode(Output.self, from: data)
  }

  private final class LocalOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
}

extension MLDecideRequest {
  /// Preserve caller schema criteria when converting one typed selection to a model question.
  func instruction() throws -> String {
    guard !schema.isEmpty else { return taskKind }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return taskKind + "\n" + String(decoding: try encoder.encode(schema), as: UTF8.self)
  }
}
