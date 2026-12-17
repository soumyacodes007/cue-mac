import AppKit
import CueCore

@main
enum CueMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var presentMenu: NSMenu?
    private let controller = Controller.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One Cue at a time: a second launch brings the first one forward.
        if SelfTest.folder == nil, let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            other.activate()
            NSApp.terminate(nil)
            return
        }
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = makeMainMenu()
        makeStatusItem()
        controller.launched()
        MainState.shared.tab = controller.settings.mode == .checklist ? .checklist : .script
        if let folder = SelfTest.folder {
            SelfTest.run(into: folder)
        } else {
            MainWindow.shared.show()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { MainWindow.shared.show() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.terminating()
    }

    // MARK: Menus

    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let app = NSMenu(title: "Cue")
        app.addItem(withTitle: "About Cue", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(ClosureMenuItem(title: "Settings…", key: ",") { MainWindow.shared.show(tab: .settings) })
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Cue", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Cue", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu(app))

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu(edit))

        let present = NSMenu(title: "Present")
        present.delegate = self
        presentMenu = present
        main.addItem(submenu(present))

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        return main
    }

    private func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "text.bubble", accessibilityDescription: "Cue")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    /// The Present menu and the menu-bar menu are rebuilt each time they open, so they show the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let c = controller
        let primary: String
        switch c.state {
        case .stopped, .finished: primary = "Start"
        case .listening: primary = "Pause"
        case .paused: primary = "Resume"
        case .preparing: primary = "Cancel"
        }
        menu.addItem(ClosureMenuItem(title: primary) { c.primaryAction() })
        let restart = ClosureMenuItem(title: "Restart from the Top") { c.restart() }
        restart.isEnabled = c.isPresenting
        menu.addItem(restart)
        let stop = ClosureMenuItem(title: "Stop") { c.stop() }
        stop.isEnabled = c.isPresenting
        menu.addItem(stop)
        menu.addItem(.separator())
        let hidden = ClosureMenuItem(title: "Hide from Recordings") { c.toggleHidden() }
        hidden.state = c.settings.hideFromRecordings ? .on : .off
        menu.addItem(hidden)
        let through = ClosureMenuItem(title: "Click-Through") { c.toggleClickThrough() }
        through.state = c.settings.clickThrough ? .on : .off
        menu.addItem(through)
        if menu !== presentMenu {
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: "Open Cue…") { MainWindow.shared.show() })
            menu.addItem(ClosureMenuItem(title: "Settings…") { MainWindow.shared.show(tab: .settings) })
            menu.addItem(.separator())
            menu.addItem(ClosureMenuItem(title: "Quit Cue") { NSApp.terminate(nil) })
        }
        menu.autoenablesItems = false
    }
}

extension ClosureMenuItem {
    /// A menu item with a ⌘ key equivalent.
    convenience init(title: String, key: String, handler: @escaping () -> Void) {
        self.init(title: title, handler: handler)
        keyEquivalent = key
    }
}
