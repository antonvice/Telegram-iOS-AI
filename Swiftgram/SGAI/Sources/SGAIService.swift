import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public final class SGAIService {
    public static let shared = SGAIService()

    private let lock = NSLock()
    private var stores: [String: SGAIIndexStore] = [:]

    private init() {
    }

    public func status(account: Account) -> SGAIStatus {
        do {
            let manifest = SGAIModelManager(basePath: self.modelPath(account: account)).loadManifest()
            let store = try self.store(account: account, manifest: manifest)
            return store.status(manifest: manifest)
        } catch {
            return SGAIStatus(phase: .failed, lastError: "\(error)")
        }
    }

    public func bootstrap(account: Account, allowWiFiImageFetch: Bool) -> Signal<SGAIStatus, NoError> {
        return self.bootstrap(account: account, allowWiFiImageFetch: allowWiFiImageFetch, reset: false)
    }

    public func reindex(account: Account, allowWiFiImageFetch: Bool) -> Signal<SGAIStatus, NoError> {
        return self.bootstrap(account: account, allowWiFiImageFetch: allowWiFiImageFetch, reset: true)
    }

    private func bootstrap(account: Account, allowWiFiImageFetch: Bool, reset: Bool) -> Signal<SGAIStatus, NoError> {
        return Signal { subscriber in
            let disposable = MetaDisposable()
            Queue.concurrentDefaultQueue().async {
                do {
                    let modelManager = SGAIModelManager(basePath: self.modelPath(account: account))
                    let manifest = try modelManager.prepareModel()
                    let store = try self.store(account: account, manifest: manifest)
                    if reset {
                        try store.resetIndex()
                    }
                    store.setPhase(.initializingDatabase)
                    subscriber.putNext(store.status(manifest: manifest))
                    store.setConsent(allowWiFiImageFetch: allowWiFiImageFetch)
                    store.setPhase(.indexing)
                    subscriber.putNext(store.status(manifest: manifest))

                    let embeddingEngine = SGAIEmbeddingEngine(manifest: manifest)
                    let chunker = SGAIChunker(accountPeerId: account.peerId, embeddingEngine: embeddingEngine)
                    let cutoff = Int32(Date().timeIntervalSince1970) - 30 * 24 * 60 * 60
                    let indexed = account.postbox.transaction { transaction -> (chunks: [SGAIChunk], messages: Int, peers: Int) in
                        var chunks: [SGAIChunk] = []
                        var messageCount = 0
                        var peerCount = 0
                        var peerIds = transaction.chatListGetAllPeerIds(groupId: .root)
                        peerIds.append(contentsOf: transaction.chatListGetAllPeerIds(groupId: Namespaces.PeerGroup.archive))
                        var seenPeerIds = Set<PeerId>()

                        for peerId in peerIds {
                            if peerId == account.peerId || seenPeerIds.contains(peerId) {
                                continue
                            }
                            seenPeerIds.insert(peerId)
                            guard let peer = transaction.getPeer(peerId) as? TelegramUser, peer.botInfo == nil else {
                                continue
                            }
                            peerCount += 1
                            var messages: [Message] = []
                            transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, reversed: true) { message in
                                if message.timestamp < cutoff {
                                    return false
                                }
                                if !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || message.media.contains(where: { $0 is TelegramMediaImage }) {
                                    messages.append(message)
                                }
                                return true
                            }
                            messages.reverse()
                            messageCount += messages.count
                            chunks.append(contentsOf: chunker.chunks(peerId: peerId, messages: messages))
                        }
                        return (chunks, messageCount, peerCount)
                    }
                    |> take(1)

                    disposable.set(indexed.start(next: { indexed in
                        Queue.concurrentDefaultQueue().async {
                            do {
                                store.setIndexingTotals(eligibleMessages: indexed.messages, eligiblePeers: indexed.peers)
                                subscriber.putNext(store.status(manifest: manifest))
                                let batchSize = 128
                                var offset = 0
                                while offset < indexed.chunks.count {
                                    let end = min(offset + batchSize, indexed.chunks.count)
                                    try store.insert(chunks: Array(indexed.chunks[offset ..< end]), manifest: manifest)
                                    offset = end
                                    subscriber.putNext(store.status(manifest: manifest))
                                }
                                store.setPhase(.ready)
                                subscriber.putNext(store.status(manifest: manifest))
                            } catch {
                                store.setPhase(.failed, error: "\(error)")
                                subscriber.putNext(store.status(manifest: manifest))
                            }
                            subscriber.putCompletion()
                        }
                    }))
                } catch {
                    do {
                        let manifest = SGAIModelManifest.builtInFallback
                        let store = try self.store(account: account, manifest: manifest)
                        store.setPhase(.failed, error: "\(error)")
                        subscriber.putNext(store.status(manifest: manifest))
                    } catch {
                        subscriber.putNext(SGAIStatus(phase: .failed, lastError: "\(error)"))
                    }
                    subscriber.putCompletion()
                }
            }
            return ActionDisposable {
                disposable.dispose()
            }
        }
    }

    public func semanticSearch(account: Account, query: String, peerId: PeerId? = nil, limit: Int = 10) -> Signal<[SGAISemanticResult], NoError> {
        return Signal { subscriber in
            Queue.concurrentDefaultQueue().async {
                do {
                    let manifest = SGAIModelManager(basePath: self.modelPath(account: account)).loadManifest()
                    let store = try self.store(account: account, manifest: manifest)
                    let embedding = SGAIEmbeddingEngine(manifest: manifest).embedText(query)
                    subscriber.putNext(store.search(query: query, queryEmbedding: embedding, peerId: peerId, limit: limit))
                } catch {
                    subscriber.putNext([])
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    public func semanticSearchMessages(account: Account, query: String, peerId: PeerId? = nil, limit: Int = 10) -> Signal<[EngineRawMessage], NoError> {
        return self.semanticSearch(account: account, query: query, peerId: peerId, limit: limit)
        |> mapToSignal { results -> Signal<[EngineRawMessage], NoError> in
            return account.postbox.transaction { transaction -> [EngineRawMessage] in
                var messages: [EngineRawMessage] = []
                var seen = Set<MessageId>()
                for result in results {
                    guard !seen.contains(result.messageId), let message = transaction.getMessage(result.messageId) else {
                        continue
                    }
                    seen.insert(result.messageId)
                    messages.append(message)
                }
                return messages
            }
        }
    }

    public func ask(account: Account, question: String) -> Signal<SGAIAskResponse, NoError> {
        return self.semanticSearch(account: account, query: question, limit: 8)
        |> mapToSignal { results -> Signal<SGAIAskResponse, NoError> in
            return Signal { subscriber in
                let context = results.map { result in
                    return "[\(result.chunkId)] \(result.snippet)"
                }.joined(separator: "\n\n")
                let task = Task {
                    let response = await SGAIFoundationModelClient().answer(question: question, context: context, sources: results)
                    subscriber.putNext(response)
                    subscriber.putCompletion()
                }
                return ActionDisposable {
                    task.cancel()
                }
            }
        }
    }

    public func agiPreview(account: Account) -> Signal<SGAIAGIPreview, NoError> {
        return Signal { subscriber in
            let disposable = (account.postbox.transaction { transaction -> SGAIAGIPreview in
                var peers: [Peer] = []
                var messages: [Message] = []
                var peerIds = transaction.chatListGetAllPeerIds(groupId: .root)
                peerIds.append(contentsOf: transaction.chatListGetAllPeerIds(groupId: Namespaces.PeerGroup.archive))
                for peerId in peerIds.prefix(40) {
                    if let peer = transaction.getPeer(peerId) as? TelegramUser, peer.botInfo == nil {
                        peers.append(peer)
                        transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, reversed: true) { message in
                            if messages.count >= 200 {
                                return false
                            }
                            if !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                messages.append(message)
                            }
                            return true
                        }
                    }
                }
                return SGAIAnonymizer().preview(messages: messages, knownPeers: peers)
            }
            |> take(1)).start(next: { result in
                subscriber.putNext(result)
                subscriber.putCompletion()
            })
            return ActionDisposable {
                disposable.dispose()
            }
        }
    }

    private func store(account: Account, manifest: SGAIModelManifest) throws -> SGAIIndexStore {
        let key = account.basePath
        self.lock.lock()
        if let store = self.stores[key] {
            if store.dimension != manifest.dimension {
                self.stores.removeValue(forKey: key)
                self.lock.unlock()
            } else {
                self.lock.unlock()
                return store
            }
        } else {
            self.lock.unlock()
        }

        let store = try SGAIIndexStore(basePath: account.basePath, dimension: manifest.dimension)
        self.lock.lock()
        self.stores[key] = store
        self.lock.unlock()
        return store
    }

    private func modelPath(account: Account) -> String {
        return account.basePath + "/sgai/model"
    }
}
