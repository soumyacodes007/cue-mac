/// Lines recognised speech up with the script. Positions are token indexes; the position is always the
/// next word to say. Cue tokens are skipped over and never need to be heard.
public final class Follower {
    public let tokens: [ScriptToken]
    private let spokenBefore: [Int]   // prefix counts of spoken (non-cue) words

    /// How many upcoming spoken words one heard word may jump to.
    public var lookahead = 8
    /// How far three heard words in a row may re-sync, e.g. after skipping a sentence.
    public var resyncWindow = 40

    public init(tokens: [ScriptToken]) {
        self.tokens = tokens
        var counts = [Int](repeating: 0, count: tokens.count + 1)
        for (i, token) in tokens.enumerated() { counts[i + 1] = counts[i] + (token.isCue ? 0 : 1) }
        spokenBefore = counts
    }

    /// The position after hearing `heard`, starting from `start`.
    public func advance(from start: Int, heard: [String]) -> Int {
        var position = skipCues(min(max(start, 0), tokens.count))
        var recent: [String] = []

        for word in heard where !word.isEmpty {
            if position >= tokens.count { break }
            recent.append(word)
            if recent.count > 3 { recent.removeFirst() }

            if let hit = nearby(word, position) {
                position = skipCues(hit + 1)
            } else if recent.count == 3, let end = run(recent, position) {
                position = skipCues(end + 1)
            }
        }
        return position
    }

    /// The nearest upcoming token that `word` could be, if the jump is believable.
    func nearby(_ word: String, _ position: Int) -> Int? {
        var skipped = 0
        var i = position
        while i < tokens.count && skipped < lookahead {
            defer { i += 1 }
            if tokens[i].isCue { continue }
            if tokens[i].matches(word) {
                if skipped == 0 { return i }
                // A common word could be anywhere; it may only confirm the very next word.
                if Words.isStopword(word) { return nil }
                // Skipping a word or two happens all the time; longer jumps need a distinctive word.
                if skipped <= 2 || word.count >= 5 { return i }
                return nil
            }
            skipped += 1
        }
        return nil
    }

    /// Where three heard words match three script words in a row, ahead of the position.
    func run(_ recent: [String], _ position: Int) -> Int? {
        if recent.allSatisfy(Words.isStopword) { return nil }

        var spoken: [Int] = []
        var i = position
        while i < tokens.count && spoken.count < resyncWindow {
            if !tokens[i].isCue { spoken.append(i) }
            i += 1
        }
        guard spoken.count >= 3 else { return nil }
        for k in 2..<spoken.count
        where tokens[spoken[k - 2]].matches(recent[0])
            && tokens[spoken[k - 1]].matches(recent[1])
            && tokens[spoken[k]].matches(recent[2]) {
            return spoken[k]
        }
        return nil
    }

    public func skipCues(_ position: Int) -> Int {
        var p = position
        while p < tokens.count && tokens[p].isCue { p += 1 }
        return p
    }

    /// The first word of the next sentence.
    public func nextSentence(_ position: Int) -> Int {
        var i = max(position, 0)
        while i < tokens.count {
            if tokens[i].endsSentence { return skipCues(i + 1) }
            i += 1
        }
        return tokens.count
    }

    /// The first word of the sentence before the one at `position`, or of this one if mid-way.
    public func previousSentence(_ position: Int) -> Int {
        let start = sentenceStart(position)
        if start < position { return start }

        // Already at a sentence start: step back over any cues to the end of the sentence before.
        var i = start - 1
        while i >= 0 && tokens[i].isCue { i -= 1 }
        return i < 0 ? skipCues(0) : sentenceStart(i)
    }

    private func sentenceStart(_ position: Int) -> Int {
        if position <= 0 { return skipCues(0) }
        var i = min(position, tokens.count) - 1
        while i >= 0 && !tokens[i].endsSentence { i -= 1 }
        return skipCues(i + 1)
    }

    /// How many words still need to be said from `position`.
    public func spokenWordsLeft(_ position: Int) -> Int { spokenWords - spokenWordsBefore(position) }

    /// Words that need saying (cues not counted) before `position`.
    public func spokenWordsBefore(_ position: Int) -> Int { spokenBefore[min(max(position, 0), tokens.count)] }

    /// All the words in the script that need saying.
    public var spokenWords: Int { spokenBefore[tokens.count] }
}
