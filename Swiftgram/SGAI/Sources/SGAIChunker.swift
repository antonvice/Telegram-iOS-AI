import Foundation
import Postbox
import TelegramCore

final class SGAIChunker {
    private let accountPeerId: PeerId
    private let embeddingEngine: SGAIEmbeddingEngine

    init(accountPeerId: PeerId, embeddingEngine: SGAIEmbeddingEngine) {
        self.accountPeerId = accountPeerId
        self.embeddingEngine = embeddingEngine
    }

    func chunks(peerId: PeerId, messages: [Message]) -> [SGAIChunk] {
        let eligibleMessages = messages.filter { message in
            return !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var result: [SGAIChunk] = []
        let windowSize = 5
        let stride = 2
        var index = 0
        if !eligibleMessages.isEmpty {
            while index < eligibleMessages.count {
                let end = min(index + windowSize, eligibleMessages.count)
                let window = Array(eligibleMessages[index ..< end])
                result.append(self.makeTextChunk(peerId: peerId, messages: window))
                if end == eligibleMessages.count {
                    break
                }
                index += stride
            }
        }

        for message in messages {
            result.append(contentsOf: self.imageChunks(peerId: peerId, message: message))
        }
        return result
    }

    private func makeTextChunk(peerId: PeerId, messages: [Message]) -> SGAIChunk {
        let lines = messages.map { message -> String in
            let speaker = message.author?.id == self.accountPeerId ? "Me" : "Contact"
            return "\(speaker): \(message.text)"
        }
        let text = lines.joined(separator: "\n")
        let firstMessage = messages[0]
        let lastMessage = messages[messages.count - 1]
        let chunkId = "\(peerId.toInt64())-\(firstMessage.id.namespace)-\(firstMessage.id.id)-\(lastMessage.id.id)-text"
        let snippet = String(text.prefix(240))
        return SGAIChunk(
            chunkId: chunkId,
            peerId: peerId,
            messageId: firstMessage.id,
            sourceMessageIds: messages.map { $0.id },
            minTimestamp: firstMessage.timestamp,
            maxTimestamp: lastMessage.timestamp,
            text: text,
            snippet: snippet,
            modality: .text,
            embedding: self.embeddingEngine.embedText(text)
        )
    }

    private func imageChunks(peerId: PeerId, message: Message) -> [SGAIChunk] {
        var result: [SGAIChunk] = []
        for media in message.media {
            guard let image = media as? TelegramMediaImage else {
                continue
            }
            let speaker = message.author?.id == self.accountPeerId ? "Me" : "Contact"
            let caption = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let text: String
            if caption.isEmpty {
                text = "\(speaker) shared an image. image_id=\(image.imageId.namespace):\(image.imageId.id)"
            } else {
                text = "\(speaker) shared an image. Caption: \(caption) image_id=\(image.imageId.namespace):\(image.imageId.id)"
            }
            let chunkId = "\(peerId.toInt64())-\(message.id.namespace)-\(message.id.id)-\(image.imageId.namespace)-\(image.imageId.id)-image"
            result.append(SGAIChunk(
                chunkId: chunkId,
                peerId: peerId,
                messageId: message.id,
                sourceMessageIds: [message.id],
                minTimestamp: message.timestamp,
                maxTimestamp: message.timestamp,
                text: text,
                snippet: String(text.prefix(240)),
                modality: .image,
                embedding: self.embeddingEngine.embedImageReference(text)
            ))
        }
        return result
    }
}
