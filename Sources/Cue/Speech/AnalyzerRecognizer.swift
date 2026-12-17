import AVFoundation
import Speech

/// Apple's long-form on-device model (SpeechAnalyzer + SpeechTranscriber, macOS 26). Its English model
/// is downloaded once by macOS and then runs entirely on this Mac.
@MainActor
final class AnalyzerRecognizer: Recognizer {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onFailure: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private weak var audio: AudioInput?
    private var running = false

    func start(audio: AudioInput) async throws {
        guard SpeechTranscriber.isAvailable else {
            throw SpeechError.unavailable("This Mac can't run Apple's long-form speech model. Choose Apple Dictation in Settings → Speech.")
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else {
            throw SpeechError.unavailable("Apple's long-form speech model doesn't support English on this Mac.")
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)

        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onStatus?("Downloading Apple's English speech model…")
            Log.info("Installing speech assets")
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechError.unavailable("Apple's speech model has no audio format it can use.")
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.start(inputSequence: stream)
        self.analyzer = analyzer
        self.continuation = continuation
        self.audio = audio
        running = true

        results = Task { @MainActor [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self, self.running else { break }
                    let text = String(result.text.characters)
                    if result.isFinal { self.onFinal?(text) } else { self.onPartial?(text) }
                }
            } catch {
                guard let self, self.running, !Task.isCancelled else { return }
                Log.error("Speech analyzer failed: \(error.localizedDescription)")
                self.stop()
                self.onFailure?("Apple's speech model stopped: \(error.localizedDescription)")
            }
        }

        let converter = BufferConverter(to: format)
        audio.sink.set { buffer in
            do {
                if let converted = try converter.convert(buffer) { continuation.yield(AnalyzerInput(buffer: converted)) }
            } catch {
                Log.error("Audio conversion failed: \(error.localizedDescription)")
            }
        }
        Log.info("Speech analyzer on: \(format.sampleRate) Hz")
    }

    func stop() {
        guard running || analyzer != nil else { return }
        running = false
        audio?.sink.set(nil)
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
