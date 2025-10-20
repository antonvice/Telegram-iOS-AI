import Foundation

#if DEBUG

/**
 * Simple test class for semantic search functionality
 * Only compiled in debug builds
 */
public final class SemanticSearchTest {
    
    public static func runBasicTests() {
        print("🔍 Running SemanticSearch basic tests...")
        
        testEmbeddingEngine()
        testVectorIndex()
        
        print("✅ SemanticSearch basic tests completed!")
    }
    
    private static func testEmbeddingEngine() {
        print("Testing TextEmbeddingEngine...")
        
        let engine = TextEmbeddingEngine()
        
        let expectation = DispatchSemaphore(value: 0)
        
        engine.embed(text: "Hello world, this is a test message") { result in
            switch result {
            case .success(let embedding):
                print("✅ Embedding generated successfully with \\(embedding.dimensions) dimensions")
                
                // Test similarity with similar text
                engine.embed(text: "Hello there, this is a test message") { result2 in
                    switch result2 {
                    case .success(let embedding2):
                        let similarity = embedding.cosineSimilarity(to: embedding2)
                        print("✅ Similarity between similar texts: \\(similarity)")
                        
                    case .failure(let error):
                        print("❌ Failed to generate second embedding: \\(error)")
                    }
                    expectation.signal()
                }
                
            case .failure(let error):
                print("❌ Failed to generate embedding: \\(error)")
                expectation.signal()
            }
        }
        
        expectation.wait()
    }
    
    private static func testVectorIndex() {
        print("Testing VectorIndex...")
        
        // This is a simplified test since we can't easily create Message objects here
        let engine = TextEmbeddingEngine()
        let index = VectorIndex()
        
        let expectation = DispatchSemaphore(value: 0)
        
        engine.embed(text: "Test message about cats") { result in
            switch result {
            case .success(let embedding):
                // Create a mock MessageId for testing
                let mockMessageId = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: 1)
                
                let testMessage = VectorIndex.IndexedMessage(
                    messageId: mockMessageId,
                    text: "Test message about cats",
                    embedding: embedding,
                    timestamp: Int32(Date().timeIntervalSince1970)
                )
                
                index.indexMessage(testMessage)
                
                // Test search
                engine.embed(text: "cats and animals") { result2 in
                    switch result2 {
                    case .success(let queryEmbedding):
                        index.search(query: queryEmbedding) { results in
                            if !results.isEmpty {
                                print("✅ Search found \\(results.count) results")
                                print("✅ Best match similarity: \\(results[0].similarity)")
                            } else {
                                print("❌ No search results found")
                            }
                            expectation.signal()
                        }
                        
                    case .failure(let error):
                        print("❌ Failed to generate query embedding: \\(error)")
                        expectation.signal()
                    }
                }
                
            case .failure(let error):
                print("❌ Failed to generate test embedding: \\(error)")
                expectation.signal()
            }
        }
        
        expectation.wait()
    }
}

#endif