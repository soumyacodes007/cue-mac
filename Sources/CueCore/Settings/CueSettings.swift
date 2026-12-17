import Foundation

public enum CueMode: String, Codable, CaseIterable, Sendable {
    case script, checklist
}

/// Which on-device recogniser listens.
public enum SpeechEngineKind: String, Codable, CaseIterable, Sendable {
    /// The classic recogniser (SFSpeechRecognizer), forced to run on this Mac. Needs Speech Recognition permission.
    case dictation
    /// SpeechAnalyzer (macOS 26): the long-form model where the Mac can run it, else the Dictation model. Downloads once.
    case analyzer

    public var title: String {
        switch self {
        case .dictation: return "Apple Dictation, classic (on this Mac)"
        case .analyzer: return "Apple on-device speech (recommended)"
        }
    }
}

/// Who judges paraphrased checklist points.
public enum JudgeKind: String, Codable, CaseIterable, Sendable {
    case off
    /// Apple Intelligence's on-device model. Nothing leaves the Mac.
    case apple
    /// A model server on this Mac or network: Ollama, LM Studio, llama.cpp.
    case localServer
    /// A cloud API (OpenRouter, OpenAI, Gemini…). What you say is sent there.
    case cloud

    public var title: String {
        switch self {
        case .off: return "Off — key words only"
        case .apple: return "Apple Intelligence (on this Mac)"
        case .localServer: return "Local model server"
        case .cloud: return "Cloud API"
        }
    }
}

/// A global shortcut: a macOS virtual key code and Carbon modifier flags.
public struct Shortcut: Codable, Equatable, Hashable, Sendable {
    public var keyCode: Int
    public var modifiers: Int
    public var label: String

    public init(keyCode: Int, modifiers: Int, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    // Carbon modifier flags (cmdKey, shiftKey, optionKey, controlKey).
    public static let command = 256, shift = 512, option = 2048, control = 4096

    /// "⌃⌥" + key name, in the order macOS menus show them.
    public static func label(modifiers: Int, key: String) -> String {
        var s = ""
        if modifiers & control != 0 { s += "⌃" }
        if modifiers & option != 0 { s += "⌥" }
        if modifiers & shift != 0 { s += "⇧" }
        if modifiers & command != 0 { s += "⌘" }
        return s + key
    }
}

public enum HotkeyAction: String, Codable, CaseIterable, Sendable {
    case startPause, restart, back, forward, stop, toggleHidden, toggleClickThrough

    public var title: String {
        switch self {
        case .startPause: return "Start · pause · resume"
        case .restart: return "Restart from the top"
        case .back: return "Previous sentence · bring back a point"
        case .forward: return "Next sentence · tick off a point"
        case .stop: return "Stop and hide"
        case .toggleHidden: return "Hide · show in recordings"
        case .toggleClickThrough: return "Click-through on · off"
        }
    }

    public var defaultShortcut: Shortcut {
        let mods = Shortcut.control | Shortcut.option
        func key(_ code: Int, _ name: String) -> Shortcut { Shortcut(keyCode: code, modifiers: mods, label: Shortcut.label(modifiers: mods, key: name)) }
        switch self {
        case .startPause: return key(35, "P")
        case .restart: return key(15, "R")
        case .back: return key(123, "←")
        case .forward: return key(124, "→")
        case .stop: return key(47, ".")
        case .toggleHidden: return key(4, "H")
        case .toggleClickThrough: return key(17, "T")
        }
    }
}

/// Everything Cue remembers between runs, kept as JSON in Application Support.
/// Every field decodes on its own, so one bad value never resets the rest.
public struct CueSettings: Codable, Equatable, Sendable {
    // What to present
    public var mode: CueMode = .script
    public var script = ""
    public var checklist = ""

    // How the prompter looks
    public var fontSize: Double = 22
    public var panelWidth: Double = 560
    public var lines = 3
    public var highlightWords = 6
    public var showPace = true

    // Where it sits: nil display = the one with the notch, else the main one; nil offset = at the top centre
    public var display: String?
    public var offsetX: Double?
    public var offsetY: Double?

    // Behaviour
    public var hideFromRecordings = true
    public var clickThrough = false
    public var microphone: String?
    public var speechEngine: SpeechEngineKind = .analyzer
    /// Local first: speech never goes to Apple's servers unless this is on.
    public var allowServerSpeech = false

    // Checklist judge
    public var judge: JudgeKind = .apple
    public var localServerURL = "http://localhost:11434/v1"
    public var localServerModel = "llama3.2"
    public var cloudURL = "https://openrouter.ai/api/v1"
    public var cloudModel = "google/gemini-3.1-flash-lite"

    public var hotkeys: [HotkeyAction: Shortcut] = [:]

    public init() {}

    public func shortcut(_ action: HotkeyAction) -> Shortcut? {
        if let custom = hotkeys[action] { return custom.keyCode < 0 ? nil : custom }
        return action.defaultShortcut
    }

    /// Fixes values that are out of range after hand editing or an old version.
    public func normalized() -> CueSettings {
        var s = self
        if !s.fontSize.isFinite { s.fontSize = 22 }
        if !s.panelWidth.isFinite { s.panelWidth = 560 }
        s.fontSize = min(max(s.fontSize, 12), 72)
        s.panelWidth = min(max(s.panelWidth, 320), 1600)
        s.lines = min(max(s.lines, 1), 6)
        s.highlightWords = min(max(s.highlightWords, 1), 20)
        if let x = s.offsetX, !x.isFinite { s.offsetX = nil }
        if let y = s.offsetY, !y.isFinite { s.offsetY = nil }
        return s
    }

    enum CodingKeys: String, CodingKey {
        case mode, script, checklist, fontSize, panelWidth, lines, highlightWords, showPace
        case display, offsetX, offsetY, hideFromRecordings, clickThrough, microphone, speechEngine, allowServerSpeech
        case judge, localServerURL, localServerModel, cloudURL, cloudModel, hotkeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CueSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        mode = get(.mode, d.mode)
        script = get(.script, d.script)
        checklist = get(.checklist, d.checklist)
        fontSize = get(.fontSize, d.fontSize)
        panelWidth = get(.panelWidth, d.panelWidth)
        lines = get(.lines, d.lines)
        highlightWords = get(.highlightWords, d.highlightWords)
        showPace = get(.showPace, d.showPace)
        display = get(.display, d.display)
        offsetX = get(.offsetX, d.offsetX)
        offsetY = get(.offsetY, d.offsetY)
        hideFromRecordings = get(.hideFromRecordings, d.hideFromRecordings)
        clickThrough = get(.clickThrough, d.clickThrough)
        microphone = get(.microphone, d.microphone)
        speechEngine = get(.speechEngine, d.speechEngine)
        allowServerSpeech = get(.allowServerSpeech, d.allowServerSpeech)
        judge = get(.judge, d.judge)
        localServerURL = get(.localServerURL, d.localServerURL)
        localServerModel = get(.localServerModel, d.localServerModel)
        cloudURL = get(.cloudURL, d.cloudURL)
        cloudModel = get(.cloudModel, d.cloudModel)
        // Keys are action names; unknown actions and broken entries are skipped one by one.
        let raw = (try? c.decodeIfPresent([String: Shortcut?].self, forKey: .hotkeys)) ?? nil
        hotkeys = [:]
        for (name, shortcut) in raw ?? [:] {
            if let action = HotkeyAction(rawValue: name), let shortcut { hotkeys[action] = shortcut }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(script, forKey: .script)
        try c.encode(checklist, forKey: .checklist)
        try c.encode(fontSize, forKey: .fontSize)
        try c.encode(panelWidth, forKey: .panelWidth)
        try c.encode(lines, forKey: .lines)
        try c.encode(highlightWords, forKey: .highlightWords)
        try c.encode(showPace, forKey: .showPace)
        try c.encodeIfPresent(display, forKey: .display)
        try c.encodeIfPresent(offsetX, forKey: .offsetX)
        try c.encodeIfPresent(offsetY, forKey: .offsetY)
        try c.encode(hideFromRecordings, forKey: .hideFromRecordings)
        try c.encode(clickThrough, forKey: .clickThrough)
        try c.encodeIfPresent(microphone, forKey: .microphone)
        try c.encode(speechEngine, forKey: .speechEngine)
        try c.encode(allowServerSpeech, forKey: .allowServerSpeech)
        try c.encode(judge, forKey: .judge)
        try c.encode(localServerURL, forKey: .localServerURL)
        try c.encode(localServerModel, forKey: .localServerModel)
        try c.encode(cloudURL, forKey: .cloudURL)
        try c.encode(cloudModel, forKey: .cloudModel)
        try c.encode(Dictionary(uniqueKeysWithValues: hotkeys.map { ($0.key.rawValue, $0.value) }), forKey: .hotkeys)
    }
}

/// Loads and saves settings, writing atomically so a crash never leaves half a file.
public final class SettingsStore {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> CueSettings {
        guard let data = try? Data(contentsOf: url) else { return CueSettings() }
        do {
            return try JSONDecoder().decode(CueSettings.self, from: data).normalized()
        } catch {
            // Not JSON at all: keep a copy for the user and start fresh.
            let broken = url.appendingPathExtension("broken")
            try? FileManager.default.removeItem(at: broken)
            try? FileManager.default.copyItem(at: url, to: broken)
            return CueSettings()
        }
    }

    public func save(_ settings: CueSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
