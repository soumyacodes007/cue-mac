import AVFoundation
import CueCore
import Speech

/// Something that turns the microphone into partial and final transcripts of utterances.
@MainActor
protocol Recognizer: AnyObject {
    /// The growing transcript of the current utterance, which may be revised.
    var onPartial: ((String) -> Void)? { get set }
    /// The settled transcript of an utterance; the next partial starts a new one.
    var onFinal: ((String) -> Void)? { get set }
    /// Listening stopped for good.
    var onFailure: ((String) -> Void)? { get set }
    /// Progress worth showing while getting ready ("Downloading…").
    var onStatus: ((String) -> Void)? { get set }

    func start(audio: AudioInput) async throws
    func stop()
}

/// Apple's Dictation recogniser (SFSpeechRecognizer), forced to run on this Mac.
///
/// One recognition request lasts about a minute at most, so requests are rotated every 50 seconds, and
/// when one ends (or macOS quietly begins a new utterance inside it) the previous text is settled.
@MainActor
final class DictationRecognizer: Recognizer {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    /// Words that help recognition: names and unusual words from the script.
    var contextualStrings: [String] = []
    /// Local first: without this, speech never goes to Apple's servers.
    var allowServer = false

    private var recognizer: SFSpeechRecognizer?
    private let box = RequestBox()
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var lastText = ""
    private var lastWords: [String] = []
    private var rotateTimer: Timer?
    private var failures: [Date] = []
    private var running = false
    /// Set by stop(), including while start() is still waiting; a recogniser is used once.
    private var cancelled = false
    private weak var audio: AudioInput?

    private let segmentLength: TimeInterval = 50

    static func authorize() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }

    func start(audio: AudioInput) async throws {
        guard await Self.authorize() else { throw SpeechError.speechDenied }
        if cancelled { throw CancellationError() }   // stopped while waiting for permission
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else {
            throw SpeechError.unavailable("English speech recognition isn't available on this Mac.")
        }
        guard recognizer.isAvailable else {
            throw SpeechError.unavailable("Speech recognition is busy or unavailable right now. Try again in a moment.")
        }
        if !recognizer.supportsOnDeviceRecognition && !allowServer { throw SpeechError.notOnDevice }
        self.recognizer = recognizer
        self.audio = audio
        running = true
        failures = []
        let box = self.box
        audio.sink.set({ buffer in box.append(buffer) }, owner: self)
        beginSegment()
        Log.info("Dictation recogniser on (on device: \(recognizer.supportsOnDeviceRecognition))")
    }

    func stop() {
        cancelled = true
        running = false
        generation += 1
        rotateTimer?.invalidate()
        rotateTimer = nil
        audio?.sink.clear(owner: self)
        box.request?.endAudio()
        box.request = nil
        task?.cancel()
        task = nil
        lastText = ""
        lastWords = []
    }

    private func beginSegment() {
        guard running, let recognizer else { return }
        generation += 1
        let current = generation

        box.request?.endAudio()
        task?.cancel()

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = false
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition || !allowServer
        request.contextualStrings = Array(contextualStrings.prefix(100))
        box.request = request

        lastText = ""
        lastWords = []
        task = recognizer.recognitionTask(with: request, resultHandler: Self.handler(owner: self, generation: current))

        rotateTimer?.invalidate()
        rotateTimer = Timer.scheduledTimer(withTimeInterval: segmentLength, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.rotate() }
        }
    }

    /// Settles what was heard and carries on in a fresh request.
    private func rotate() {
        guard running else { return }
        settle()
        beginSegment()
    }

    private func settle() {
        if !lastText.isEmpty { onFinal?(lastText) }
        lastText = ""
        lastWords = []
    }

    fileprivate func handle(generation: Int, text: String, isFinal: Bool, error: Error?) {
        guard generation == self.generation, running else { return }

        if !text.isEmpty {
            let words = Words.split(text)
            // After a pause macOS may start a new utterance inside the same request: the transcript drops
            // back to just the new words without a final result. Settle the old one first.
            if Self.isNewUtterance(words, after: lastWords) { settle() }
            lastText = text
            lastWords = words
            if isFinal { settle() } else { onPartial?(text) }
        }
        guard isFinal || error != nil else { return }
        if !isFinal { settle() }

        if let error, text.isEmpty, !Self.isBenign(error) {
            let now = Date()
            failures = failures.filter { now.timeIntervalSince($0) < 10 } + [now]
            Log.error("Recognition error: \(error.localizedDescription)")
            if failures.count >= 5 {
                stop()
                onFailure?("Speech recognition stopped: \(error.localizedDescription)")
                return
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == generation else { return }
                self.beginSegment()
            }
        }
    }

    /// A transcript that is shorter and starts differently is a new utterance, not a revision.
    nonisolated static func isNewUtterance(_ words: [String], after previous: [String]) -> Bool {
        guard previous.count >= 2, !words.isEmpty, words.count < previous.count else { return false }
        return words.first != previous.first
    }

    private static func isBenign(_ error: Error) -> Bool {
        // 1110: no speech detected; 216, 301: request cancelled or ended; 203: retry.
        [1110, 216, 301, 203].contains((error as NSError).code)
    }

    private nonisolated static func handler(owner: DictationRecognizer, generation: Int) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { [weak owner] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let isFinal = result?.isFinal ?? false
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    owner?.handle(generation: generation, text: text, isFinal: isFinal, error: error)
                }
            }
        }
    }
}

/// The current request, swapped atomically while the tap thread appends to it.
private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var current: SFSpeechAudioBufferRecognitionRequest?

    var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return current }
        set { lock.lock(); current = newValue; lock.unlock() }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        current?.append(buffer)
        lock.unlock()
    }
}
