import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext

/**
 * Main semantic search manager
 * Coordinates text embedding, indexing, and search operations
 */
public final class SemanticSearchManager {
    
    // MARK: - Types
    
    public struct SemanticSearchResult {
        public let messageId: MessageId
        public let text: String
        public let similarity: Float
        public let timestamp: Int32
        
        public init(messageId: MessageId, text: String, similarity: Float, timestamp: Int32) {
            self.messageId = messageId
            self.text = text
            self.similarity = similarity
            self.timestamp = timestamp
        }
    }
    
    public enum SearchError: Error {
        case embeddingFailed
        case indexNotReady
        case queryTooShort
    }
    
    // MARK: - Properties
    
    private let embeddingEngine: TextEmbeddingEngine
    private let vectorIndex: VectorIndex
    private let backgroundQueue = DispatchQueue(label: "SemanticSearch.Background", qos: .utility)
    private var isIndexing = false
    
    // MARK: - Initialization
    
    public init() {
        self.embeddingEngine = TextEmbeddingEngine()
        self.vectorIndex = VectorIndex()
    }
    
    // MARK: - Public Methods
    
    /// Perform semantic search with a text query
    public func search(query: String, limit: Int = 20) -> Signal<[SemanticSearchResult], SearchError> {
        return Signal { [weak self] subscriber in
            guard let self = self else {
                subscriber.putError(.indexNotReady)
                return EmptyDisposable
            }
            
            // Validate query length
            let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleanQuery.count >= 3 else {
                subscriber.putError(.queryTooShort)
                return EmptyDisposable
            }
            
            // Generate embedding for the query
            self.embeddingEngine.embed(text: cleanQuery) { result in
                switch result {
                case .success(let queryEmbedding):
                    // Search the vector index
                    self.vectorIndex.search(query: queryEmbedding, limit: limit) { searchResults in
                        let semanticResults = searchResults.map { searchResult in
                            SemanticSearchResult(
                                messageId: searchResult.message.messageId,
                                text: searchResult.message.text,
                                similarity: searchResult.similarity,
                                timestamp: searchResult.message.timestamp
                            )
                        }
                        subscriber.putNext(semanticResults)
                        subscriber.putCompletion()
                    }
                case .failure(_):
                    subscriber.putError(.embeddingFailed)
                }
            }
            
            return EmptyDisposable
        }
    }
    
    /// Index a new message (called when messages are received/updated)
    public func indexMessage(_ message: Message) {
        backgroundQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Extract text from message
            let messageText = self.extractTextFromMessage(message)
            guard !messageText.isEmpty else { return }
            
            // Generate embedding
            let embeddingResult = self.embeddingEngine.embedSync(text: messageText)
            
            switch embeddingResult {
            case .success(let embedding):
                let indexedMessage = VectorIndex.IndexedMessage(
                    messageId: message.id,
                    text: messageText,
                    embedding: embedding,
                    timestamp: message.timestamp
                )
                self.vectorIndex.indexMessage(indexedMessage)
                
            case .failure(let error):
                print("Failed to embed message \\(message.id): \\(error)")
            }
        }
    }
    
    /// Index a batch of messages (for initial indexing or catch-up)
    public func indexMessages(_ messages: [Message], completion: @escaping (Int) -> Void) {
        backgroundQueue.async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(0) }
                return
            }
            
            self.isIndexing = true
            var indexedCount = 0
            
            let dispatchGroup = DispatchGroup()
            
            for message in messages {
                let messageText = self.extractTextFromMessage(message)
                guard !messageText.isEmpty else { continue }
                
                dispatchGroup.enter()
                
                self.embeddingEngine.embed(text: messageText) { result in
                    defer { dispatchGroup.leave() }
                    
                    switch result {
                    case .success(let embedding):
                        let indexedMessage = VectorIndex.IndexedMessage(
                            messageId: message.id,
                            text: messageText,
                            embedding: embedding,
                            timestamp: message.timestamp
                        )
                        self.vectorIndex.indexMessage(indexedMessage)
                        indexedCount += 1
                        
                    case .failure(_):
                        break // Skip failed embeddings
                    }
                }
            }
            
            dispatchGroup.notify(queue: DispatchQueue.main) {
                self.isIndexing = false
                completion(indexedCount)
            }
        }
    }
    
    /// Remove a message from the index
    public func removeMessage(messageId: MessageId) {
        vectorIndex.removeMessage(messageId: messageId)
    }
    
    /// Get index statistics
    public func getIndexStats() -> Signal<Int, NoError> {
        return Signal { [weak self] subscriber in
            self?.vectorIndex.getStats { count in
                subscriber.putNext(count)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    
    /// Clear the entire index
    public func clearIndex() {
        vectorIndex.clearIndex()
    }
    
    // MARK: - Private Methods
    
    private func extractTextFromMessage(_ message: Message) -> String {
        var textContent: String = ""
        
        // Extract text from message content
        for media in message.media {
            switch media {
            case let textMedia as TelegramMediaFile:
                if let fileName = textMedia.fileName {
                    textContent += " " + fileName
                }
                
            default:
                break
            }
        }
        
        // Add message text
        textContent += " " + message.text
        
        // Clean and return
        return textContent.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}