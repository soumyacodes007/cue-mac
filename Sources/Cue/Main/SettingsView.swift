import AppKit
import CueCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var controller: Controller
    @State private var apiKey = Keychain.read()
    @State private var testResult: String?
    @State private var testing = false
    @State private var loginItem = LoginItem.isEnabled
    @State private var loginMessage: String?
    @State private var microphones = Microphones.inputs()

    private var s: Binding<CueSettings> { $controller.settings }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                prompter
                speech
                checklist
                privacy
                shortcuts
                general
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .onAppear { microphones = Microphones.inputs() }
    }

    // MARK: Sections

    private var prompter: some View {
        SettingsSection(title: "Prompter") {
            SliderRow(title: "Text size", value: s.fontSize, range: 14...48, step: 1) { "\(Int($0)) pt" }
            SliderRow(title: "Width", value: s.panelWidth, range: 360...1200, step: 10) { "\(Int($0)) pt" }
            SliderRow(title: "Lines", value: Binding(get: { Double(controller.settings.lines) },
                                                     set: { controller.settings.lines = Int($0) }),
                      range: 1...6, step: 1) { "\(Int($0))" }
            SliderRow(title: "Words lit ahead", value: Binding(get: { Double(controller.settings.highlightWords) },
                                                               set: { controller.settings.highlightWords = Int($0) }),
                      range: 1...12, step: 1) { "\(Int($0))" }
            Toggle("Show pace and time left", isOn: s.showPace).toggleStyle(SwitchStyle())
            Row(title: "Display") {
                Picker("", selection: s.display) {
                    Text("Automatic (the one with the notch)").tag(String?.none)
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .labelsHidden()
                .frame(maxWidth: 260)
            }
            if controller.settings.offsetX != nil || controller.settings.offsetY != nil {
                Button("Move it back under the notch") {
                    controller.settings.offsetX = nil
                    controller.settings.offsetY = nil
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            Hint("Drag the prompter to move it; drop it near the top to snap back. Scroll over it to nudge the place, right-click for more.")
        }
    }

    private var speech: some View {
        SettingsSection(title: "Speech") {
            Row(title: "Recogniser") {
                Picker("", selection: s.speechEngine) {
                    ForEach(SpeechEngineKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(maxWidth: 300)
            }
            Hint(controller.settings.speechEngine == .dictation
                 ? "The older recogniser, forced to run on this Mac. It asks for Speech Recognition permission."
                 : "Apple's long-form model where this Mac can run it, otherwise the Dictation model; names from your script help it. macOS downloads the model once, then everything runs on this Mac.")
            Row(title: "Microphone") {
                Picker("", selection: s.microphone) {
                    Text("System default").tag(String?.none)
                    ForEach(microphones, id: \.uid) { Text($0.name).tag(String?.some($0.uid)) }
                }
                .labelsHidden()
                .frame(maxWidth: 300)
            }
            Toggle("Allow Apple's servers if this Mac can't recognise English itself", isOn: s.allowServerSpeech)
                .toggleStyle(SwitchStyle())
            Hint("Off keeps Cue local: what you say never leaves this Mac.")
        }
    }

    private var checklist: some View {
        SettingsSection(title: "Checklist") {
            Hint("Key words tick points off on their own. A judge also understands when you say it in your own words.")
            Row(title: "Judge") {
                Picker("", selection: s.judge) {
                    ForEach(JudgeKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(maxWidth: 300)
            }
            switch controller.settings.judge {
            case .off:
                EmptyView()
            case .apple:
                if let reason = AppleJudge.unavailableReason {
                    Hint(reason, warning: true)
                } else {
                    Hint("Apple Intelligence is ready. Everything stays on this Mac.")
                }
            case .localServer:
                FieldRow(title: "Address", text: s.localServerURL, prompt: "http://localhost:11434/v1")
                FieldRow(title: "Model", text: s.localServerModel, prompt: "llama3.2")
                Hint("Any OpenAI-compatible server: Ollama (localhost:11434/v1), LM Studio (localhost:1234/v1) or llama.cpp."
                     + (ChatTopicJudge.isLocal(controller.settings.localServerURL) ? "" : " This address isn't on this Mac, so what you say goes over the network."),
                     warning: !ChatTopicJudge.isLocal(controller.settings.localServerURL))
                testRow
            case .cloud:
                FieldRow(title: "Address", text: s.cloudURL, prompt: "https://openrouter.ai/api/v1")
                FieldRow(title: "Model", text: s.cloudModel, prompt: "google/gemini-3.1-flash-lite")
                Row(title: "API key") {
                    SecureField("Stored in your keychain", text: $apiKey)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 300)
                        .onSubmit(saveKey)
                        // Pasted without pressing Return: keep it when leaving Settings too.
                        .onDisappear { if apiKey != Keychain.read() { saveKey() } }
                }
                Hint("What you say about each point is sent to this service. Pick a fast model without reasoning.", warning: true)
                testRow
            }
        }
        .onChange(of: apiKey) { _, key in
            testResult = nil
            _ = Keychain.save(key)   // kept as typed, so closing the window or quitting can't lose it
        }
    }

    private var testRow: some View {
        HStack(spacing: 10) {
            Button(testing ? "Testing…" : "Test the judge") { test() }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(testing)
            if let testResult {
                Text(testResult).font(.system(size: 12)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var privacy: some View {
        SettingsSection(title: "Privacy") {
            Toggle("Hide the prompter from screen recordings", isOn: s.hideFromRecordings).toggleStyle(SwitchStyle())
            Hint("Keeps it out of screenshots, QuickTime, and recording and screen-sharing apps that honour macOS window privacy. "
                 + "A camera pointed at the screen, or a capture card, still sees it."
                 + (controller.settings.shortcut(.toggleHidden).map { " \($0.label) switches it while recording." } ?? ""))
            Toggle("Click-through (the mouse passes through the prompter)", isOn: s.clickThrough).toggleStyle(SwitchStyle())
        }
    }

    private var shortcuts: some View {
        SettingsSection(title: "Shortcuts") {
            ForEach(HotkeyAction.allCases, id: \.self) { action in
                Row(title: action.title) {
                    ShortcutRecorder(controller: controller, action: action)
                }
            }
            if !controller.hotkeyConflicts.isEmpty {
                Hint("Another app already uses: " + controller.hotkeyConflicts.map(\.title).joined(separator: ", ") + ". Pick different keys.", warning: true)
            }
            Hint("Click a shortcut and press new keys (with ⌃, ⌥ or ⌘). ⌫ clears it, ⎋ cancels.")
        }
    }

    private var general: some View {
        SettingsSection(title: "General") {
            Toggle("Open Cue at login", isOn: $loginItem).toggleStyle(SwitchStyle())
                .onChange(of: loginItem) { _, on in
                    guard on != LoginItem.isEnabled else { return }
                    loginMessage = LoginItem.set(on)
                    loginItem = LoginItem.isEnabled
                    if LoginItem.needsApproval { loginMessage = "Approve Cue in System Settings → General → Login Items." }
                }
            if let loginMessage { Hint(loginMessage, warning: true) }
            HStack(spacing: 10) {
                Button("Show log") { NSWorkspace.shared.activateFileViewerSelecting([Paths.logs.appendingPathComponent("cue.log")]) }
                    .buttonStyle(SecondaryButtonStyle())
                Text("Cue \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                    .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
            }
        }
    }

    // MARK: Actions

    private func saveKey() {
        if Keychain.save(apiKey) { controller.judgeKeyChanged() }
    }

    private func test() {
        let settings = controller.settings
        if settings.judge == .cloud { saveKey() }
        testing = true
        testResult = nil
        let question = TopicQuestion(point: "Pricing and plans", previous: "Who it's for", next: "Questions",
                                     transcript: "so how much does it cost it's ten dollars a month or eighty for a whole team")
        Task { @MainActor in
            let started = Date()
            do {
                let judge: TopicJudge
                switch settings.judge {
                case .localServer: judge = try ChatTopicJudge(baseURL: settings.localServerURL, model: settings.localServerModel, apiKey: "")
                case .cloud: judge = try ChatTopicJudge(baseURL: settings.cloudURL, model: settings.cloudModel, apiKey: Keychain.read())
                default: judge = AppleJudge()
                }
                let answer = try await judge.covers(question)
                let seconds = String(format: "%.1f", Date().timeIntervalSince(started))
                switch answer {
                case true?: testResult = "Works: it understood a paraphrase in \(seconds) s."
                case false?: testResult = "It answered, but missed an obvious paraphrase (\(seconds) s). Try another model."
                case nil: testResult = "It answered without a yes or no. Try another model."
                }
            } catch {
                testResult = error.localizedDescription
            }
            testing = false
        }
    }
}

// MARK: Building blocks

private struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.tertiary)
            VStack(alignment: .leading, spacing: 14) { content }
                .font(.system(size: 13))
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline))
        }
    }
}

private struct Row<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            content
        }
    }
}

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: (Double) -> String

    var body: some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 130, alignment: .leading)
            // Rounded in the binding rather than with step:, which would draw a row of tick marks.
            Slider(value: Binding(get: { value }, set: { value = (($0 / step).rounded() * step) }), in: range)
                .tint(Theme.ink)
                .controlSize(.small)
            Text(label(value)).foregroundStyle(Theme.secondary).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }
}

private struct FieldRow: View {
    let title: String
    @Binding var text: String
    let prompt: String

    var body: some View {
        Row(title: title) {
            TextField(prompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 300)
        }
    }
}

private struct Hint: View {
    let text: String
    var warning = false

    init(_ text: String, warning: Bool = false) {
        self.text = text
        self.warning = warning
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(warning ? Theme.warning : Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Click, then press keys. While recording, Cue's own shortcuts are released so they can be re-recorded.
private struct ShortcutRecorder: View {
    @ObservedObject var controller: Controller
    let action: HotkeyAction
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button { recording ? stop() : start() } label: {
                Text(recording ? "Press keys…" : (controller.settings.shortcut(action)?.label ?? "None"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(recording ? Theme.ink : Theme.secondary)
                    .frame(minWidth: 86)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.raised))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(recording ? Theme.secondary : Theme.hairline))
            }
            .buttonStyle(.plain)
            if controller.settings.hotkeys[action] != nil {
                Button { controller.settings.hotkeys[action] = nil } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(GhostButtonStyle())
                    .help("Back to \(action.defaultShortcut.label)")
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private func start() {
        HotKeys.shared.unregisterAll()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }   // escape
            if event.keyCode == 51 || event.keyCode == 117 {   // delete clears
                controller.settings.hotkeys[action] = Shortcut(keyCode: -1, modifiers: 0, label: "")
                stop()
                return nil
            }
            guard let shortcut = HotKeys.shortcut(from: event) else { NSSound.beep(); return nil }
            controller.settings.hotkeys[action] = shortcut == action.defaultShortcut ? nil : shortcut
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        controller.registerHotkeys()
    }
}
