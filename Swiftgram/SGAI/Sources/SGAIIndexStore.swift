import Foundation
import Postbox
import sqlite_vec
import sqlcipher

private let sgaiSqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class SGAIIndexStore {
    let path: String
    let dimension: Int
    private var db: OpaquePointer?
    private let lock = NSLock()
    private(set) var vectorExtensionAvailable: Bool = false

    init(basePath: String, dimension: Int) throws {
        self.dimension = dimension
        let directory = basePath + "/sgai"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
        self.path = directory + "/ai.sqlite3"

        sqlite3_initialize()
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(self.path, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
            throw SGAIStoreError.openFailed
        }
        self.db = opened
        self.vectorExtensionAvailable = sgai_sqlite_vec_register(opened) == SQLITE_OK
        try self.migrate(dimension: dimension)
    }

    deinit {
        if let db = self.db {
            sqlite3_close(db)
        }
    }

    func status(manifest: SGAIModelManifest) -> SGAIStatus {
        self.lock.lock()
        defer { self.lock.unlock() }
        let chunks = self.intValue("SELECT COUNT(*) FROM chunks")
        let messages = self.intValue("SELECT COUNT(DISTINCT message_id || ':' || peer_id) FROM chunk_messages")
        let phaseRaw = self.metadata("phase") ?? SGAIServicePhase.notStarted.rawValue
        return SGAIStatus(
            phase: SGAIServicePhase(rawValue: phaseRaw) ?? .notStarted,
            indexedChunks: chunks,
            indexedMessages: messages,
            eligibleMessages: Int(self.metadata("eligible_messages") ?? "") ?? 0,
            eligiblePeers: Int(self.metadata("eligible_peers") ?? "") ?? 0,
            modelId: manifest.modelId,
            modelVersion: manifest.version,
            vectorExtensionAvailable: self.vectorExtensionAvailable,
            lastError: self.metadata("last_error")
        )
    }

    func setPhase(_ phase: SGAIServicePhase, error: String? = nil) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.setMetadata("phase", value: phase.rawValue)
        self.setMetadata("last_error", value: error)
    }

    func setConsent(allowWiFiImageFetch: Bool) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.setMetadata("free_mode_consented", value: "1")
        self.setMetadata("allow_wifi_image_fetch", value: allowWiFiImageFetch ? "1" : "0")
    }

    func setIndexingTotals(eligibleMessages: Int, eligiblePeers: Int) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.setMetadata("eligible_messages", value: "\(eligibleMessages)")
        self.setMetadata("eligible_peers", value: "\(eligiblePeers)")
    }

    func resetIndex() throws {
        self.lock.lock()
        defer { self.lock.unlock() }
        try self.exec("BEGIN IMMEDIATE")
        do {
            try self.exec("DELETE FROM chunks")
            try self.exec("DELETE FROM chunk_messages")
            if self.vectorExtensionAvailable {
                try? self.exec("DELETE FROM vec_chunks")
            }
            self.setMetadata("eligible_messages", value: "0")
            self.setMetadata("eligible_peers", value: "0")
            self.setMetadata("phase", value: SGAIServicePhase.notStarted.rawValue)
            self.setMetadata("last_error", value: nil)
            try self.exec("COMMIT")
        } catch {
            try? self.exec("ROLLBACK")
            throw error
        }
    }

    func insert(chunks: [SGAIChunk], manifest: SGAIModelManifest) throws {
        guard !chunks.isEmpty else {
            return
        }
        self.lock.lock()
        defer { self.lock.unlock() }

        try self.exec("BEGIN IMMEDIATE")
        do {
            for chunk in chunks {
                try self.insert(chunk: chunk, manifest: manifest)
            }
            try self.exec("COMMIT")
        } catch {
            try? self.exec("ROLLBACK")
            throw error
        }
    }

    func search(query: String, queryEmbedding: [Float], peerId: PeerId?, limit: Int) -> [SGAISemanticResult] {
        let lexical = self.lexicalSearch(query: query, peerId: peerId, limit: limit)
        if Self.isLinkQuery(query), !lexical.isEmpty {
            return lexical
        }
        let semantic = self.search(queryEmbedding: queryEmbedding, peerId: peerId, limit: limit)
        return Self.mergedResults(lexical + semantic, limit: limit)
    }

    private func search(queryEmbedding: [Float], peerId: PeerId?, limit: Int) -> [SGAISemanticResult] {
        self.lock.lock()
        defer { self.lock.unlock() }

        if self.vectorExtensionAvailable, let vectorResults = self.vectorSearch(queryEmbedding: queryEmbedding, peerId: peerId, limit: limit), !vectorResults.isEmpty {
            return vectorResults
        }

        var results: [SGAISemanticResult] = []
        var sql = "SELECT id, chunk_id, peer_id, namespace, message_id, source_message_ids, min_timestamp, max_timestamp, snippet, modality, embedding FROM chunks"
        if peerId != nil {
            sql += " WHERE peer_id = ?"
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return []
        }
        defer {
            sqlite3_finalize(statement)
        }
        if let peerId {
            sqlite3_bind_int64(statement, 1, peerId.toInt64())
        }

        while sqlite3_step(statement) == SQLITE_ROW {
            let embedding = self.blob(statement, column: 10).sgaiFloatArray()
            let score = SGAIEmbeddingEngine.cosine(queryEmbedding, embedding)
            guard score > 0.0 else {
                continue
            }
            if let result = self.result(statement: statement, score: score) {
                results.append(result)
            }
        }
        return Array(results.sorted(by: { $0.score > $1.score }).prefix(limit))
    }

    private func lexicalSearch(query: String, peerId: PeerId?, limit: Int) -> [SGAISemanticResult] {
        let normalizedQuery = query.lowercased()
        let tokens = normalizedQuery.split { character in
            return !character.isLetter && !character.isNumber
        }.map(String.init).filter { $0.count >= 2 }
        let linkQuery = Self.isLinkQuery(query)
        guard linkQuery || !tokens.isEmpty else {
            return []
        }

        self.lock.lock()
        defer { self.lock.unlock() }

        var sql = "SELECT id, chunk_id, peer_id, namespace, message_id, source_message_ids, min_timestamp, max_timestamp, snippet, modality, embedding, text FROM chunks"
        if peerId != nil {
            sql += " WHERE peer_id = ?"
        }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return []
        }
        defer { sqlite3_finalize(statement) }
        if let peerId {
            sqlite3_bind_int64(statement, 1, peerId.toInt64())
        }

        var results: [SGAISemanticResult] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let text = (self.string(statement, column: 11) ?? self.string(statement, column: 8) ?? "").lowercased()
            let containsURL = text.contains("http://") || text.contains("https://") || text.contains("www.") || text.contains("t.me/")
            if linkQuery && !containsURL {
                continue
            }
            var matches = 0
            for token in tokens {
                if text.contains(token) {
                    matches += 1
                }
            }
            if !linkQuery && matches == 0 {
                continue
            }
            let score = min(1.0, (linkQuery ? 0.86 : 0.72) + Float(matches) * 0.04 + (containsURL ? 0.1 : 0.0))
            if let result = self.result(statement: statement, score: score) {
                results.append(result)
            }
        }
        return Array(results.sorted(by: { $0.score > $1.score }).prefix(limit))
    }

    func recentMessages(limit: Int) -> [MessageId] {
        self.lock.lock()
        defer { self.lock.unlock() }

        var result: [MessageId] = []
        let sql = "SELECT peer_id, namespace, message_id FROM chunk_messages ORDER BY timestamp DESC LIMIT ?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return []
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int(statement, 1, Int32(limit))
        while sqlite3_step(statement) == SQLITE_ROW {
            let peerId = PeerId(sqlite3_column_int64(statement, 0))
            let namespace = sqlite3_column_int(statement, 1)
            let id = sqlite3_column_int(statement, 2)
            result.append(MessageId(peerId: peerId, namespace: namespace, id: id))
        }
        return result
    }

    private func migrate(dimension: Int) throws {
        try self.exec("PRAGMA journal_mode = WAL")
        try self.exec("PRAGMA synchronous = NORMAL")
        try self.exec("""
        CREATE TABLE IF NOT EXISTS metadata (
            key TEXT PRIMARY KEY,
            value TEXT
        );
        """)
        try self.exec("""
        CREATE TABLE IF NOT EXISTS chunks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            chunk_id TEXT UNIQUE NOT NULL,
            peer_id INTEGER NOT NULL,
            namespace INTEGER NOT NULL,
            message_id INTEGER NOT NULL,
            source_message_ids TEXT NOT NULL,
            min_timestamp INTEGER NOT NULL,
            max_timestamp INTEGER NOT NULL,
            text TEXT NOT NULL,
            snippet TEXT NOT NULL,
            modality TEXT NOT NULL,
            embedding BLOB NOT NULL,
            model_id TEXT NOT NULL,
            model_version TEXT NOT NULL
        );
        """)
        try self.exec("""
        CREATE TABLE IF NOT EXISTS chunk_messages (
            chunk_id TEXT NOT NULL,
            peer_id INTEGER NOT NULL,
            namespace INTEGER NOT NULL,
            message_id INTEGER NOT NULL,
            timestamp INTEGER NOT NULL,
            PRIMARY KEY (chunk_id, peer_id, namespace, message_id)
        );
        """)
        try self.exec("CREATE INDEX IF NOT EXISTS chunks_peer_timestamp_idx ON chunks(peer_id, max_timestamp)")
        try self.exec("CREATE INDEX IF NOT EXISTS chunk_messages_message_idx ON chunk_messages(peer_id, namespace, message_id)")
        if self.vectorExtensionAvailable {
            if let storedDimension = self.metadata("vector_dimension"), storedDimension != "\(dimension)" {
                try? self.exec("DROP TABLE IF EXISTS vec_chunks")
            }
            try? self.exec("CREATE VIRTUAL TABLE IF NOT EXISTS vec_chunks USING vec0(embedding float[\(dimension)])")
        }
        self.setMetadata("schema_version", value: "1")
        self.setMetadata("vector_dimension", value: "\(dimension)")
        self.setMetadata("vector_extension_available", value: self.vectorExtensionAvailable ? "1" : "0")
    }

    private func insert(chunk: SGAIChunk, manifest: SGAIModelManifest) throws {
        let existingId = self.chunkRowId(chunk.chunkId)
        if let existingId {
            try self.exec("DELETE FROM vec_chunks WHERE rowid = \(existingId)")
            try self.exec("DELETE FROM chunk_messages WHERE chunk_id = '\(Self.sqlEscaped(chunk.chunkId))'")
            try self.exec("DELETE FROM chunks WHERE id = \(existingId)")
        }

        let sql = """
        INSERT INTO chunks (chunk_id, peer_id, namespace, message_id, source_message_ids, min_timestamp, max_timestamp, text, snippet, modality, embedding, model_id, model_version)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SGAIStoreError.prepareFailed
        }
        defer { sqlite3_finalize(statement) }
        self.bind(statement, 1, chunk.chunkId)
        sqlite3_bind_int64(statement, 2, chunk.peerId.toInt64())
        sqlite3_bind_int(statement, 3, chunk.messageId.namespace)
        sqlite3_bind_int(statement, 4, chunk.messageId.id)
        self.bind(statement, 5, chunk.sourceMessageIds.map { "\($0.peerId.toInt64()):\($0.namespace):\($0.id)" }.joined(separator: ","))
        sqlite3_bind_int(statement, 6, chunk.minTimestamp)
        sqlite3_bind_int(statement, 7, chunk.maxTimestamp)
        self.bind(statement, 8, chunk.text)
        self.bind(statement, 9, chunk.snippet)
        self.bind(statement, 10, chunk.modality.rawValue)
        self.bind(statement, 11, chunk.embedding.sgaiData)
        self.bind(statement, 12, manifest.modelId)
        self.bind(statement, 13, manifest.version)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SGAIStoreError.stepFailed
        }
        let rowId = sqlite3_last_insert_rowid(self.db)
        for messageId in chunk.sourceMessageIds {
            try self.insertChunkMessage(chunkId: chunk.chunkId, messageId: messageId, timestamp: chunk.maxTimestamp)
        }
        if self.vectorExtensionAvailable {
            try? self.insertVector(rowId: rowId, embedding: chunk.embedding)
        }
    }

    private func insertChunkMessage(chunkId: String, messageId: MessageId, timestamp: Int32) throws {
        let sql = "INSERT OR REPLACE INTO chunk_messages (chunk_id, peer_id, namespace, message_id, timestamp) VALUES (?, ?, ?, ?, ?)"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SGAIStoreError.prepareFailed
        }
        defer { sqlite3_finalize(statement) }
        self.bind(statement, 1, chunkId)
        sqlite3_bind_int64(statement, 2, messageId.peerId.toInt64())
        sqlite3_bind_int(statement, 3, messageId.namespace)
        sqlite3_bind_int(statement, 4, messageId.id)
        sqlite3_bind_int(statement, 5, timestamp)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SGAIStoreError.stepFailed
        }
    }

    private func insertVector(rowId: Int64, embedding: [Float]) throws {
        let sql = "INSERT OR REPLACE INTO vec_chunks(rowid, embedding) VALUES (?, ?)"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SGAIStoreError.prepareFailed
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, rowId)
        self.bind(statement, 2, embedding.sgaiData)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw SGAIStoreError.stepFailed
        }
    }

    private func vectorSearch(queryEmbedding: [Float], peerId: PeerId?, limit: Int) -> [SGAISemanticResult]? {
        var sql = """
        SELECT c.id, c.chunk_id, c.peer_id, c.namespace, c.message_id, c.source_message_ids, c.min_timestamp, c.max_timestamp, c.snippet, c.modality, c.embedding, v.distance
        FROM vec_chunks v
        JOIN chunks c ON c.id = v.rowid
        WHERE v.embedding MATCH ?
        """
        if peerId != nil {
            sql += " AND c.peer_id = ?"
        }
        sql += " ORDER BY v.distance LIMIT ?"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        self.bind(statement, 1, queryEmbedding.sgaiData)
        var index: Int32 = 2
        if let peerId {
            sqlite3_bind_int64(statement, index, peerId.toInt64())
            index += 1
        }
        sqlite3_bind_int(statement, index, Int32(limit))

        var results: [SGAISemanticResult] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let distance = Float(sqlite3_column_double(statement, 11))
            if let result = self.result(statement: statement, score: max(0.0, 1.0 - distance)) {
                results.append(result)
            }
        }
        return results
    }

    private func result(statement: OpaquePointer, score: Float) -> SGAISemanticResult? {
        guard let chunkId = self.string(statement, column: 1), let snippet = self.string(statement, column: 8), let modalityRaw = self.string(statement, column: 9), let modality = SGAIModality(rawValue: modalityRaw) else {
            return nil
        }
        let peerId = PeerId(sqlite3_column_int64(statement, 2))
        let namespace = sqlite3_column_int(statement, 3)
        let messageIdValue = sqlite3_column_int(statement, 4)
        let messageId = MessageId(peerId: peerId, namespace: namespace, id: messageIdValue)
        let sourceRaw = self.string(statement, column: 5) ?? ""
        let sourceIds = sourceRaw.split(separator: ",").compactMap { value -> MessageId? in
            let parts = value.split(separator: ":")
            guard parts.count == 3, let peerRaw = Int64(parts[0]), let namespace = Int32(parts[1]), let id = Int32(parts[2]) else {
                return nil
            }
            return MessageId(peerId: PeerId(peerRaw), namespace: namespace, id: id)
        }
        return SGAISemanticResult(peerId: peerId, messageId: messageId, sourceMessageIds: sourceIds, chunkId: chunkId, score: score, snippet: snippet, modality: modality, timestamp: sqlite3_column_int(statement, 7))
    }

    private func chunkRowId(_ chunkId: String) -> Int64? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, "SELECT id FROM chunks WHERE chunk_id = ?", -1, &statement, nil) == SQLITE_OK, let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        self.bind(statement, 1, chunkId)
        if sqlite3_step(statement) == SQLITE_ROW {
            return sqlite3_column_int64(statement, 0)
        }
        return nil
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(self.db, sql, nil, nil, nil) == SQLITE_OK else {
            throw SGAIStoreError.execFailed(sql)
        }
    }

    private func intValue(_ sql: String) -> Int {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return 0
        }
        defer { sqlite3_finalize(statement) }
        if sqlite3_step(statement) == SQLITE_ROW {
            return Int(sqlite3_column_int64(statement, 0))
        }
        return 0
    }

    private func metadata(_ key: String) -> String? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(self.db, "SELECT value FROM metadata WHERE key = ?", -1, &statement, nil) == SQLITE_OK, let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        self.bind(statement, 1, key)
        if sqlite3_step(statement) == SQLITE_ROW {
            return self.string(statement, column: 0)
        }
        return nil
    }

    private func setMetadata(_ key: String, value: String?) {
        if let value {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(self.db, "INSERT OR REPLACE INTO metadata (key, value) VALUES (?, ?)", -1, &statement, nil) == SQLITE_OK, let statement else {
                return
            }
            defer { sqlite3_finalize(statement) }
            self.bind(statement, 1, key)
            self.bind(statement, 2, value)
            sqlite3_step(statement)
        } else {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(self.db, "DELETE FROM metadata WHERE key = ?", -1, &statement, nil) == SQLITE_OK, let statement else {
                return
            }
            defer { sqlite3_finalize(statement) }
            self.bind(statement, 1, key)
            sqlite3_step(statement)
        }
    }

    private func bind(_ statement: OpaquePointer, _ index: Int32, _ value: String) {
        _ = value.withCString { cString in
            sqlite3_bind_text(statement, index, cString, -1, sgaiSqliteTransient)
        }
    }

    private func bind(_ statement: OpaquePointer, _ index: Int32, _ data: Data) {
        _ = data.withUnsafeBytes { buffer in
            sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(data.count), sgaiSqliteTransient)
        }
    }

    private func string(_ statement: OpaquePointer, column: Int32) -> String? {
        let length = sqlite3_column_bytes(statement, column)
        guard length > 0, let bytes = sqlite3_column_blob(statement, column) else {
            return nil
        }
        return String(data: Data(bytes: bytes, count: Int(length)), encoding: .utf8)
    }

    private func blob(_ statement: OpaquePointer, column: Int32) -> Data {
        let length = sqlite3_column_bytes(statement, column)
        guard length > 0, let bytes = sqlite3_column_blob(statement, column) else {
            return Data()
        }
        return Data(bytes: bytes, count: Int(length))
    }

    private static func sqlEscaped(_ value: String) -> String {
        return value.replacingOccurrences(of: "'", with: "''")
    }

    private static func isLinkQuery(_ query: String) -> Bool {
        let normalized = query.lowercased()
        return normalized.contains("link") || normalized.contains("url") || normalized.contains("http") || normalized.contains("website") || normalized.contains("site")
    }

    private static func mergedResults(_ results: [SGAISemanticResult], limit: Int) -> [SGAISemanticResult] {
        var best: [String: SGAISemanticResult] = [:]
        for result in results {
            let key = "\(result.peerId.toInt64()):\(result.messageId.namespace):\(result.messageId.id):\(result.chunkId)"
            if let current = best[key] {
                if result.score > current.score {
                    best[key] = result
                }
            } else {
                best[key] = result
            }
        }
        return Array(best.values).sorted(by: { $0.score > $1.score }).prefix(limit).map { $0 }
    }
}

enum SGAIStoreError: Error {
    case openFailed
    case execFailed(String)
    case prepareFailed
    case stepFailed
}
