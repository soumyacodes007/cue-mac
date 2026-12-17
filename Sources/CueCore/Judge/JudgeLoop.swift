import Foundation

/// Asks the judge about the current talking point when the speaker pauses (or every few seconds while
/// they keep talking), never more than one question at a time, and only when something new was said.
/// Key-word matching in `ChecklistSession` keeps working regardless; this only adds paraphrase.
@MainActor
public final class JudgeLoop {
    private let session: ChecklistSession
    private let judge: TopicJudge
    private let now: () -> TimeInterval
    private var ticker: Task<Void, Never>?

    private var lastSpeech: TimeInterval = 0
    private var lastAsked: TimeInterval
    private var pausedUntil: TimeInterval = 0
    private var dirty = false
    private(set) var asking = false
    private var stopped = false
    private var lastTranscript = ""

    public var quiet: TimeInterval = 0.8
    public var maxWait: TimeInterval = 4
    public var minWords = 4
    public var timeout: TimeInterval = 15

    /// The judge failed; it then rests for 30 seconds.
    public var onFailure: ((String) -> Void)?
    /// The judge's latest verdict, for showing in the prompter.
    public var onAnswer: ((Bool) -> Void)?

    public init(session: ChecklistSession, judge: TopicJudge,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                startTimer: Bool = true) {
        self.session = session
        self.judge = judge
        self.now = now
        lastAsked = now()
        if startTimer {
            ticker = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    self?.tick()
                }
            }
        }
    }

    /// Call whenever new speech reached the session.
    public func heard() {
        lastSpeech = now()
        dirty = true
    }

    /// Checks whether it is time to ask.
    public func tick() {
        if stopped || asking || !dirty || session.isFinished { return }
        let t = now()
        if t < pausedUntil { return }
        if t - lastSpeech < quiet && t - lastAsked < maxWait { return }
        if session.wordsSincePointBegan < minWords { return }

        let transcript = session.transcript()
        if transcript == lastTranscript { dirty = false; return }

        dirty = false
        lastTranscript = transcript
        lastAsked = t
        ask(index: session.position, transcript: transcript)
    }

    private func ask(index: Int, transcript: String) {
        asking = true
        let items = session.items
        let question = TopicQuestion(
            point: items[index],
            previous: index > 0 ? items[index - 1] : nil,
            next: index + 1 < items.count ? items[index + 1] : nil,
            transcript: transcript)
        askID += 1
        let id = askID
        let judge = self.judge
        let work = Task { @MainActor [weak self] in
            let result: Result<Bool?, Error>
            do { result = .success(try await judge.covers(question)) } catch { result = .failure(error) }
            self?.finish(id: id, index: index, result: result)
        }
        // A judge that hangs must not stop the loop: give up on it after the timeout.
        let limit = timeout
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
            guard let self, self.asking, self.askID == id else { return }
            work.cancel()
            self.finish(id: id, index: index, result: .failure(JudgeError(status: 0, message: "The AI judge took too long to answer.")))
        }
    }

    private var askID = 0
    private var finishedID = 0

    private func finish(id: Int, index: Int, result: Result<Bool?, Error>) {
        guard !stopped, id == askID, finishedID != id else { return }
        finishedID = id
        asking = false
        do {
            switch result {
            case .success(let covered):
                if let covered {
                    onAnswer?(covered)
                    session.judged(index, covered: covered)
                }
            case .failure(let error):
                if error is CancellationError { return }
                pausedUntil = now() + 30
                onFailure?(error.localizedDescription)
            }
        }
    }

    public func stop() {
        stopped = true
        ticker?.cancel()
        ticker = nil
    }
}
