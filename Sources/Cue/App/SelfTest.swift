import AppKit
import AVFoundation
import CueCore
import Speech

/// `Cue --selftest <folder> [--audio <file>]`: drives the real app without a microphone, for CI.
/// Renders the windows to PNGs, follows a script from simulated speech, checks that hiding from
/// recordings holds, and runs Apple's on-device recognisers on a recording along the live-mic path.
@MainActor
enum SelfTest {
    static var folder: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    private static var audioFile: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--audio"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1])
    }

    private static var results: [String: Any] = [:]
    private static var failures: [String] = []

    static let script = """
    Today I want to show you a teleprompter that follows your voice. It highlights the next words you need to say. \
    [pause] When you skip a sentence it catches up on its own. We launched it in 2026 with 42 people, and it runs \
    entirely on your Mac.
    """

    static func run(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Task { @MainActor in
            await steps(folder)
            results["failures"] = failures
            if let data = try? JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: folder.appendingPathComponent("results.json"))
                print(String(decoding: data, as: UTF8.self))
            }
            print(failures.isEmpty ? "SELFTEST PASSED" : "SELFTEST FAILED: \(failures.joined(separator: "; "))")
            exit(failures.isEmpty ? 0 : 1)
        }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: Any = "") {
        results[name] = ok ? "ok \(detail)" : "FAILED \(detail)"
        if !ok { failures.append("\(name) \(detail)") }
        print("\(ok ? "✓" : "✗") \(name) \(detail)")
    }

    private static func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func steps(_ folder: URL) async {
        let c = Controller.shared
        c.simulated = true
        check("first launch has a sample to try",
              c.settings.script == Controller.sampleScript && c.settings.checklist == Controller.sampleChecklist)
        MainWindow.shared.show(tab: .script)
        await wait(1)
        snapshot(MainWindow.shared.window?.contentView, folder, "main-first-launch.png")
        var s = c.settings
        s.script = script
        s.checklist = "Who it's for\nHide it from screen recordings\nPricing and plans\nQuestions"
        s.judge = .off
        c.settings = s

        // Main window, both tabs.
        MainWindow.shared.show(tab: .script)
        await wait(1)
        snapshot(MainWindow.shared.window?.contentView, folder, "main-script.png")
        MainWindow.shared.show(tab: .settings)
        await wait(0.8)
        snapshot(MainWindow.shared.window?.contentView, folder, "main-settings.png")
        screencapture(folder, "screen-settings.png")   // the window snapshot can't draw every control
        MainWindow.shared.show(tab: .script)

        // Script mode from simulated speech.
        c.start(.script)
        await wait(0.8)
        check("prompter shown", c.prompter.isShown && c.prompter.panel?.isVisible == true)
        snapshot(c.prompter.panel?.contentView, folder, "prompter-start.png")
        c.simulateHeard("today i want to show you a", final: false)
        c.simulateHeard("today i want to show you a teleprompter that follows your voice", final: true)
        c.simulateHeard("it highlights the next words", final: false)
        await wait(1)
        let next = c.script.map { $0.tokens[min($0.position, $0.tokens.count - 1)].key } ?? "?"
        check("follows simulated speech", next == "you", "next word: \(next)")
        snapshot(c.prompter.panel?.contentView, folder, "prompter-reading.png")
        results["pace"] = c.paceText
        results["progress"] = c.progressText

        // Hiding from recordings, including the hide → show → hide case macOS 26 gets wrong.
        if let panel = c.prompter.panel {
            check("hidden from capture", !CapturePrivacy.isCapturable(panel))
            screencapture(folder, "screen-hidden.png")
            c.settings.hideFromRecordings = false
            await wait(0.5)
            if let shown = c.prompter.panel { check("visible when asked", CapturePrivacy.isCapturable(shown)) }
            screencapture(folder, "screen-visible.png")
            c.settings.hideFromRecordings = true
            await wait(0.8)
            if let again = c.prompter.panel { check("hidden again", !CapturePrivacy.isCapturable(again)) }
        }

        // Dragged away from the notch: floating shape, then back (captured while visible in recordings).
        let pinnedFrame = c.prompter.panel?.frame ?? .zero
        c.settings.hideFromRecordings = false
        c.settings.offsetX = 180
        c.settings.offsetY = 120
        await wait(0.6)
        snapshot(c.prompter.panel?.contentView, folder, "prompter-floating.png")
        let floatingFrame = c.prompter.panel?.frame ?? .zero
        check("drag offset moves it", floatingFrame.minX - pinnedFrame.minX == 180 && pinnedFrame.maxY - floatingFrame.maxY == 120, "\(pinnedFrame) → \(floatingFrame)")
        screencapture(folder, "screen-floating.png")
        c.settings.hideFromRecordings = true
        c.settings.offsetX = nil
        c.settings.offsetY = nil

        // Checklist mode.
        c.start(.checklist)
        await wait(0.5)
        c.simulateHeard("so who is this for it's for anyone who records demos", final: true)
        c.simulateHeard("now i'm hiding it so the screen recorder can't see it", final: false)
        await wait(0.8)
        check("checklist ticks", c.checklist?.position == 2, "position \(c.checklist?.position ?? -1)")
        snapshot(c.prompter.panel?.contentView, folder, "prompter-checklist.png")
        c.stop()
        await wait(0.8)
        check("tucks back into the notch", c.prompter.panel?.isVisible != true)

        // Grows out of the notch again, captured mid-way and settled (visible in recordings for this).
        c.settings.hideFromRecordings = false
        c.start(.script)
        await wait(0.12)
        screencapture(folder, "screen-notch-growing.png")
        await wait(0.8)
        screencapture(folder, "screen-notch-open.png")
        check("grows out of the notch", c.prompter.isShown && c.prompter.panel?.isVisible == true)

        // Paused shows how to carry on.
        c.pause()
        await wait(0.4)
        snapshot(c.prompter.panel?.contentView, folder, "prompter-paused.png")
        c.stop()
        c.settings.hideFromRecordings = true
        await wait(0.6)

        // The first-launch sample, read to the end: "Done", then it tucks itself away.
        c.settings.script = Controller.sampleScript
        c.start(.script)
        await wait(0.6)
        let spoken = Controller.sampleScript
            .replacingOccurrences(of: "\\[[^\\]]*\\]", with: " ", options: .regularExpression)
            .split(whereSeparator: { ".\n".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for sentence in spoken {
            c.simulateHeard(sentence.lowercased(), final: true)
            await wait(0.15)
        }
        await wait(0.5)
        check("sample script reads to the end", c.state == .finished, "state \(c.state), progress \(c.progressText)")
        snapshot(c.prompter.panel?.contentView, folder, "prompter-done.png")
        await wait(3.5)
        check("tucks away after Done", !c.prompter.isShown && c.state == .stopped)
        await wait(0.6)

        // Apple's recognisers on a recording, fed exactly like the microphone.
        if let audio = audioFile {
            await recognise(audio, engine: .analyzer)
            await recognise(audio, engine: .dictation)
        }
        results["appleIntelligence"] = AppleJudge.unavailableReason ?? "available"
    }

    /// Plays a file into the same sink the microphone uses and follows the script from the result.
    private static func recognise(_ url: URL, engine: SpeechEngineKind) async {
        let name = "speech \(engine.rawValue)"
        let session = ScriptSession(script: script)
        let audio = AudioInput()
        let recognizer: Recognizer
        switch engine {
        case .analyzer:
            let analyzer = AnalyzerRecognizer()
            analyzer.contextualStrings = ["teleprompter", "highlights"]
            recognizer = analyzer
        case .dictation:
            // Dictation needs Speech Recognition permission, which a CI machine can't grant.
            guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
                results[name] = "skipped: speech recognition not authorised (\(SFSpeechRecognizer.authorizationStatus().rawValue))"
                return
            }
            let dictation = DictationRecognizer()
            dictation.contextualStrings = ["teleprompter"]
            recognizer = dictation
        }
        var heard: [String] = []
        recognizer.onPartial = { session.partial($0) }
        recognizer.onFinal = { text in
            heard.append(text)
            session.final(text)
        }
        var failure: String?
        recognizer.onFailure = { failure = $0 }

        // Cancel, then Start again: a recogniser abandoned mid-start must leave the new one's audio alone.
        var abandoned: Task<Void, Never>?
        if engine == .analyzer {
            let stale = AnalyzerRecognizer()
            stale.onPartial = { _ in results["\(name) stale heard"] = "yes" }
            abandoned = Task { @MainActor in _ = try? await stale.start(audio: audio) }
            await wait(0.05)
            stale.stop()
        }

        let started = Date()
        do {
            try await withTimeout(120) { try await recognizer.start(audio: audio) }
        } catch {
            check(name, false, "didn't start: \(error.localizedDescription)")
            return
        }
        await abandoned?.value
        let setup = Date().timeIntervalSince(started)
        if let analyzer = recognizer as? AnalyzerRecognizer { results["\(name) model"] = analyzer.modelName }
        do {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let chunk: AVAudioFrameCount = 4096
            while file.framePosition < file.length {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { break }
                try file.read(into: buffer, frameCount: chunk)
                audio.sink.deliver(buffer)
                await wait(Double(buffer.frameLength) / format.sampleRate)   // real time, like a microphone
            }
            // Trailing silence lets the recogniser settle the last words.
            if let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate)) {
                silence.frameLength = silence.frameCapacity
                for _ in 0..<3 { audio.sink.deliver(silence); await wait(1) }
            }
        } catch {
            failure = "couldn't read audio: \(error.localizedDescription)"
        }
        await wait(2)
        recognizer.stop()
        let reached = session.follower.spokenWordsBefore(session.position)
        let total = session.follower.spokenWords
        results["\(name) transcript"] = heard.joined(separator: " | ")
        results["\(name) setup seconds"] = String(format: "%.1f", setup)
        check(name, failure == nil && reached >= total - 3, "followed \(reached) of \(total) words\(failure.map { ", \($0)" } ?? "")")
    }

    private static func withTimeout(_ seconds: Double, _ work: @escaping () async throws -> Void) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw SpeechError.unavailable("timed out after \(Int(seconds)) s")
            }
            try await group.next()
            group.cancelAll()
        }
    }

    private static func snapshot(_ view: NSView?, _ folder: URL, _ name: String) {
        guard let view, view.bounds.width > 0, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            check("snapshot \(name)", false, "no view")
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
    }

    private static func screencapture(_ folder: URL, _ name: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", folder.appendingPathComponent(name).path]
        try? process.run()
        process.waitUntilExit()
    }
}
