import CryptoKit
import Foundation

public final class SGAIModelManager {
    public static let defaultManifestURLString = ""

    private let basePath: String

    init(basePath: String) {
        self.basePath = basePath
    }

    public func loadManifest() -> SGAIModelManifest {
        let manifestPath = self.basePath + "/model-manifest.json"
        if let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)), let manifest = try? JSONDecoder().decode(SGAIModelManifest.self, from: data) {
            return manifest
        }
        return .builtInFallback
    }

    func prepareModel(manifestURLString: String = SGAIModelManager.defaultManifestURLString) throws -> SGAIModelManifest {
        try FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true, attributes: nil)

        guard !manifestURLString.isEmpty, let manifestURL = URL(string: manifestURLString) else {
            let manifest = SGAIModelManifest.builtInFallback
            try self.persistManifest(manifest)
            return manifest
        }

        let manifestData = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(SGAIModelManifest.self, from: manifestData)
        if let urlString = manifest.url, let modelURL = URL(string: urlString) {
            let modelData = try Data(contentsOf: modelURL)
            if let sha256 = manifest.sha256, !sha256.isEmpty {
                let digest = SHA256.hash(data: modelData).map { String(format: "%02x", $0) }.joined()
                guard digest == sha256.lowercased() else {
                    throw SGAIModelManagerError.checksumMismatch
                }
            }
            let modelPath = self.basePath + "/\(manifest.modelId)-\(manifest.version).mlmodelc"
            try modelData.write(to: URL(fileURLWithPath: modelPath), options: .atomic)
        }
        try self.persistManifest(manifest)
        return manifest
    }

    private func persistManifest(_ manifest: SGAIModelManifest) throws {
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: URL(fileURLWithPath: self.basePath + "/model-manifest.json"), options: .atomic)
    }
}

enum SGAIModelManagerError: Error {
    case checksumMismatch
}
