import AVFoundation
import Speech

/// Apple's on-device speech through SpeechAnalyzer (macOS 26). It uses the long-form SpeechTranscriber
/// model where this Mac can run it, and otherwise Apple's Dictation model through the same API, which
/// also takes words from the script as hints. Either model is downloaded once by macOS, then runs here.
@MainActor
final class AnalyzerRecognizer: Recognizer {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    /// Names and unusual words from the script (used by the Dictation model).
    var contextualStrings: [String] = []
    /// Which model ended up listening, for the log and the self-test.
    private(set) var modelName = ""

    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private weak var audio: AudioInput?
    private var running = false
    /// Set by stop(), including while start() is still waiting; a recogniser is used once.
    private var cancelled = false

    /// Stopped while start() was waiting: give up before touching the shared microphone feed.
    private func checkCancelled() throws {
        if cancelled { throw CancellationError() }
    }

    func start(audio: AudioInput) async throws {
        let english = Locale(identifier: "en-US")
        let module: any SpeechModule
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: english) {
            let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            module = transcriber
            modelName = "SpeechTranscriber"
            results = consume(transcriber.results) { (String($0.text.characters), $0.isFinal) }
        } else if let locale = await DictationTranscriber.supportedLocale(equivalentTo: english) {
            let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
            module = transcriber
            modelName = "DictationTranscriber"
            results = consume(transcriber.results) { (String($0.text.characters), $0.isFinal) }
        } else {
            throw SpeechError.unavailable("Apple's on-device speech models don't support English on this Mac. Choose classic Dictation in Settings → Speech.")
        }
        if cancelled {
            results?.cancel()
            results = nil
            throw CancellationError()
        }

        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                // First use only: macOS fetches the model once. Short text: it sits beside the notch.
                onStatus?("Speech model…")
                Log.info("Installing speech assets for \(modelName)")
                let progress = request.progress
                let ticker = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        let percent = Int((progress.fractionCompleted * 100).rounded())
                        self?.onStatus?("Speech model \(min(max(percent, 0), 99))%")
                        try? await Task.sleep(nanoseconds: 400_000_000)
                    }
                }
                defer { ticker.cancel() }
                try await request.downloadAndInstall()
                try checkCancelled()
                onStatus?("Getting ready…")
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
                throw SpeechError.unavailable("Apple's speech model has no audio format it can use.")
            }
            try checkCancelled()

            let analyzer = SpeechAnalyzer(modules: [module])
            if modelName == "DictationTranscriber", !contextualStrings.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = Array(contextualStrings.prefix(100))
                try? await analyzer.setContext(context)
            }
            let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            try await analyzer.start(inputSequence: stream)
            if cancelled {
                continuation.finish()
                await analyzer.cancelAndFinishNow()
                throw CancellationError()
            }
            self.analyzer = analyzer
            self.continuation = continuation
            self.audio = audio
            running = true

            let converter = BufferConverter(to: format)
            audio.sink.set({ buffer in
                do {
                    if let converted = try converter.convert(buffer) { continuation.yield(AnalyzerInput(buffer: converted)) }
                } catch {
                    Log.error("Audio conversion failed: \(error.localizedDescription)")
                }
            }, owner: self)
            Log.info("Speech analyzer on: \(modelName), \(format.sampleRate) Hz")
        } catch {
            results?.cancel()
            results = nil
            throw error
        }
    }

    /// Reads one model's results on the main actor: volatile ones as partials, final ones as finals.
    private func consume<S: AsyncSequence & Sendable>(_ sequence: S, _ read: @escaping @Sendable (S.Element) -> (String, Bool)) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            do {
                for try await element in sequence {
                    guard let self else { return }
                    guard self.running else { continue }
                    let (text, isFinal) = read(element)
                    if isFinal { self.onFinal?(text) } else { self.onPartial?(text) }
                }
            } catch {
                guard let self, self.running, !Task.isCancelled else { return }
                Log.error("Speech analyzer failed: \(error.localizedDescription)")
                self.stop()
                self.onFailure?("Apple's speech model stopped: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        cancelled = true
        guard running || analyzer != nil || results != nil else { return }
        running = false
        audio?.sink.clear(owner: self)
        continuation?.finish()
        continuation = nil
        results?.cancel()
        results = nil
        if let analyzer {
            Task { await analyzer.cancelAndFinishNow() }
        }
        analyzer = nil
    }
}

/// Converts microphone buffers to the format the analyzer wants. Used only on the tap thread.
private final class BufferConverter: @unchecked Sendable {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) { self.format = format }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }

        var error: NSError?
        var consumed = false
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error { throw error ?? NSError(domain: "Cue", code: 1) }
        return output.frameLength > 0 ? output : nil
    }
}
