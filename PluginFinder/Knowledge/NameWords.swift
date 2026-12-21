import Foundation

/// Splits plugin names into lowercased words for matching: punctuation, camel case and
/// letter/digit changes all separate words, so "LA-2A", "LA2A" and "La 2A" all become
/// ["la", "2", "a"], and "AUGraphicEQ" becomes ["au", "graphic", "eq"].
nonisolated enum NameWords {
    static func words(_ text: String) -> [String] {
        let chars = Array(text.folding(options: .diacriticInsensitive, locale: nil))
        var words: [String] = []
        var current = ""

        func flush() {
            if !current.isEmpty { words.append(current.lowercased()) }
            current = ""
        }

        for (index, char) in chars.enumerated() {
            guard char.isLetter || char.isNumber else { flush(); continue }
            if let previous = current.last {
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                let boundary =
                    (previous.isLowercase && char.isUppercase)
                    || (previous.isLetter && char.isNumber)
                    || (previous.isNumber && char.isLetter)
                    // "EQPro" -> "EQ", "Pro": the last capital of a run starts the next word.
                    || (previous.isUppercase && char.isUppercase && next?.isLowercase == true)
                if boundary { flush() }
            }
            current.append(char)
        }
        flush()
        return words
    }

    /// The name without a host-platform prefix or a channel-layout suffix:
    /// "UAD Pultec EQP-1A" -> "Pultec EQP-1A", "CLA-76 (m)" -> "CLA-76".
    static func coreName(_ name: String) -> String {
        name
            .replacingOccurrences(of: #"^(?i)(uadx?|uad-2)\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(\s*\([^)]*\))+\s*$"#, with: "", options: .regularExpression)
    }
}

/// A sequence of words to find in a name, e.g. "de ess*". A trailing `*` on a word
/// matches any word starting with it; other words must match exactly.
nonisolated struct NamePhrase: Hashable, Sendable {
    var words: [String]
    var prefixWords: Set<Int>

    init(_ text: String) {
        var words: [String] = []
        var prefixWords = Set<Int>()
        for part in text.split(separator: " ") {
            let isPrefix = part.hasSuffix("*")
            let split = NameWords.words(String(isPrefix ? part.dropLast() : part))
            words += split
            if isPrefix, !split.isEmpty { prefixWords.insert(words.count - 1) }
        }
        self.words = words
        self.prefixWords = prefixWords
    }

    /// Where the phrase starts in `name`, skipping positions already in `used`.
    func range(in name: [String], excluding used: Set<Int> = []) -> Range<Int>? {
        guard !words.isEmpty, name.count >= words.count else { return nil }
        for start in 0...(name.count - words.count) {
            let range = start..<(start + words.count)
            guard used.isDisjoint(with: range) else { continue }
            let matches = words.indices.allSatisfy { offset in
                let word = name[start + offset]
                return prefixWords.contains(offset) ? word.hasPrefix(words[offset]) : word == words[offset]
            }
            if matches { return range }
        }
        return nil
    }
}
