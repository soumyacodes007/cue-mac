/// One word of a script as shown on screen, with the keys used to recognise it when spoken.
public struct ScriptToken: Equatable, Sendable {
    /// What is drawn, including attached punctuation ("world,").
    public var text: String
    /// The normalized word ("world"); never empty.
    public var key: String
    /// Other first words a speaker might say for it ("2026" → "twenty").
    public var spokenStarts: [String]
    /// Whether a space follows when drawn ("well-" in "well-known" has none).
    public var spaceAfter: Bool
    /// Ends with . ! ? … or :, used for sentence jumps.
    public var endsSentence: Bool
    /// A stage direction in [brackets]: shown, never needs to be said.
    public var isCue: Bool
    /// Line breaks after this word in the source: 0, 1 or 2 (a paragraph).
    public var breaksAfter: Int

    public init(text: String, key: String, spokenStarts: [String] = [], spaceAfter: Bool = true,
                endsSentence: Bool = false, isCue: Bool = false, breaksAfter: Int = 0) {
        self.text = text
        self.key = key
        self.spokenStarts = spokenStarts
        self.spaceAfter = spaceAfter
        self.endsSentence = endsSentence
        self.isCue = isCue
        self.breaksAfter = breaksAfter
    }

    public func matches(_ spoken: String) -> Bool {
        if text.isEmpty { return false }
        if Words.similar(key, spoken) { return true }
        return spokenStarts.contains(spoken)
    }
}

/// Turns script text into tokens. Text in [square brackets] becomes cues that never need to be said.
public enum ScriptParser {
    private static let joiners: Set<Character> = ["-", "–", "—", "/"]
    private static let sentenceEnds: Set<Character> = [".", "!", "?", "…", ":"]
    private static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "*", "_"]

    public static func parse(_ script: String) -> [ScriptToken] {
        var tokens: [ScriptToken] = []
        var pending = ""     // punctuation seen before any word, e.g. an opening quote
        var cue = false

        for (chunk, breaks) in chunks(script) {
            // Brackets switch cue mode; the brackets themselves stay visible.
            if chunk.hasPrefix("[") { cue = true }
            let isCue = cue
            if chunk.contains("]") { cue = false }

            let parts = splitJoined(chunk)
            for (i, part) in parts.enumerated() {
                let last = i == parts.count - 1
                let key = Words.normalize(part)

                if key.isEmpty {
                    if !tokens.isEmpty && pending.isEmpty {
                        // Punctuation on its own ("—", "...") rides along with the word before it.
                        var prev = tokens[tokens.count - 1]
                        prev.text += (prev.spaceAfter ? " " : "") + part
                        prev.spaceAfter = last
                        prev.endsSentence = prev.endsSentence || endsSentence(part)
                        if last { prev.breaksAfter = max(prev.breaksAfter, breaks) }
                        tokens[tokens.count - 1] = prev
                    } else {
                        pending += part + (last ? " " : "")
                    }
                    continue
                }

                tokens.append(ScriptToken(
                    text: pending + part,
                    key: key,
                    spokenStarts: Words.spokenStarts(original: part, key: key),
                    spaceAfter: last,
                    endsSentence: endsSentence(part),
                    isCue: isCue,
                    breaksAfter: last ? breaks : 0))
                pending = ""
            }
        }
        return tokens
    }

    /// Whitespace-separated chunks with how many line breaks follow each (capped at 2).
    static func chunks(_ script: String) -> [(String, Int)] {
        // Work on scalars so "\r\n" counts as one break, whatever the grapheme rules say.
        let scalars = Array(script.unicodeScalars)
        var result: [(String, Int)] = []
        var i = 0
        func isSpace(_ s: Unicode.Scalar) -> Bool { s.properties.isWhitespace }
        while i < scalars.count {
            while i < scalars.count && isSpace(scalars[i]) { i += 1 }
            if i >= scalars.count { break }
            let start = i
            while i < scalars.count && !isSpace(scalars[i]) { i += 1 }
            var chunk = String.UnicodeScalarView()
            chunk.append(contentsOf: scalars[start..<i])

            var breaks = 0
            var j = i
            while j < scalars.count && isSpace(scalars[j]) {
                if scalars[j] == "\n" { breaks += 1 }
                else if scalars[j] == "\r" && (j + 1 >= scalars.count || scalars[j + 1] != "\n") { breaks += 1 }
                j += 1
            }
            result.append((String(chunk), min(breaks, 2)))
        }
        return result
    }

    /// "well-known" → ["well-", "known"]; the joiner stays with the first half.
    static func splitJoined(_ chunk: String) -> [String] {
        var parts: [String] = []
        var current = ""
        for ch in chunk {
            current.append(ch)
            if joiners.contains(ch) {
                parts.append(current)
                current = ""
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    static func endsSentence(_ part: String) -> Bool {
        var chars = Array(part)
        while let last = chars.last, closers.contains(last) { chars.removeLast() }
        guard let last = chars.last else { return false }
        return sentenceEnds.contains(last)
    }
}
