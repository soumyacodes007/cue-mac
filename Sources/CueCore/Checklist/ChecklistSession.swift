/// Walks through talking points as they are covered. Key words decide offline; an optional judge
/// (an AI model) can also tick the current point when the speaker paraphrases.
public final class ChecklistSession {
    public let items: [String]
    private let keywords: [[String]]
    private var finalWords: [String] = []     // finished utterances since the point began
    private var partialWords: [String] = []   // the utterance in progress
    private var ignoreWords = 0               // words of the current utterance said before the point began

    /// Index of the current point; equals items.count when all are done.
    public private(set) var position = 0

    /// Called when a point is ticked off, by speech, judge or hand.
    public var onTick: ((Int) -> Void)?
    /// Called after the position changes.
    public var onMove: (() -> Void)?

    public convenience init(text: String) { self.init(items: ChecklistParser.parse(text)) }

    public init(items: [String]) {
        self.items = items
        keywords = items.map(TopicMatcher.keywords)
    }

    public var isFinished: Bool { position >= items.count }

    public func keywords(of index: Int) -> [String] { keywords[index] }

    /// What was said about the current point, most recent last, at most `maxWords` words.
    public func transcript(maxWords: Int = 80) -> String {
        let all = finalWords + fresh(partialWords)
        return all.suffix(maxWords).joined(separator: " ")
    }

    /// How many words were said since the current point began.
    public var wordsSincePointBegan: Int { finalWords.count + fresh(partialWords).count }

    public func partial(_ text: String) { hear(Words.split(text), final: false) }

    public func final(_ text: String) { hear(Words.split(text), final: true) }

    private func hear(_ words: [String], final: Bool) {
        partialWords = words
        if !isFinished {
            let stems = (finalWords + fresh(words)).map(Stemmer.stem)
            let coversThis = TopicMatcher.covers(keywords[position], stems)
            let coversNext = position + 1 < items.count && TopicMatcher.covers(keywords[position + 1], stems)
            if coversThis || coversNext {
                tick()
                if final { endUtterance(keep: false) }
                return
            }
        }
        if final { endUtterance(keep: true) }
    }

    private func endUtterance(keep: Bool) {
        if keep { finalWords += fresh(partialWords) }
        partialWords = []
        ignoreWords = 0
    }

    private func fresh(_ words: [String]) -> [String] {
        ignoreWords >= words.count ? [] : Array(words[ignoreWords...])
    }

    /// The judge's verdict on point `index`; ignored if the speaker has moved on since.
    public func judged(_ index: Int, covered: Bool) {
        if covered && index == position && !isFinished { tick() }
    }

    /// Ticks the current point off and starts listening for the next one.
    public func tick() {
        if isFinished { return }
        let done = position
        position += 1
        startPoint()
        onTick?(done)
        onMove?()
    }

    /// Brings back the last ticked point.
    public func back() {
        if position == 0 { return }
        position -= 1
        startPoint()
        onMove?()
    }

    /// The recogniser was stopped mid-utterance (pause): keep what was said, start fresh.
    public func endUtterance() { endUtterance(keep: true) }

    public func restart() {
        position = 0
        startPoint()
        onMove?()
    }

    private func startPoint() {
        finalWords.removeAll()
        ignoreWords = partialWords.count
    }
}
