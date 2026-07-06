import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

final class SGAIFoundationModelClient {
    func availabilityDescription() -> String? {
        guard #available(iOS 26.0, *) else {
            return "Apple Foundation Models require iOS 26 or later."
        }
        #if canImport(FoundationModels)
        let model = SystemLanguageModel.default
        switch model.availability {
        case .available:
            return nil
        case .unavailable(.deviceNotEligible):
            return "This device is not eligible for Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Apple Intelligence is not enabled in Settings."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence model is not ready yet."
        @unknown default:
            return "Apple Foundation Models are unavailable."
        }
        #else
        return "This build SDK does not expose FoundationModels."
        #endif
    }

    func answer(question: String, context: String, sources: [SGAISemanticResult]) async -> SGAIAskResponse {
        let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sources.isEmpty && !trimmed.isEmpty else {
            return SGAIAskResponse(answer: "No indexed local message context yet. Open Settings > AI-nize, allow on-device indexing, then ask again after it finishes.", sources: [], isFoundationModelGenerated: false)
        }
        if let unavailable = self.availabilityDescription() {
            return SGAIAskResponse(answer: "\(unavailable)\n\n\(Self.extractiveAnswer(question: question, context: context))", sources: sources, isFoundationModelGenerated: false)
        }

        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            do {
                let instructions = """
                You are Telegram AI. Answer only from the provided local Telegram message context.
                If the context does not contain the answer, say you could not find it in indexed local chats.
                Be concise. Mention source ids in brackets when useful. Do not invent links, names, dates, or facts.
                """
                let session = LanguageModelSession(instructions: instructions)
                let prompt = """
                User question:
                \(question)

                Local Telegram context:
                \(String(trimmed.prefix(6000)))
                """
                let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 480))
                return SGAIAskResponse(answer: response.content, sources: sources, isFoundationModelGenerated: true)
            } catch {
                return SGAIAskResponse(answer: "Apple Foundation Models could not answer this yet: \(error)\n\n\(Self.extractiveAnswer(question: question, context: context))", sources: sources, isFoundationModelGenerated: false)
            }
        } else {
            return SGAIAskResponse(answer: Self.extractiveAnswer(question: question, context: context), sources: sources, isFoundationModelGenerated: false)
        }
        #else
        return SGAIAskResponse(answer: Self.extractiveAnswer(question: question, context: context), sources: sources, isFoundationModelGenerated: false)
        #endif
    }

    private static func extractiveAnswer(question: String, context: String) -> String {
        let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "I could not find enough indexed local message context to answer that yet."
        }
        return "Based on your indexed local chats, the closest context is:\n\n\(String(trimmed.prefix(1200)))"
    }
}
