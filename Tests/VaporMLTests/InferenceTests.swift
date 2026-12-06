import CryptoKit
import Foundation
import MLX
import VaporMacCore
import XCTest

@testable import VaporML

final class InferenceTests: XCTestCase, @unchecked Sendable {
  func testEmbeddingQuantizationPreservesSignsAndCosineScale() throws {
    var vector = [Float](repeating: -0.5, count: 256)
    vector[0] = 1
    vector[7] = 0.5
    let item = try NativeInference.quantize(vector)
    XCTAssertEqual(Array(item.vecInt8.prefix(3)), [127, -64, -64])
    XCTAssertEqual(item.vecBitsHex, "81" + String(repeating: "00", count: 31))
    XCTAssertThrowsError(try NativeInference.quantize([Float.nan]))
  }

  func testDecisionRejectsDuplicateCandidatesBeforeLoading() async {
    let router = LocalLLMRouter()
    do {
      _ = try await router.decide(
        .init(taskKind: "Classify", context: "Sample", candidates: ["a", "a"]))
      XCTFail("Expected invalid candidate list")
    } catch let error as URLError {
      XCTAssertEqual(error.code, .badURL)
    } catch { XCTFail("Unexpected error: \(error)") }
  }

  func testLargerMacUsesInstalledSmallerModelWithoutSubstitutingAnExplicitChoice() throws {
    let large = LocalLLMRouter.selectModels(for: .init(physicalMemoryBytes: 36 << 30, isIOS: false))
    XCTAssertEqual(try LocalLLMRouter.completionModel(nil, selection: large) { $0 == "gemma-4-e4b" }, "gemma-4-e4b")
    XCTAssertEqual(try LocalLLMRouter.completionModel("inkling-2-mini", selection: large) { _ in false }, "inkling-2-mini")
    let phone = LocalLLMRouter.selectModels(for: .init(physicalMemoryBytes: 8 << 30, isIOS: true))
    XCTAssertThrowsError(try LocalLLMRouter.completionModel("gemma-4-26b-a4b", selection: phone) { _ in true })
  }

  func testManifestInventoryIncludesInferenceFiles() throws {
    let catalog = try NativeModelCatalog.manifests()
    XCTAssertEqual(
      Set(catalog.keys),
      [
        "embeddinggemma-2", "inkling-2-mini", "gemma-4-e4b",
        "gemma-4-e2b", "gemma-4-26b-a4b", "bonsai-image", "cerebellum-2b", "clef-flash-9b",
      ])
    let decision = try XCTUnwrap(catalog["cerebellum-2b"])
    XCTAssertTrue(decision.files.contains { $0.path == "heads.pt" })
  }

  /// Set the model ID and a dedicated VAPOR_MODELS_DIR to qualify the local inference entry point.
  func testInstalledModelQualification() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let id = env["VAPOR_QUALIFY_MODEL"], env["VAPOR_MODELS_DIR"] != nil else {
      throw XCTSkip("Requires a designated model and qualification store")
    }
    if let library = env["VAPOR_QUALIFY_METALLIB"] { GPU.metallib = URL(fileURLWithPath: library) }
    let engine = NativeInference.shared
    switch id {
    case "embeddinggemma-2":
      let request = MLEmbedRequest(inputs: [
        "A kitten sleeps on the sofa", "A diesel freight locomotive carries coal",
        "A young cat naps on the couch",
      ])
      let response = try await engine.embed(request)
      let vectors = response.embeddings.map { $0.vecInt8.map(Double.init) }
      func cosine(_ x: [Double], _ y: [Double]) -> Double {
        func dot(_ x: [Double], _ y: [Double]) -> Double {
          zip(x, y).reduce(0) { $0 + $1.0 * $1.1 }
        }
        return dot(x, y) / (dot(x, x) * dot(y, y)).squareRoot()
      }
      XCTAssertEqual(vectors.count, 3)
      XCTAssertGreaterThan(cosine(vectors[0], vectors[2]), cosine(vectors[0], vectors[1]))
    case "cerebellum-2b", "clef-flash-9b":
      let request = MLDecideRequest(
        taskKind: "Which team should handle this support ticket?",
        context: "The customer's card was charged twice for the same purchase.",
        candidates: ["billing", "technical support", "warehouse"])
      let response: MLDecideResponse
      if id == "cerebellum-2b" {
        response = try await engine.decideWithCerebellum(request)
      } else if #available(macOS 15, iOS 18, *) {
        response = try await engine.decideWithClef(request)
      } else {
        throw XCTSkip("Clef requires Core ML multifunction support")
      }
      XCTAssertEqual(response.modelId, id)
      XCTAssertEqual(response.selected, "billing")
      XCTAssertEqual(response.probabilities.values.reduce(0, +), 1, accuracy: 0.001)
      if id == "cerebellum-2b" { XCTAssertNotNil(response.escalateProbability) }
    case "bonsai-image":
      let result = try await engine.icon(
        .init(seedKey: "testing", prompt: "A blue fox on a charcoal background"), fallback: .shared)
      XCTAssertTrue(result.generator.contains("bonsai-image-ternary"), result.generator)
      let png = try XCTUnwrap(Data(base64Encoded: result.pngBase64))
      XCTAssertEqual(
        SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined(), result.sha256)
      XCTAssertEqual(Array(png[16..<24]), [0, 0, 0, 128, 0, 0, 0, 128])
    case "gemma-4-e2b", "gemma-4-e4b", "gemma-4-26b-a4b", "inkling-2-mini":
      let response = try await engine.complete(
        .init(
          prompt: "Name the planet we live on. Answer in one word.", maxTokens: 12, temperature: 0),
        model: id)
      XCTAssertEqual(response.modelId, id)
      XCTAssertTrue(response.text.lowercased().contains("earth"), response.text)
    default: XCTFail("Unknown qualification model: \(id)")
    }
  }
}
