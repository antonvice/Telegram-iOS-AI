import Foundation
import CoreML
import NaturalLanguage

/**
 * Lightweight text embedding engine for semantic search
 * Uses Apple's built-in text embedding capabilities for on-device processing
 */
public final class TextEmbeddingEngine {
    
    // MARK: - Types
    
    public struct EmbeddingVector {
        public let dimensions: Int
        public let values: [Float]
        
        public init(values: [Float]) {
            self.values = values
            self.dimensions = values.count
        }
        
        /// Calculate cosine similarity with another vector
        public func cosineSimilarity(to other: EmbeddingVector) -> Float {
            guard self.dimensions == other.dimensions else { return 0.0 }
            
            let dotProduct = zip(self.values, other.values)
                .map { $0 * $1 }
                .reduce(0, +)
            
            let magnitudeA = sqrt(self.values.map { $0 * $0 }.reduce(0, +))
            let magnitudeB = sqrt(other.values.map { $0 * $0 }.reduce(0, +))
            
            guard magnitudeA > 0 && magnitudeB > 0 else { return 0.0 }
            
            return dotProduct / (magnitudeA * magnitudeB)
        }
    }
    
    public enum EmbeddingError: Error {
        case modelNotAvailable
        case invalidInput
        case processingFailed
        case unsupportedLanguage
    }
    
    // MARK: - Properties
    
    private let nlEmbedding: NLEmbedding?
    private let queue = DispatchQueue(label: "SemanticSearch.TextEmbedding", qos: .background)
    
    // MARK: - Initialization
    
    public init() {
        // Try to use the latest available embedding model
        // NLEmbedding supports multiple languages and is lightweight
        self.nlEmbedding = NLEmbedding.wordEmbedding(for: .english)
    }
    
    // MARK: - Public Methods
    
    /// Generate embeddings for a text string
    public func embed(text: String, completion: @escaping (Result<EmbeddingVector, EmbeddingError>) -> Void) {
        queue.async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async {
                    completion(.failure(.processingFailed))
                }
                return
            }
            
            let result = self.generateEmbedding(for: text)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
    
    /// Synchronous embedding generation (use carefully, prefer async version)
    public func embedSync(text: String) -> Result<EmbeddingVector, EmbeddingError> {
        return generateEmbedding(for: text)
    }
    
    /// Batch embedding generation for multiple texts
    public func embedBatch(texts: [String], completion: @escaping ([Result<EmbeddingVector, EmbeddingError>]) -> Void) {
        queue.async { [weak self] in
            guard let self = self else {
                let failures = texts.map { _ in Result<EmbeddingVector, EmbeddingError>.failure(.processingFailed) }
                DispatchQueue.main.async {
                    completion(failures)
                }
                return
            }
            
            let results = texts.map { self.generateEmbedding(for: $0) }
            DispatchQueue.main.async {
                completion(results)
            }
        }
    }
    
    // MARK: - Private Methods
    
    private func generateEmbedding(for text: String) -> Result<EmbeddingVector, EmbeddingError> {
        guard let nlEmbedding = self.nlEmbedding else {
            return .failure(.modelNotAvailable)
        }
        
        // Clean and preprocess text
        let cleanText = preprocessText(text)
        guard !cleanText.isEmpty else {
            return .failure(.invalidInput)
        }
        
        // For NLEmbedding, we need to create sentence-level embeddings
        // by averaging word embeddings
        return createSentenceEmbedding(from: cleanText, using: nlEmbedding)
    }
    
    private func preprocessText(_ text: String) -> String {
        // Basic text cleaning
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        
        // Limit length to prevent memory issues
        if cleaned.count > 1000 {
            return String(cleaned.prefix(1000))
        }
        
        return cleaned
    }
    
    private func createSentenceEmbedding(from text: String, using nlEmbedding: NLEmbedding) -> Result<EmbeddingVector, EmbeddingError> {
        // Tokenize the text
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        
        var wordVectors: [EmbeddingVector] = []
        var wordCount = 0
        let maxWords = 50 // Limit to prevent performance issues
        
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { tokenRange, _ in
            guard wordCount < maxWords else { return false }
            
            let word = String(text[tokenRange])
            if let vector = nlEmbedding.vector(for: word) {
                let embeddingVector = EmbeddingVector(values: vector)
                wordVectors.append(embeddingVector)
                wordCount += 1
            }
            return true
        }
        
        guard !wordVectors.isEmpty else {
            return .failure(.processingFailed)
        }
        
        // Create sentence embedding by averaging word embeddings
        let dimensions = wordVectors[0].dimensions
        var averagedValues = Array(repeating: Float(0), count: dimensions)
        
        for vector in wordVectors {
            for i in 0..<dimensions {
                averagedValues[i] += vector.values[i]
            }
        }
        
        // Normalize by word count
        let wordCountFloat = Float(wordVectors.count)
        for i in 0..<dimensions {
            averagedValues[i] /= wordCountFloat
        }
        
        return .success(EmbeddingVector(values: averagedValues))
    }
}