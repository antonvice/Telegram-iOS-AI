import Foundation
import Postbox

/**
 * Simple vector index for semantic search
 * Stores message embeddings and performs similarity search
 */
public final class VectorIndex {
    
    // MARK: - Types
    
    public struct IndexedMessage {
        public let messageId: MessageId
        public let text: String
        public let embedding: TextEmbeddingEngine.EmbeddingVector
        public let timestamp: Int32
        
        public init(messageId: MessageId, text: String, embedding: TextEmbeddingEngine.EmbeddingVector, timestamp: Int32) {
            self.messageId = messageId
            self.text = text
            self.embedding = embedding
            self.timestamp = timestamp
        }
    }
    
    public struct SearchResult {
        public let message: IndexedMessage
        public let similarity: Float
        
        public init(message: IndexedMessage, similarity: Float) {
            self.message = message
            self.similarity = similarity
        }
    }
    
    // MARK: - Properties
    
    private var indexedMessages: [MessageId: IndexedMessage] = [:]
    private let queue = DispatchQueue(label: "SemanticSearch.VectorIndex", attributes: .concurrent)
    private let maxIndexSize = 10000 // Limit memory usage
    
    // MARK: - Initialization
    
    public init() {}
    
    // MARK: - Public Methods
    
    /// Add or update a message in the index
    public func indexMessage(_ message: IndexedMessage) {
        queue.async(flags: .barrier) { [weak self] in
            guard let self = self else { return }
            
            self.indexedMessages[message.messageId] = message
            
            // Maintain index size limit
            if self.indexedMessages.count > self.maxIndexSize {
                self.pruneOldestEntries()
            }
        }
    }
    
    /// Remove a message from the index
    public func removeMessage(messageId: MessageId) {
        queue.async(flags: .barrier) { [weak self] in
            self?.indexedMessages.removeValue(forKey: messageId)
        }
    }
    
    /// Search for similar messages
    public func search(query: TextEmbeddingEngine.EmbeddingVector, limit: Int = 20, minSimilarity: Float = 0.3, completion: @escaping ([SearchResult]) -> Void) {
        queue.async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async {
                    completion([])
                }
                return
            }
            
            let results = self.performSearch(query: query, limit: limit, minSimilarity: minSimilarity)
            DispatchQueue.main.async {
                completion(results)
            }
        }
    }
    
    /// Get index statistics
    public func getStats(completion: @escaping (Int) -> Void) {
        queue.async { [weak self] in
            let count = self?.indexedMessages.count ?? 0
            DispatchQueue.main.async {
                completion(count)
            }
        }
    }
    
    /// Clear the entire index
    public func clearIndex() {
        queue.async(flags: .barrier) { [weak self] in
            self?.indexedMessages.removeAll()
        }
    }
    
    // MARK: - Private Methods
    
    private func performSearch(query: TextEmbeddingEngine.EmbeddingVector, limit: Int, minSimilarity: Float) -> [SearchResult] {
        var results: [SearchResult] = []
        
        for (_, indexedMessage) in indexedMessages {
            let similarity = query.cosineSimilarity(to: indexedMessage.embedding)
            
            if similarity >= minSimilarity {
                results.append(SearchResult(message: indexedMessage, similarity: similarity))
            }
        }
        
        // Sort by similarity (highest first) and limit results
        results.sort { $0.similarity > $1.similarity }
        
        if results.count > limit {
            results = Array(results.prefix(limit))
        }
        
        return results
    }
    
    private func pruneOldestEntries() {
        // Remove 20% of oldest messages to make room for new ones
        let messagesToRemove = Int(Double(indexedMessages.count) * 0.2)
        
        let sortedByTimestamp = indexedMessages.values.sorted { $0.timestamp < $1.timestamp }
        let toRemove = Array(sortedByTimestamp.prefix(messagesToRemove))
        
        for message in toRemove {
            indexedMessages.removeValue(forKey: message.messageId)
        }
    }
}