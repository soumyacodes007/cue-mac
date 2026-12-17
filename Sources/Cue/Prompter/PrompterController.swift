import AppKit
import CueCore
import SwiftUI

/// The prompter's window: borderless, above the menu bar, on every Space, never taking focus.
final class PrompterPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 140),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = true
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Where the prompter sits on a display, and how big it is.
struct PrompterGeometry: Equatable {
    var frame: CGRect
    /// Height of the band at the top that the notch (or menu bar) covers.
    var topBand: CGFloat
    /// Width of the camera notch, 0 when the display has none.
    var notchWidth: CGFloat
    /// Pinned to the top edge, growing out of the notch, rather than floating.
    var attached: Bool

    /// Room on each side for the notch's concave top corners. The frame always includes it,
    /// so dragging away and back keeps the same horizontal reference.
    static let shoulder: CGFloat = 10
    /// The notch's size when it has none of its own (external displays, Macs without one).
    static let virtualNotch = CGSize(width: 190, height: 32)
    static let lineHeightMultiple: CGFloat = 1.34
    static let peekLines: CGFloat = 0.45
    static let snap = CGSize(width: 40, height: 24)

    @MainActor static func screen(named name: String?) -> NSScreen? {
        if let name, let match = NSScreen.screens.first(where: { $0.localizedName == name }) { return match }
        return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    @MainActor static func make(settings: CueSettings, screen: NSScreen) -> PrompterGeometry {
        let frame = screen.frame
        let hasNotch = screen.safeAreaInsets.top > 0
        var notchWidth: CGFloat = 0
        if hasNotch, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notchWidth = max(0, frame.width - left.width - right.width)
        }
        let menuBar = max(frame.maxY - screen.visibleFrame.maxY, 0)
        let attached = settings.offsetX == nil && settings.offsetY == nil
        let band: CGFloat = attached ? max(hasNotch ? screen.safeAreaInsets.top : menuBar, 26) : 30

        let minWidth = notchWidth > 0 ? notchWidth + 220 : 320
        let width = min(max(CGFloat(settings.panelWidth), minWidth), max(frame.width - 40, minWidth)) + shoulder * 2
        let lineHeight = (CGFloat(settings.fontSize) * lineHeightMultiple).rounded()
        let textHeight = lineHeight * (CGFloat(settings.lines) + peekLines)
        let height = (band + 6 + textHeight + 12).rounded()

        var origin = CGPoint(x: (frame.midX - width / 2).rounded(), y: frame.maxY - height)
        if !attached {
            origin.x += CGFloat(settings.offsetX ?? 0)
            origin.y -= CGFloat(settings.offsetY ?? 0)
            // Keep at least part of it on the display.
            origin.x = min(max(origin.x, frame.minX - width + 80), frame.maxX - 80)
            origin.y = min(max(origin.y, frame.minY), frame.maxY - height)
        }
        return PrompterGeometry(frame: CGRect(origin: origin, size: CGSize(width: width, height: height)),
                                topBand: band, notchWidth: notchWidth, attached: attached)
    }

    /// Concave corner size while tucked in: small, like the real notch's.
    static let collapsedShoulder: CGFloat = 6

    /// The black shape's size when tucked into the notch: its body exactly the real notch (so nothing
    /// peeks out around the camera), or a notch-sized one on displays without.
    var collapsed: CGSize {
        let body = notchWidth > 0 ? notchWidth : Self.virtualNotch.width
        let height = notchWidth > 0 ? topBand : min(Self.virtualNotch.height, topBand)
        return CGSize(width: min(body + Self.collapsedShoulder * 2, frame.width), height: min(height, frame.height))
    }
}

/// What the prompter view draws; published so SwiftUI redraws only when it changes.
final class PrompterModel: ObservableObject {
    @Published var geometry = PrompterGeometry(frame: .zero, topBand: 30, notchWidth: 0, attached: true)
    /// Grown out of the notch (true) or tucked into it (false).
    @Published var open = false
}

/// Shows and hides the prompter, keeps it placed, and handles dragging and the context menu.
@MainActor
final class PrompterController: NSObject, NSWindowDelegate {
    private unowned let controller: Controller
    private(set) var panel: PrompterPanel?
    private let model = PrompterModel()
    private var settleWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var placing = false
    private var scrollCarry: CGFloat = 0
    private(set) var isShown = false

    init(controller: Controller) {
        self.controller = controller
        super.init()
    }

    /// Pinned: starts as the notch and grows out of it. Floating: fades in.
    func appear() {
        let panel = self.panel ?? makePanel()
        layout()
        guard !isShown else { return }
        isShown = true
        hideWork?.cancel()
        let attached = model.geometry.attached
        if attached {
            panel.alphaValue = 1
        } else {
            model.open = true
            panel.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().alphaValue = 1
            }
        }
        panel.orderFrontRegardless()
        if attached {
            // Let the notch-sized shape draw once, then grow.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isShown else { return }
                    self.model.open = true
                }
            }
        }
        ensureHidden()
    }

    /// Pinned: shrinks back into the notch, then goes. Floating: fades out.
    func disappear() {
        guard isShown, panel != nil else { return }
        isShown = false
        let attached = model.geometry.attached
        model.open = false
        // Always act on the current window: ⌃⌥H during the tuck can swap it for a fresh one.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isShown, let panel = self.panel else { return }
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = attached ? 0.12 : 0.15
                    panel.animator().alphaValue = 0
                }, completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, !self.isShown, let panel = self.panel else { return }
                        panel.orderOut(nil)
                    }
                })
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (attached ? 0.36 : 0), execute: work)
    }

    private func makePanel() -> PrompterPanel {
        let panel = PrompterPanel()
        let container = PrompterContainerView(frame: .zero)
        container.controller = self
        let host = PassthroughHostingView(rootView: PrompterView(controller: controller, model: model))
        host.translatesAutoresizingMaskIntoConstraints = false
        host.sizingOptions = []   // the controller sizes the panel, not SwiftUI
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        panel.contentView = container
        panel.delegate = self
        panel.sharingType = CapturePrivacy.sharingType(hidden: controller.settings.hideFromRecordings)
        panel.ignoresMouseEvents = controller.settings.clickThrough
        self.panel = panel
        return panel
    }

    /// Places the panel for the current settings and display.
    func layout() {
        guard let panel, let screen = PrompterGeometry.screen(named: controller.settings.display) else { return }
        let geometry = PrompterGeometry.make(settings: controller.settings, screen: screen)
        if model.geometry != geometry { model.geometry = geometry }
        if panel.frame != geometry.frame {
            placing = true
            panel.setFrame(geometry.frame, display: true)
            placing = false
        }
    }

    func settingsChanged(from old: CueSettings) {
        let s = controller.settings
        if s.fontSize != old.fontSize || s.panelWidth != old.panelWidth || s.lines != old.lines || s.display != old.display
            || s.offsetX != old.offsetX || s.offsetY != old.offsetY {
            layout()
        }
        if s.clickThrough != old.clickThrough { panel?.ignoresMouseEvents = s.clickThrough }
        if s.hideFromRecordings != old.hideFromRecordings, let panel {
            panel.sharingType = CapturePrivacy.sharingType(hidden: s.hideFromRecordings)
            ensureHidden()
        }
    }

    /// macOS 26 can keep a window capturable after hiding it again; a fresh window fixes that.
    private func ensureHidden() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let old = self.panel, self.controller.settings.hideFromRecordings,
                      old.isVisible, CapturePrivacy.isCapturable(old) else { return }
                Log.info("Prompter still capturable after hiding; rebuilding its window")
                let content = old.contentView
                old.contentView = nil
                old.delegate = nil
                let fresh = PrompterPanel()
                fresh.contentView = content
                fresh.delegate = self
                fresh.sharingType = .none
                fresh.ignoresMouseEvents = old.ignoresMouseEvents
                // The old window may be mid-fade: give the new one where that fade was heading.
                fresh.alphaValue = self.isShown ? 1 : old.alphaValue
                fresh.setFrame(old.frame, display: true)
                fresh.orderFrontRegardless()
                old.orderOut(nil)
                self.panel = fresh
            }
        }
    }

    // MARK: Mouse

    func dragStarted(_ event: NSEvent) {
        panel?.performDrag(with: event)
    }

    func scrolled(_ event: NSEvent) {
        if event.phase == .began { scrollCarry = 0 }
        // Trackpads send many small deltas: carry the remainder so slow scrolls still move.
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 14 : 1
        scrollCarry += event.scrollingDeltaY
        let words = Int((scrollCarry / unit).rounded(.towardZero))
        guard words != 0 else { return }
        scrollCarry -= CGFloat(words) * unit
        controller.nudge(-words)
    }

    func windowDidMove(_ notification: Notification) {
        guard !placing, isShown else { return }
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.settle() } }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// After a drag: remember the offset from the top centre, or snap back when close to it.
    private func settle() {
        guard let panel, let screen = panel.screen ?? PrompterGeometry.screen(named: controller.settings.display) else { return }
        var pinned = controller.settings
        pinned.offsetX = nil
        pinned.offsetY = nil
        let home = PrompterGeometry.make(settings: pinned, screen: screen).frame
        let dx = panel.frame.minX - home.minX
        let dy = home.maxY - panel.frame.maxY
        var s = controller.settings
        if abs(dx) < PrompterGeometry.snap.width && abs(dy) < PrompterGeometry.snap.height {
            s.offsetX = nil
            s.offsetY = nil
        } else {
            s.offsetX = Double(dx.rounded())
            s.offsetY = Double(max(dy, 0).rounded())
        }
        if screen.localizedName != controller.settings.display && NSScreen.screens.count > 1 {
            s.display = screen.localizedName
        }
        if s != controller.settings { controller.settings = s } else { layout() }
    }

    func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let state = controller.state
        let primary: String
        switch state {
        case .listening: primary = "Pause"
        case .paused: primary = "Resume"
        case .preparing: primary = "Cancel"
        case .stopped, .finished: primary = "Start again"
        }
        menu.addItem(item(primary) { $0.primaryAction() })
        menu.addItem(item("Restart from the top") { $0.restart() })
        menu.addItem(item(controller.mode == .script ? "Previous sentence" : "Bring back a point") { $0.back() })
        menu.addItem(item(controller.mode == .script ? "Next sentence" : "Tick off this point") { $0.forward() })
        menu.addItem(.separator())
        let hidden = item("Hide from recordings") { $0.toggleHidden() }
        hidden.state = controller.settings.hideFromRecordings ? .on : .off
        menu.addItem(hidden)
        let through = item("Click-through") { $0.toggleClickThrough() }
        through.state = controller.settings.clickThrough ? .on : .off
        menu.addItem(through)
        if !model.geometry.attached {
            menu.addItem(item("Back to the top") { c in
                var s = c.settings
                s.offsetX = nil
                s.offsetY = nil
                c.settings = s
            })
        }
        menu.addItem(.separator())
        menu.addItem(item("Open Cue") { _ in MainWindow.shared.show() })
        menu.addItem(item("Stop") { $0.stop() })
        return menu
    }

    private func item(_ title: String, _ action: @escaping (Controller) -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title) { [weak self] in
            guard let self else { return }
            action(self.controller)
        }
        return item
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}

/// Takes every mouse event for the prompter: drag to move, scroll to nudge, right-click for the menu.
final class PrompterContainerView: NSView {
    weak var controller: PrompterController?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        controller?.dragStarted(event)
    }

    override func scrollWheel(with event: NSEvent) {
        controller?.scrolled(event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        controller?.contextMenu()
    }
}

/// Draws SwiftUI but lets the container below handle the mouse.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
