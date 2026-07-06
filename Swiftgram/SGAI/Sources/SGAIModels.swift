import Foundation
import Postbox
import TelegramCore

public enum SGAIModality: String, Codable, Equatable {
    case text
    case image
}

public enum SGAIServicePhase: String, Codable, Equatable {
    case notStarted
    case needsConsent
    case downloadingModel
    case initializingDatabase
    case indexing
    case ready
    case failed
}

public struct SGAIStatus: Codable, Equatable {
    public var phase: SGAIServicePhase
    public var indexedChunks: Int
    public var indexedMessages: Int
    public var eligibleMessages: Int
    public var eligiblePeers: Int
    public var modelId: String?
    public var modelVersion: String?
    public var vectorExtensionAvailable: Bool
    public var lastError: String?

    public var progress: Double {
        guard self.eligibleMessages > 0 else {
            return self.phase == .ready ? 1.0 : 0.0
        }
        return min(1.0, Double(self.indexedMessages) / Double(self.eligibleMessages))
    }

    public init(phase: SGAIServicePhase, indexedChunks: Int = 0, indexedMessages: Int = 0, eligibleMessages: Int = 0, eligiblePeers: Int = 0, modelId: String? = nil, modelVersion: String? = nil, vectorExtensionAvailable: Bool = false, lastError: String? = nil) {
        self.phase = phase
        self.indexedChunks = indexedChunks
        self.indexedMessages = indexedMessages
        self.eligibleMessages = eligibleMessages
        self.eligiblePeers = eligiblePeers
        self.modelId = modelId
        self.modelVersion = modelVersion
        self.vectorExtensionAvailable = vectorExtensionAvailable
        self.lastError = lastError
    }
}

public struct SGAIModelManifest: Codable, Equatable {
    public var modelId: String
    public var version: String
    public var sha256: String?
    public var url: String?
    public var dimension: Int
    public var supportsText: Bool
    public var supportsImages: Bool

    public static let builtInFallback = SGAIModelManifest(
        modelId: "sgai.deterministic-local",
        version: "1",
        sha256: nil,
        url: nil,
        dimension: 384,
        supportsText: true,
        supportsImages: true
    )
}

public struct SGAISemanticResult: Codable, Equatable {
    public var peerId: PeerId
    public var messageId: MessageId
    public var sourceMessageIds: [MessageId]
    public var chunkId: String
    public var score: Float
    public var snippet: String
    public var modality: SGAIModality
    public var timestamp: Int32

    public init(peerId: PeerId, messageId: MessageId, sourceMessageIds: [MessageId], chunkId: String, score: Float, snippet: String, modality: SGAIModality, timestamp: Int32) {
        self.peerId = peerId
        self.messageId = messageId
        self.sourceMessageIds = sourceMessageIds
        self.chunkId = chunkId
        self.score = score
        self.snippet = snippet
        self.modality = modality
        self.timestamp = timestamp
    }
}

public struct SGAIAskResponse: Codable, Equatable {
    public var answer: String
    public var sources: [SGAISemanticResult]
    public var isFoundationModelGenerated: Bool

    public init(answer: String, sources: [SGAISemanticResult], isFoundationModelGenerated: Bool) {
        self.answer = answer
        self.sources = sources
        self.isFoundationModelGenerated = isFoundationModelGenerated
    }
}

public struct SGAIAGIPreview: Codable, Equatable {
    public var sanitizedText: String
    public var replacementCount: Int
    public var bundleMessageCount: Int

    public init(sanitizedText: String, replacementCount: Int, bundleMessageCount: Int) {
        self.sanitizedText = sanitizedText
        self.replacementCount = replacementCount
        self.bundleMessageCount = bundleMessageCount
    }
}

struct SGAIChunk {
    var chunkId: String
    var peerId: PeerId
    var messageId: MessageId
    var sourceMessageIds: [MessageId]
    var minTimestamp: Int32
    var maxTimestamp: Int32
    var text: String
    var snippet: String
    var modality: SGAIModality
    var embedding: [Float]
}
