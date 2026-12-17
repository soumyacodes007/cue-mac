import AppKit
import CueCore
import SwiftUI
import UniformTypeIdentifiers

enum MainTab: String, CaseIterable {
    case script = "Script", checklist = "Checklist", settings = "Settings"
}

/// Which tab the main window shows; menus can switch it.
final class MainState: ObservableObject {
    static let shared = MainState()
    @Published var tab: MainTab = .script
}

/// The editor window, owned in AppKit so it can be shown again after closing without losing state.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate {
    static let shared = MainWindow()
    private(set) var window: NSWindow?

    func show(tab: MainTab? = nil) {
        if let tab { MainState.shared.tab = tab }
        let window = self.window ?? make()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 620),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Cue"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.nsCanvas
        window.minSize = NSSize(width: 520, height: 460)
        window.contentView = NSHostingView(rootView: MainView(controller: .shared, state: .shared))
        window.delegate = self
        if !window.setFrameUsingName("CueMain") { window.center() }
        window.setFrameAutosaveName("CueMain")
        self.window = window
        return window
    }
}

struct MainView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var state: MainState

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.hairline).frame(height: 1)
            Group {
                switch state.tab {
                case .script:
                    Editor(text: $controller.settings.script, placeholder: Self.scriptPlaceholder) { importFile(into: .script) }
                case .checklist:
                    Editor(text: $controller.settings.checklist, placeholder: Self.checklistPlaceholder) { importFile(into: .checklist) }
                case .settings:
                    SettingsView(controller: controller)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let notice = controller.notice {
                NoticeBar(notice: notice, controller: controller)
            }
            if state.tab != .settings { footer }
        }
        .background(Theme.canvas)
        .foregroundStyle(Theme.ink)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(.container, edges: .top)   // the header shares the title bar with the window buttons
        .onChange(of: state.tab) { _, tab in
            if tab == .script && controller.settings.mode != .script { controller.settings.mode = .script }
            if tab == .checklist && controller.settings.mode != .checklist { controller.settings.mode = .checklist }
        }
    }

    private var header: some View {
        // One row level with the window buttons: the title, then text tabs on the right.
        HStack(spacing: 4) {
            Text("Cue").font(.system(size: 13, weight: .semibold))
            Spacer()
            ForEach(MainTab.allCases, id: \.self) { tab in
                Button { state.tab = tab } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12.5, weight: state.tab == tab ? .semibold : .medium))
                        .foregroundStyle(state.tab == tab ? Theme.ink : Theme.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(state.tab == tab ? Theme.raised : Color.clear))
                        .overlay(Capsule().strokeBorder(state.tab == tab ? Theme.hairline : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(state.tab == tab ? .isSelected : [])
            }
        }
        .padding(.leading, 80)
        .padding(.trailing, 14)
        .frame(height: 30)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Import…") { importFile(into: state.tab == .checklist ? .checklist : .script) }
                .buttonStyle(GhostButtonStyle())
            Text(summary).font(.system(size: 12)).foregroundStyle(Theme.tertiary).monospacedDigit()
            Spacer()
            if !controller.isPresenting, let key = controller.startPauseLabel {
                // So the shortcut is found before the presentation, not during it.
                Text("\(key) from any app")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
                    .help("\(key) starts and pauses Cue from any app, even while you share your screen.")
            }
            if controller.isPresenting {
                // While getting ready (the first run downloads the speech model) show that, not "0% read".
                Text(controller.state == .preparing ? controller.preparingText : controller.progressText)
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary).monospacedDigit()
                Button("Stop") { controller.stop() }.buttonStyle(SecondaryButtonStyle())
            }
            Button(primaryTitle) { primary() }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityLabel(primaryTitle)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var tabMode: CueMode { state.tab == .checklist ? .checklist : .script }

    private var primaryTitle: String {
        // Presenting the other mode: the button starts this tab's, so say so.
        if controller.isPresenting && controller.mode != tabMode {
            return tabMode == .checklist ? "Present Checklist" : "Present Script"
        }
        switch controller.state {
        case .stopped: return "Start"
        case .preparing: return "Cancel"
        case .listening: return "Pause"
        case .paused: return "Resume"
        case .finished: return "Start again"
        }
    }

    private func primary() {
        let mode = tabMode
        if controller.isPresenting && controller.mode != mode {
            controller.start(mode)
        } else if controller.state == .stopped || controller.state == .finished {
            controller.start(mode)
        } else {
            controller.primaryAction()
        }
    }

    private var summary: String {
        if state.tab == .checklist {
            let count = ChecklistParser.parse(controller.settings.checklist).count
            return count == 0 ? "" : "\(count) point\(count == 1 ? "" : "s")"
        }
        return Self.scriptSummary(controller.settings.script)
    }

    private static var cachedScript = ""
    private static var cachedSummary = ""

    /// The footer redraws while presenting, so the count is only redone when the script changes.
    private static func scriptSummary(_ script: String) -> String {
        if script != cachedScript {
            cachedScript = script
            cachedSummary = ScriptImporter.summary(words: ScriptSession(script: script).follower.spokenWords)
        }
        return cachedSummary
    }

    private func importFile(into mode: CueMode) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = Importer.types
        panel.message = mode == .script ? "Choose a script: text, Markdown, Word or RTF." : "Choose a list of talking points."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        load(url, into: mode)
    }

    private func load(_ url: URL, into mode: CueMode) {
        do {
            let text = try Importer.read(url)
            if mode == .script { controller.settings.script = text } else { controller.settings.checklist = text }
            Log.info("Imported \(url.pathExtension) file, \(text.count) characters")
        } catch {
            controller.show(Notice(text: "Couldn't read that file: \(error.localizedDescription)", kind: .warning))
        }
    }

    static let scriptPlaceholder = """
    Paste or write your script here.

    Cue listens as you read and keeps the next words under the notch. \
    Put stage directions in [brackets]: they're shown but never need saying.
    """

    static let checklistPlaceholder = """
    One talking point per line, in order.

    Who it's for
    Demo: hide it from screen recordings
    Pricing and plans
    Questions
    """
}

/// Reads scripts: text and Markdown in CueCore, Word and RTF through the system's document readers.
enum Importer {
    static var types: [UTType] {
        var types: [UTType] = [.plainText, .rtf, .rtfd]
        for ext in ["md", "markdown", "docx", "doc", "odt"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        return types
    }

    static func read(_ url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        if ScriptImporter.textExtensions.contains(ext) { return try ScriptImporter.read(url) }
        let document = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        return ScriptImporter.clean(document.string)
    }
}

private struct Editor: View {
    @Binding var text: String
    let placeholder: String
    let importFile: () -> Void
    @State private var dropping = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.system(size: 14))
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            if text.isEmpty {
                Text(placeholder)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.tertiary)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(dropping ? Theme.secondary : Theme.hairline, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    do {
                        text = try Importer.read(url)
                    } catch {
                        Controller.shared.show(Notice(text: "Couldn't read that file: \(error.localizedDescription)", kind: .warning))
                    }
                }
            }
            return true
        }
    }
}

private struct NoticeBar: View {
    let notice: Notice
    let controller: Controller

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: notice.kind == .warning ? "exclamationmark.circle" : "info.circle")
                .foregroundStyle(notice.kind == .warning ? Theme.warning : Theme.secondary)
                .padding(.top, 1)
            Text(notice.text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let fix = notice.fix {
                Button("Open Settings") { controller.open(fix) }.buttonStyle(SecondaryButtonStyle())
            }
            Button { controller.dismissNotice() } label: { Image(systemName: "xmark") }
                .buttonStyle(GhostButtonStyle())
                .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }
}
