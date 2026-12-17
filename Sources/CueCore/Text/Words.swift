import Foundation

/// Turns written and spoken words into comparable keys.
public enum Words {
    /// Lower-case letters and digits only: "Don't," → "dont", "Café" → "cafe", "&" → "and".
    /// Returns an empty string for punctuation.
    public static func normalize(_ word: String) -> String {
        if word.isEmpty { return "" }
        if word == "&" { return "and" }
        if word == "%" { return "percent" }

        var key = ""
        key.reserveCapacity(word.utf8.count)
        for scalar in word.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .nonspacingMark:
                continue
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber:
                key += String(scalar).lowercased()
            default:
                continue
            }
        }
        if !key.isEmpty && word.hasSuffix("%") { key += "percent" }
        return key
    }

    /// Splits recognizer output into normalized words, dropping empties.
    public static func split(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    /// Other words a speaker might say first for a written token: "2026" → "two" / "twenty",
    /// "3rd" → "third", "AI" → "a". Empty when the token is an ordinary word.
    public static func spokenStarts(original: String, key: String) -> [String] {
        if key.isEmpty { return [] }

        if key.count <= 9, key.allSatisfy(\.isASCIIDigit), let n = Int(key) {
            var starts: Set<String> = [firstWord(Numbers.spell(n))]
            if let year = Numbers.yearStyle(n) { starts.insert(firstWord(year)) }
            if n == 0 { starts.insert("oh") }
            starts.remove(key)
            return starts.sorted()
        }

        if let ordinal = Numbers.ordinal(key) { return [firstWord(ordinal)] }

        let letters = original.filter(\.isLetter)
        if (2...5).contains(letters.count), letters.allSatisfy(\.isUppercase), let first = letters.first {
            return [String(first).lowercased()]
        }
        return []
    }

    private static func firstWord(_ phrase: String) -> String {
        phrase.split(separator: " ", maxSplits: 1).first.map(String.init) ?? phrase
    }

    /// Words that carry little meaning and must not move the prompter on their own.
    public static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "to", "of", "in", "on", "at", "for", "with", "by",
        "is", "are", "was", "were", "be", "been", "am", "it", "its", "this", "that", "these", "those",
        "i", "you", "we", "they", "he", "she", "me", "my", "your", "our", "their", "us", "them", "his",
        "her", "as", "if", "then", "than", "do", "does", "did", "not", "no", "yes", "can", "will",
        "just", "up", "out", "what", "how", "here", "there", "now", "all", "im", "thats", "lets", "dont",
        "from", "into", "about", "has", "have", "had", "uh", "um", "oh", "ok", "okay", "like", "well",
        "really", "very", "some", "one", "get", "got",
    ]

    public static func isStopword(_ key: String) -> Bool { stopwords.contains(key) }

    /// True when two keys are the same word heard imperfectly: equal, one a short extension of the
    /// other ("record" / "recording"), or within a small edit distance for longer words.
    public static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let (la, lb) = (a.count, b.count)
        let shorter = min(la, lb), longer = max(la, lb)
        if shorter >= 4 && longer - shorter <= 3 && (a.hasPrefix(b) || b.hasPrefix(a)) { return true }
        if longer >= 8 { return editDistance(a, b, limit: 2) <= 2 }
        if longer >= 5 { return editDistance(a, b, limit: 1) <= 1 }
        return false
    }

    /// Levenshtein distance, giving up early once it exceeds `limit`.
    public static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a.unicodeScalars), b = Array(b.unicodeScalars)
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }

        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowBest = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowBest = min(rowBest, current[j])
            }
            if rowBest > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
