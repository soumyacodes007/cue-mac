/// Follows a reader through a script from a streaming recogniser. The recogniser sends a growing
/// partial transcript for the current utterance, which it may revise, then a final one. Every partial
/// is re-read from where the utterance began, so revisions never leave the position stranded, and the
/// position never moves back on its own.
public final class ScriptSession {
    public let follower: Follower
    public var tokens: [ScriptToken] { follower.tokens }

    /// Index of the next word to say; equals tokens.count when finished.
    public private(set) var position: Int

    private var utteranceStart: Int   // position when the current utterance began
    private var ignoreWords = 0       // words of the current utterance heard before a manual jump
    private var heard = 0             // words in the latest transcript of the current utterance

    /// Called after the position changes.
    public var onMove: (() -> Void)?

    public convenience init(script: String) { self.init(tokens: ScriptParser.parse(script)) }

    public init(tokens: [ScriptToken]) {
        follower = Follower(tokens: tokens)
        position = follower.skipCues(0)
        utteranceStart = position
    }

    public var isFinished: Bool { position >= tokens.count }

    public func partial(_ text: String) { hear(Words.split(text), final: false) }

    public func final(_ text: String) { hear(Words.split(text), final: true) }

    private func hear(_ words: [String], final: Bool) {
        heard = words.count
        let fresh = ignoreWords >= words.count ? [] : Array(words[ignoreWords...])
        let reached = follower.advance(from: utteranceStart, heard: fresh)
        let moved = reached > position
        if moved { position = reached }

        if final {
            utteranceStart = position
            ignoreWords = 0
            heard = 0
        }
        if moved { onMove?() }
    }

    /// Puts the position somewhere by hand; words already heard in this utterance are ignored.
    public func jump(to target: Int) {
        position = follower.skipCues(min(max(target, 0), tokens.count))
        utteranceStart = position
        ignoreWords = heard
        onMove?()
    }

    public func nextSentence() { jump(to: follower.nextSentence(position)) }

    public func previousSentence() { jump(to: follower.previousSentence(position)) }

    /// Moves by single spoken words (scrolling over the prompter).
    public func nudge(_ words: Int) {
        var p = position
        let step = words.signum()
        for _ in 0..<abs(words) {
            p += step
            while p > 0 && p < tokens.count && tokens[p].isCue { p += step }
        }
        jump(to: p)
    }

    public func restart() { jump(to: 0) }

    /// The recogniser was stopped mid-utterance (pause): whatever it heard is settled, and the next words
    /// start a new utterance from the current position.
    public func endUtterance() {
        utteranceStart = position
        ignoreWords = 0
        heard = 0
    }
}
