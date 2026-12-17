import AppKit
import AVFoundation
import Combine
import CueCore

/// A message along the bottom of the main window, with an optional fix.
struct Notice: Equatable {
    enum Kind { case info, warning }
    enum Fix: Equatable { case microphoneSettings, speechSettings, dictationSettings, appleIntelligenceSettings }
    var text: String
    var kind: Kind = .info
    var fix: Fix?
}

/// Runs a presentation: the session, the microphone and recogniser, the judge, the prompter, the shortcuts.
@MainActor
final class Controller: ObservableObject {
    enum State: Equatable { case stopped, preparing, listening, paused, finished }

    static let shared = Controller()

    @Published var settings: CueSettings {
        didSet { if settings != oldValue { settingsChanged(from: oldValue) } }
    }
    @Published private(set) var state: State = .stopped {
        didSet { if state != oldValue { stateChanged() } }
    }
    /// The mic level lives in its own object so only the light redraws as it changes.
    let meter = MeterModel()
    @Published private(set) var notice: Notice?
    @Published private(set) var preparingText = "Getting ready…"
    @Published private(set) var paceText = ""
    @Published private(set) var progressText = ""
    @Published private(set) var progress: Double = 0
    /// Bumps whenever the presentation moves, so views redraw.
    @Published private(set) var revision = 0
    /// The judge's last verdict, briefly, for the prompter's status row.
    @Published private(set) var judgeFlash: Bool?
    @Published private(set) var hotkeyConflicts: [HotkeyAction] = []
    /// Listening itself failed (not just any warning), for the prompter's "Can't listen".
    @Published private(set) var listenFailed = false

    private(set) var mode: CueMode = .script
    private(set) var script: ScriptSession?
    private(set) var checklist: ChecklistSession?

    let audio = AudioInput()
    private var recognizer: Recognizer?
    private var judgeLoop: JudgeLoop?
    private var appleJudge: AppleJudge?
    private let pace = PaceMeter()
    private let store = SettingsStore(url: Paths.settings)
    private var saveWork: DispatchWorkItem?
    private var lastLevelSent: Float = 0
    private var lastLevelAt: TimeInterval = 0
    private var listenAttempt = 0
    private var observers: [NSObjectProtocol] = []
    private var activity: NSObjectProtocol?
    private var tuckWork: DispatchWorkItem?
    /// True while a transcript is being applied, so a finish can tell speech from skipping.
    private var hearing = false
    private var finishedBySpeech = false
    /// The recogniser still starting up, so Stop can cancel it.
    private var starting: Recognizer?
    /// Self-test only: listen to text handed in by the test instead of the microphone.
    var simulated = false

    private(set) lazy var prompter = PrompterController(controller: self)

    var isPresenting: Bool { state != .stopped }
    var isListening: Bool { state == .listening }

    private init() {
        let firstRun = !FileManager.default.fileExists(atPath: Paths.settings.path)
        var loaded = SettingsStore(url: Paths.settings).load()
        if firstRun {
            // Something to press Start on right away, which explains Cue as you read it.
            loaded.script = Self.sampleScript
            loaded.checklist = Self.sampleChecklist
        }
        settings = loaded
        audio.onLevel = { [weak self] level in self?.levelChanged(level) }
        audio.onInterrupted = { [weak self] in self?.microphoneInterrupted() }
    }

    /// While listening, keep the display awake (you're talking, not touching the Mac) and keep
    /// App Nap from slowing the prompter down.
    private func stateChanged() {
        let busy = state == .listening || state == .preparing
        if busy, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleDisplaySleepDisabled, .latencyCritical],
                reason: "Following a presentation")
        } else if !busy, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        // Read to the last word: show "Done" for a moment, then tuck back into the notch. Not when the
        // end was reached by skipping, or in a checklist, where points can still be brought back.
        tuckWork?.cancel()
        tuckWork = nil
        if state == .finished && finishedBySpeech && script != nil {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.state == .finished else { return }
                    Log.info("Finished: tucking the prompter away")
                    self.stop()
                }
            }
            tuckWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        }
        Log.info("State: \(state)")
    }

    /// The start/pause shortcut as shown to people, e.g. "⌃⌥P".
    var startPauseLabel: String? { settings.shortcut(.startPause)?.label }

    static let sampleScript = """
    Hi, this is Cue, a teleprompter that lives in the notch. Read this out loud at your normal pace. \
    As you speak, the words you have said fade, and the next few light up, so you never lose your place.

    If you skip a line or go off script for a moment, Cue finds you again. \
    [Try pausing with ⌃⌥P, then press it again to carry on.]

    Screenshots and screen recordings leave this out, so only you see it. \
    Try a short test recording before an important one. \
    When you are done, paste your own script into Cue and press Start.
    """

    static let sampleChecklist = """
    Introduce yourself
    The problem we solve
    Show the demo
    Pricing and plans
    Next steps
    """

    // MARK: Launch

    func launched() {
        registerHotkeys()
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .listening else { return }
                Log.info("Mac going to sleep: pausing")
                self.pause()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prompter.layout() }
        })
        Log.info("Cue started, version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
    }

    func terminating() {
        stop()
        saveNow()
    }

    // MARK: Presentation

    /// Start, pause or resume: what the big button and ⌃⌥P do.
    func primaryAction() {
        switch state {
        case .stopped, .finished: start()
        case .listening: pause()
        case .paused: resume()
        case .preparing: stop()
        }
    }

    func start(_ requested: CueMode? = nil) {
        let mode = requested ?? settings.mode
        // Check there's something to present before stopping what's running.
        switch mode {
        case .script:
            guard ScriptSession(script: settings.script).follower.spokenWords > 0 else {
                show(Notice(text: "Write or import a script first.", kind: .warning))
                return
            }
        case .checklist:
            guard !ChecklistSession(text: settings.checklist).items.isEmpty else {
                show(Notice(text: "Add a talking point or two first, one per line.", kind: .warning))
                return
            }
        }
        stopListening()
        judgeLoop?.stop()
        judgeLoop = nil
        self.mode = mode
        notice = nil
        listenFailed = false
        finishedBySpeech = false

        switch mode {
        case .script:
            let session = ScriptSession(script: settings.script)
            session.onMove = { [weak self] in self?.moved() }
            script = session
            checklist = nil
        case .checklist:
            let session = ChecklistSession(text: settings.checklist)
            session.onMove = { [weak self] in self?.moved() }
            checklist = session
            script = nil
            makeJudge(for: session)
        }
        pace.reset()
        updateProgress()
        prompter.appear()
        Log.info("Start \(mode.rawValue)")
        resume()
    }

    func pause() {
        guard state == .listening || state == .preparing else { return }
        stopListening()
        state = .paused
        Log.info("Paused")
    }

    func resume() {
        guard script != nil || checklist != nil else { return }
        if isFinished { restart() }
        listenAttempt += 1
        let attempt = listenAttempt
        state = .preparing
        preparingText = "Getting ready…"
        if simulated { state = .listening; return }
        Task { await beginListening(attempt: attempt) }
    }

    func stop() {
        guard state != .stopped || prompter.isShown else { return }
        stopListening()
        judgeLoop?.stop()
        judgeLoop = nil
        prompter.disappear()
        state = .stopped
        script = nil
        checklist = nil
        paceText = ""
        progressText = ""
        Log.info("Stopped")
    }

    func restart() {
        script?.restart()
        checklist?.restart()
        pace.reset()
        if state == .finished { state = .paused }
    }

    func back() {
        if let script { script.previousSentence() } else { checklist?.back() }
        pace.reset()
    }

    func forward() {
        if let script { script.nextSentence() } else { checklist?.tick() }
        pace.reset()
    }

    /// Scrolling over the prompter moves by words.
    func nudge(_ words: Int) {
        guard let script else { return }
        script.nudge(words)
        pace.reset()
    }

    private var isFinished: Bool { script?.isFinished ?? checklist?.isFinished ?? false }

    private func moved() {
        revision &+= 1
        if let script { pace.record(script.follower.spokenWordsBefore(script.position)) }
        updateProgress()
        if isFinished && state != .finished && state != .stopped {
            finishedBySpeech = hearing
            stopListening()
            state = .finished
            Log.info("Finished")
        } else if !isFinished && state == .finished {
            state = .paused
        }
    }

    private func updateProgress() {
        if let script {
            let total = max(script.follower.spokenWords, 1)
            let done = script.follower.spokenWordsBefore(script.position)
            progress = Double(done) / Double(total)
            progressText = "\(Int((progress * 100).rounded()))% read"
            let left = pace.timeLeft(wordsLeft: script.follower.spokenWordsLeft(script.position))
            if let wpm = pace.wordsPerMinute {
                paceText = "\(Int(wpm.rounded())) wpm · \(PaceMeter.format(left)) left"
            } else {
                paceText = "\(PaceMeter.format(left)) left"
            }
        } else if let checklist {
            let total = checklist.items.count
            progress = total == 0 ? 0 : Double(checklist.position) / Double(total)
            progressText = "\(min(checklist.position, total)) of \(total) covered"
            paceText = ""
        }
    }

    // MARK: Listening

    private func beginListening(attempt: Int) async {
        guard await AudioInput.authorize() else {
            failListening(SpeechError.microphoneDenied, fix: .microphoneSettings)
            return
        }
        guard attempt == listenAttempt, state == .preparing else { return }

        let recognizer = makeRecognizer(settings.speechEngine)
        starting = recognizer
        defer { if starting === recognizer { starting = nil } }
        do {
            try audio.start(deviceUID: settings.microphone)
            try await recognizer.start(audio: audio)
        } catch {
            recognizer.stop()
            // An abandoned attempt leaves the microphone alone: a newer one may be using it.
            guard attempt == listenAttempt, state == .preparing else { return }
            audio.stop()
            // The long-form model is new; if it can't start, Dictation can.
            if settings.speechEngine == .analyzer && !(error is SpeechError && isPermissionError(error)) {
                Log.error("Speech analyzer couldn't start (\(error.localizedDescription)); using Dictation")
                show(Notice(text: "Apple's on-device speech couldn't start, so Cue is using classic Dictation for now. \(error.localizedDescription)", kind: .warning))
                let fallback = makeRecognizer(.dictation)
                starting = fallback
                do {
                    try audio.start(deviceUID: settings.microphone)
                    try await fallback.start(audio: audio)
                    guard attempt == listenAttempt, state == .preparing else { fallback.stop(); return }
                    if starting === fallback { starting = nil }
                    self.recognizer = fallback
                    state = .listening
                    listenFailed = false
                    return
                } catch {
                    fallback.stop()
                    if starting === fallback { starting = nil }
                    guard attempt == listenAttempt, state == .preparing else { return }
                    audio.stop()
                    failListening(error, fix: fix(for: error))
                    return
                }
            }
            failListening(error, fix: fix(for: error))
            return
        }
        guard attempt == listenAttempt, state == .preparing else {
            recognizer.stop()
            return
        }
        self.recognizer = recognizer
        state = .listening
        listenFailed = false
        if notice?.kind == .info { notice = nil }
    }

    private func makeRecognizer(_ kind: SpeechEngineKind) -> Recognizer {
        let recognizer: Recognizer
        switch kind {
        case .dictation:
            let dictation = DictationRecognizer()
            dictation.allowServer = settings.allowServerSpeech
            dictation.contextualStrings = contextualWords()
            recognizer = dictation
        case .analyzer:
            let analyzer = AnalyzerRecognizer()
            analyzer.contextualStrings = contextualWords()
            recognizer = analyzer
        }
        recognizer.onPartial = { [weak self] text in self?.heard(text, final: false) }
        recognizer.onFinal = { [weak self] text in self?.heard(text, final: true) }
        recognizer.onFailure = { [weak self] message in
            guard let self else { return }
            self.stopListening()
            self.state = .paused
            self.listenFailed = true
            self.show(Notice(text: message, kind: .warning))
        }
        recognizer.onStatus = { [weak self] text in self?.preparingText = text }
        return recognizer
    }

    fileprivate func heardForTest(_ text: String, final: Bool) { heard(text, final: final) }

    private func heard(_ text: String, final: Bool) {
        guard state == .listening else { return }
        hearing = true
        defer { hearing = false }
        if let script {
            if final { script.final(text) } else { script.partial(text) }
        } else if let checklist {
            if final { checklist.final(text) } else { checklist.partial(text) }
            judgeLoop?.heard()
        }
    }

    private func stopListening() {
        listenAttempt += 1
        starting?.stop()
        starting = nil
        recognizer?.stop()
        recognizer = nil
        audio.stop()
        script?.endUtterance()
        checklist?.endUtterance()
        pace.reset()
        meter.level = 0
    }

    private func failListening(_ error: Error, fix: Notice.Fix?) {
        Log.error("Can't listen: \(error.localizedDescription)")
        state = .paused
        listenFailed = true
        show(Notice(text: error.localizedDescription, kind: .warning, fix: fix))
    }

    private func isPermissionError(_ error: Error) -> Bool {
        guard let speech = error as? SpeechError else { return false }
        switch speech {
        case .microphoneDenied, .speechDenied, .noMicrophone: return true
        default: return false
        }
    }

    private func fix(for error: Error) -> Notice.Fix? {
        guard let speech = error as? SpeechError else { return nil }
        switch speech {
        case .microphoneDenied: return .microphoneSettings
        case .speechDenied: return .speechSettings
        case .notOnDevice: return .dictationSettings
        default: return nil
        }
    }

    private func microphoneInterrupted() {
        guard state == .listening else { return }
        recognizer?.stop()
        recognizer = nil
        script?.endUtterance()
        checklist?.endUtterance()
        state = .preparing
        // Give a newly plugged (or unplugged) device a moment to settle, then listen again.
        let attempt = listenAttempt + 1
        listenAttempt = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.listenAttempt == attempt, self.state == .preparing else { return }
                Task { await self.beginListening(attempt: attempt) }
            }
        }
    }

    private func levelChanged(_ value: Float) {
        let now = ProcessInfo.processInfo.systemUptime
        guard value == 0 || (now - lastLevelAt > 0.066 && abs(value - lastLevelSent) >= 0.06) else { return }
        lastLevelAt = now
        lastLevelSent = value
        meter.level = value
    }

    /// Unusual words from the script help Dictation recognise names and jargon.
    private func contextualWords() -> [String] {
        guard let script else { return [] }
        var seen = Set<String>()
        var words: [String] = []
        for token in script.tokens where !token.isCue && token.key.count >= 5 && !Words.isStopword(token.key) {
            let clean = token.text.trimmingCharacters(in: .punctuationCharacters.union(.symbols).union(.whitespaces))
            if clean.isEmpty || !seen.insert(token.key).inserted { continue }
            words.append(clean)
        }
        return words.sorted { $0.count > $1.count }
    }

    // MARK: Judge

    private func makeJudge(for session: ChecklistSession) {
        judgeLoop?.stop()
        judgeLoop = nil
        let judge: TopicJudge?
        switch settings.judge {
        case .off:
            judge = nil
        case .apple:
            if let reason = AppleJudge.unavailableReason {
                show(Notice(text: reason, kind: .info, fix: .appleIntelligenceSettings))
                judge = nil
            } else {
                let apple = appleJudge ?? AppleJudge()
                appleJudge = apple
                apple.prewarm()
                judge = apple
            }
        case .localServer:
            judge = try? ChatTopicJudge(baseURL: settings.localServerURL, model: settings.localServerModel, apiKey: "")
            if judge == nil { show(Notice(text: "The local model server address isn't valid. Key words still work.", kind: .warning)) }
        case .cloud:
            let key = Keychain.read()
            if key.isEmpty {
                show(Notice(text: "Add an API key in Settings → Checklist to use the cloud judge. Key words still work.", kind: .warning))
                judge = nil
            } else {
                judge = try? ChatTopicJudge(baseURL: settings.cloudURL, model: settings.cloudModel, apiKey: key)
            }
        }
        guard let judge else { return }
        let loop = JudgeLoop(session: session, judge: judge)
        loop.onFailure = { [weak self] message in
            self?.show(Notice(text: "AI judge: \(message) Key words still work.", kind: .warning))
        }
        loop.onAnswer = { [weak self] covered in
            self?.judgeFlash = covered
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                MainActor.assumeIsolated { self?.judgeFlash = nil }
            }
        }
        judgeLoop = loop
    }

    // MARK: Toggles

    func toggleHidden() { settings.hideFromRecordings.toggle() }

    func toggleClickThrough() { settings.clickThrough.toggle() }

    func show(_ notice: Notice) { self.notice = notice }

    func dismissNotice() {
        notice = nil
        listenFailed = false   // nothing left to "see in Cue"; the prompter says Paused instead
    }

    func open(_ fix: Notice.Fix) {
        let pane: String
        switch fix {
        case .microphoneSettings: pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .speechSettings: pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
        case .dictationSettings: pane = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
        case .appleIntelligenceSettings: pane = "x-apple.systempreferences:com.apple.Siri-Settings.extension"
        }
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    // MARK: Settings

    private func settingsChanged(from old: CueSettings) {
        let normalized = settings.normalized()
        if normalized != settings { settings = normalized }   // assigning inside didSet doesn't re-enter it
        scheduleSave()
        if settings.hotkeys != old.hotkeys { registerHotkeys() }
        prompter.settingsChanged(from: old)
        if settings.hideFromRecordings != old.hideFromRecordings {
            Log.info("Hide from recordings: \(settings.hideFromRecordings)")
        }
        let listeningChanged = settings.microphone != old.microphone || settings.speechEngine != old.speechEngine
            || settings.allowServerSpeech != old.allowServerSpeech
        if listeningChanged && (state == .listening || state == .preparing) {
            stopListening()
            resume()
        }
        let judgeChanged = settings.judge != old.judge || settings.localServerURL != old.localServerURL
            || settings.localServerModel != old.localServerModel || settings.cloudURL != old.cloudURL || settings.cloudModel != old.cloudModel
        if judgeChanged, let checklist, state != .stopped { makeJudge(for: checklist) }
    }

    /// Call after the API key changes in the keychain.
    func judgeKeyChanged() {
        if settings.judge == .cloud, let checklist, state != .stopped { makeJudge(for: checklist) }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveNow() } }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do { try store.save(settings) } catch { Log.error("Couldn't save settings: \(error.localizedDescription)") }
    }

    func registerHotkeys() {
        let keys = HotKeys.shared
        keys.unregisterAll()
        var conflicts: [HotkeyAction] = []
        for action in HotkeyAction.allCases {
            guard let shortcut = settings.shortcut(action) else { continue }
            let id = keys.register(shortcut) { [weak self] in
                MainActor.assumeIsolated { self?.perform(action) }
            }
            if id == nil { conflicts.append(action) }
        }
        hotkeyConflicts = conflicts
        if !conflicts.isEmpty { Log.error("Shortcuts taken by another app: \(conflicts.map(\.rawValue))") }
    }

    func perform(_ action: HotkeyAction) {
        switch action {
        case .startPause: primaryAction()
        case .restart: if isPresenting { restart() }
        case .back: if isPresenting { back() }
        case .forward: if isPresenting { forward() }
        case .stop: stop()
        case .toggleHidden: toggleHidden()
        case .toggleClickThrough: toggleClickThrough()
        }
    }
}

/// The microphone level, about fifteen times a second while listening.
final class MeterModel: ObservableObject {
    @Published var level: Float = 0
}

extension Controller {
    /// Self-test only: hands text to the session as if the recogniser had heard it.
    func simulateHeard(_ text: String, final: Bool) { heardForTest(text, final: final) }
}
