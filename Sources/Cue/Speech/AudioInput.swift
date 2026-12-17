import AVFoundation
import AudioToolbox
import CoreAudio

enum SpeechError: LocalizedError {
    case microphoneDenied
    case speechDenied
    case noMicrophone
    case notOnDevice
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Cue can't hear you: allow the microphone in System Settings → Privacy & Security → Microphone."
        case .speechDenied:
            return "Allow Speech Recognition for Cue in System Settings → Privacy & Security → Speech Recognition."
        case .noMicrophone:
            return "No microphone found. Plug one in or pick another in Settings."
        case .notOnDevice:
            return "English speech recognition isn't on this Mac yet. Turn on Dictation in System Settings → Keyboard so macOS downloads it, then press Start again."
        case .unavailable(let message):
            return message
        }
    }
}

/// Hands audio from the realtime tap thread to whoever is listening, without blocking on the main thread.
/// Each recogniser clears only its own consumer, so one that was abandoned while starting can't cut
/// off the one that replaced it.
final class BufferSink: @unchecked Sendable {
    private let lock = NSLock()
    private var consumer: ((AVAudioPCMBuffer) -> Void)?
    private var owner: ObjectIdentifier?

    func set(_ consumer: ((AVAudioPCMBuffer) -> Void)?, owner: AnyObject? = nil) {
        lock.lock()
        self.consumer = consumer
        self.owner = owner.map(ObjectIdentifier.init)
        lock.unlock()
    }

    func clear(owner: AnyObject) {
        lock.lock()
        if self.owner == ObjectIdentifier(owner) {
            consumer = nil
            self.owner = nil
        }
        lock.unlock()
    }

    func deliver(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let consumer = self.consumer
        lock.unlock()
        consumer?(buffer)
    }
}

/// The microphone: one AVAudioEngine tap, handed to whichever recogniser is listening.
@MainActor
final class AudioInput {
    private var engine = AVAudioEngine()
    let sink = BufferSink()
    private var observer: NSObjectProtocol?
    private(set) var isRunning = false

    /// Mic level 0…1, on the main thread, about twelve times a second.
    var onLevel: ((Float) -> Void)?
    /// The device went away or its format changed; the engine has stopped.
    var onInterrupted: (() -> Void)?

    static func authorize() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(deviceUID: String?) throws {
        stop()
        // With no input device the node still reports a format, but installTap raises an
        // Objective-C exception, so check for a device and a usable format first.
        guard Microphones.hasAnyInput else { throw SpeechError.noMicrophone }
        engine = AVAudioEngine()
        let input = engine.inputNode
        if let device = Microphones.device(uid: deviceUID), let unit = input.audioUnit {
            var id = device.id
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr { Log.error("Couldn't select microphone \(device.name): \(status)") }
        }
        let hardware = input.inputFormat(forBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard hardware.channelCount > 0, hardware.sampleRate > 0, format.channelCount > 0, format.sampleRate > 0 else {
            throw SpeechError.noMicrophone
        }

        let sink = self.sink
        let meter = LevelMeter { [weak self] level in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onLevel?(level) } }
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            sink.deliver(buffer)
            meter.measure(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw SpeechError.unavailable("The microphone wouldn't start: \(error.localizedDescription)")
        }
        isRunning = true
        Log.info("Microphone on: \(format.sampleRate) Hz, \(format.channelCount) ch")

        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isRunning else { return }
                Log.info("Audio configuration changed")
                self.stop()
                self.onInterrupted?()
            }
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        isRunning = false
        onLevel?(0)
    }
}

/// RMS level of every other buffer, mapped from -50…-5 dBFS to 0…1.
private final class LevelMeter: @unchecked Sendable {
    private var counter = 0
    private let report: (Float) -> Void

    init(report: @escaping (Float) -> Void) { self.report = report }

    func measure(_ buffer: AVAudioPCMBuffer) {
        counter += 1
        guard counter % 2 == 0, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<count { sum += samples[i] * samples[i] }
        let rms = (sum / Float(count)).squareRoot()
        let db = 20 * log10(max(rms, 0.000_01))
        report(min(max((db + 50) / 45, 0), 1))
    }
}
