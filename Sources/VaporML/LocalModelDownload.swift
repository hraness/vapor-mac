import Foundation
import HranessModels

public struct LocalModelDownload: Identifiable, Sendable {
    public let id: String
    public let bytes: Int64
    public let installed: Bool

    public static func inventory() throws -> [Self] {
        let store = ModelStore(root: ModelArtifactStore.shared.modelsRootURL)
        var manifests = try NativeModelCatalog.manifests()
        manifests["parakeet-ultra"] = ParakeetArtifacts.manifest
        return manifests.map { id, manifest in
            Self(id: id, bytes: manifest.files.reduce(0) { $0 + $1.bytes },
                 installed: store.installedEntry(for: manifest) != nil)
        }.sorted { $0.id < $1.id }
    }

    public func install() async throws {
        if id == "parakeet-ultra" { try await ModelArtifactStore.shared.installDictationModel() }
        else { try await NativeModelCatalog.install(id) }
    }
}
