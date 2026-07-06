import Foundation

final class SGAIEmbeddingEngine {
    let manifest: SGAIModelManifest

    init(manifest: SGAIModelManifest) {
        self.manifest = manifest
    }

    func embedText(_ text: String) -> [Float] {
        var values = Array(repeating: Float(0), count: self.manifest.dimension)
        let normalized = text.lowercased()
        let tokens = normalized.split { character in
            return !character.isLetter && !character.isNumber
        }
        if tokens.isEmpty {
            return values
        }

        for token in tokens {
            let hash = Self.fnv1a(String(token))
            let index = Int(hash % UInt64(values.count))
            values[index] += 1.0
            values[Int((hash >> 16) % UInt64(values.count))] += 0.35
        }
        return Self.l2Normalized(values)
    }

    func embedImageReference(_ text: String) -> [Float] {
        return self.embedText("image " + text)
    }

    private static func fnv1a(_ value: String) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash
    }

    static func l2Normalized(_ vector: [Float]) -> [Float] {
        var sum: Float = 0.0
        for value in vector {
            sum += value * value
        }
        guard sum > 0.0 else {
            return vector
        }
        let divisor = sqrtf(sum)
        return vector.map { $0 / divisor }
    }

    static func cosine(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count else {
            return 0.0
        }
        var result: Float = 0.0
        for i in 0 ..< lhs.count {
            result += lhs[i] * rhs[i]
        }
        return result
    }
}

extension Array where Element == Float {
    var sgaiData: Data {
        return self.withUnsafeBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return Data()
            }
            return Data(bytes: baseAddress, count: buffer.count * MemoryLayout<Float>.size)
        }
    }
}

extension Data {
    func sgaiFloatArray() -> [Float] {
        guard self.count % MemoryLayout<Float>.size == 0 else {
            return []
        }
        var values = Array(repeating: Float(0), count: self.count / MemoryLayout<Float>.size)
        _ = values.withUnsafeMutableBytes { buffer in
            self.copyBytes(to: buffer)
        }
        return values
    }
}
