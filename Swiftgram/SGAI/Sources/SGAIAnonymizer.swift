import Foundation
import NaturalLanguage
import Postbox
import TelegramCore

final class SGAIAnonymizer {
    private var replacements: [String: String] = [:]
    private var counters: [String: Int] = [:]

    func preview(messages: [Message], knownPeers: [Peer]) -> SGAIAGIPreview {
        self.replacements.removeAll()
        self.counters.removeAll()

        for peer in knownPeers {
            if let user = peer as? TelegramUser {
                self.register(user.firstName, label: "PERSON")
                self.register(user.lastName, label: "PERSON")
                self.register(user.username, label: "USERNAME")
                self.register(user.phone, label: "PHONE")
                for username in user.usernames {
                    self.register(username.username, label: "USERNAME")
                }
            }
        }

        let rawText = messages.prefix(200).map { message in
            return message.text
        }.joined(separator: "\n")
        let sanitized = self.sanitize(rawText)
        return SGAIAGIPreview(sanitizedText: sanitized, replacementCount: self.replacements.count, bundleMessageCount: min(messages.count, 200))
    }

    private func sanitize(_ text: String) -> String {
        var result = text
        for (raw, replacement) in self.replacements.sorted(by: { $0.key.count > $1.key.count }) {
            guard raw.count > 1 else {
                continue
            }
            result = result.replacingOccurrences(of: raw, with: replacement, options: [.caseInsensitive])
        }

        let regexes: [(String, String)] = [
            (#"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b"#, "EMAIL"),
            (#"(?<!\d)(?:\+?\d[\d\s().-]{7,}\d)(?!\d)"#, "PHONE"),
            (#"(?i)\bhttps?://[^\s<>\"]+"#, "URL"),
            (#"(?<!\w)@[A-Za-z0-9_]{3,32}\b"#, "USERNAME"),
            (#"\b\d{3}-\d{2}-\d{4}\b"#, "ID"),
            (#"\b(?:\d[ -]*?){13,19}\b"#, "PAYMENT_ID"),
            (#"\b\d{1,5}\s+[A-Za-z0-9 .'-]{2,}\s+(?:Street|St|Avenue|Ave|Road|Rd|Boulevard|Blvd|Lane|Ln|Drive|Dr)\b"#, "ADDRESS")
        ]
        for (pattern, label) in regexes {
            result = self.replaceRegex(pattern: pattern, label: label, in: result)
        }

        if #available(iOS 12.0, *) {
            let tagger = NLTagger(tagSchemes: [.nameType])
            tagger.string = result
            let range = result.startIndex ..< result.endIndex
            var namedRanges: [(Range<String.Index>, String)] = []
            tagger.enumerateTags(in: range, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation]) { tag, tokenRange in
                if tag == .personalName {
                    namedRanges.append((tokenRange, self.token(label: "PERSON")))
                } else if tag == .placeName {
                    namedRanges.append((tokenRange, self.token(label: "PLACE")))
                } else if tag == .organizationName {
                    namedRanges.append((tokenRange, self.token(label: "ORG")))
                }
                return true
            }
            for (range, replacement) in namedRanges.reversed() {
                result.replaceSubrange(range, with: replacement)
            }
        }

        return result
    }

    private func replaceRegex(pattern: String, label: String, in text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let nsRange = NSRange(text.startIndex ..< text.endIndex, in: text)
        var result = text
        for match in regex.matches(in: text, range: nsRange).reversed() {
            guard let range = Range(match.range, in: result) else {
                continue
            }
            result.replaceSubrange(range, with: self.token(label: label))
        }
        return result
    }

    private func register(_ value: String?, label: String) {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return
        }
        self.replacements[value] = self.token(label: label)
    }

    private func token(label: String) -> String {
        let next = (self.counters[label] ?? 0) + 1
        self.counters[label] = next
        return "[\(label)_\(next)]"
    }
}
