import CueCore
import SwiftUI

/// The notch, grown: flush with the top edge, flaring into it with concave corners like the
/// camera housing does, and rounded at the bottom.
struct NotchShape: Shape {
    var shoulder: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(shoulder, radius) }
        set { shoulder = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let s = min(shoulder, rect.width / 4, rect.height / 2)
        let r = min(radius, (rect.width - 2 * s) / 2, rect.height - s)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + s, y: rect.minY + s), control: CGPoint(x: rect.minX + s, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + s, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + s + r, y: rect.maxY), control: CGPoint(x: rect.minX + s, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - s - r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - s, y: rect.maxY - r), control: CGPoint(x: rect.maxX - s, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - s, y: rect.minY + s))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - s, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

struct PrompterView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var model: PrompterModel

    var body: some View {
        let g = model.geometry
        let open = model.open
        let size = open ? g.frame.size : g.collapsed
        let shoulder = PrompterGeometry.shoulder
        ZStack(alignment: .top) {
            if g.attached {
                NotchShape(shoulder: open ? shoulder : PrompterGeometry.collapsedShoulder, radius: open ? 24 : 10)
                    .fill(Color.black)
                    .frame(width: size.width, height: size.height)
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 1))
                    .padding(.horizontal, shoulder)
                    .frame(width: size.width, height: size.height)
            }
            VStack(spacing: 0) {
                StatusRow(controller: controller, notchWidth: g.notchWidth)
                    .frame(height: g.topBand)
                content(shown: open)
                    .padding(.top, 6)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, shoulder)
            .opacity(open ? 1 : 0)
            .offset(y: open ? 0 : -6)
            .animation(open ? .easeOut(duration: 0.22).delay(0.12) : .easeIn(duration: 0.08), value: open)
        }
        .frame(width: g.frame.width, height: g.frame.height, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: open)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func content(shown: Bool) -> some View {
        if let script = controller.script {
            ScriptText(session: script, position: script.position, revision: controller.revision,
                       fontSize: controller.settings.fontSize, lines: controller.settings.lines,
                       highlight: controller.settings.highlightWords, shown: shown)
        } else if let checklist = controller.checklist {
            ChecklistPrompt(session: checklist, revision: controller.revision,
                            fontSize: controller.settings.fontSize, lines: controller.settings.lines,
                            restartKey: controller.settings.shortcut(.restart)?.label,
                            backKey: controller.settings.shortcut(.back)?.label)
        }
    }
}

/// Status beside the notch: listening light on the left; progress, pace and privacy on the right.
private struct StatusRow: View {
    @ObservedObject var controller: Controller
    var notchWidth: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            MicLight(state: controller.state, meter: controller.meter)
            Text(statusText)
                .foregroundStyle(controller.state == .listening ? Theme.secondary : Theme.ink.opacity(0.85))
                .lineLimit(1)
            if let flash = controller.judgeFlash {
                Image(systemName: flash ? "sparkles" : "ellipsis")
                    .foregroundStyle(flash ? Theme.ink : Theme.tertiary)
                    .transition(.opacity)
            }
            Spacer(minLength: notchWidth > 0 ? notchWidth + 24 : 16)
            if controller.state == .finished {
                EmptyView()   // "0:00 left" says nothing at the end
            } else if controller.settings.showPace, !controller.paceText.isEmpty {
                Text(paceText).foregroundStyle(Theme.tertiary).lineLimit(1)
            } else if !controller.progressText.isEmpty {
                Text(controller.progressText).foregroundStyle(Theme.tertiary).lineLimit(1)
            }
            PrivacyLight(hidden: controller.settings.hideFromRecordings, clickThrough: controller.settings.clickThrough,
                         key: controller.settings.shortcut(.toggleHidden)?.label)
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .padding(.horizontal, 16)
        .animation(.easeOut(duration: 0.2), value: controller.judgeFlash)
    }

    /// Beside a real notch each side has room for about 20 characters, so drop the words per minute there.
    private var paceText: String {
        let text = controller.paceText
        guard notchWidth > 0, let dot = text.range(of: " · ") else { return text }
        return String(text[dot.upperBound...])
    }

    private var statusText: String {
        switch controller.state {
        case .preparing: return controller.preparingText
        case .listening: return "Listening"
        case .paused:
            if controller.listenFailed { return "Can't listen · see Cue" }
            if let key = controller.startPauseLabel { return "Paused · \(key) resumes" }
            return "Paused"
        case .finished: return "Done"
        case .stopped: return ""
        }
    }
}

/// A dot that breathes with your voice while listening, a ring while paused.
private struct MicLight: View {
    var state: Controller.State
    @ObservedObject var meter: MeterModel
    private var level: Float { meter.level }

    var body: some View {
        ZStack {
            switch state {
            case .listening:
                Circle().fill(Color.white.opacity(0.18)).scaleEffect(1 + CGFloat(level) * 1.1)
                Circle().fill(Color.white.opacity(0.45 + Double(level) * 0.55))
            case .preparing:
                Circle().strokeBorder(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2]))
            case .finished:
                Circle().fill(Theme.good)
            default:
                Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.2)
            }
        }
        .frame(width: 7, height: 7)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

/// Hollow ring and "Hidden", or a lit dot and "In recordings".
private struct PrivacyLight: View {
    var hidden: Bool
    var clickThrough: Bool
    var key: String?

    var body: some View {
        HStack(spacing: 5) {
            if clickThrough {
                Image(systemName: "cursorarrow.slash").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.tertiary)
            }
            if hidden {
                Circle().strokeBorder(Theme.tertiary, lineWidth: 1.2).frame(width: 7, height: 7)
                Text("Hidden").foregroundStyle(Theme.tertiary)
            } else {
                Circle().fill(Color.white).frame(width: 7, height: 7).shadow(color: .white.opacity(0.8), radius: 3)
                Text("In recordings").foregroundStyle(Theme.ink.opacity(0.85))
            }
        }
        .help(hidden ? "Hidden from screenshots, recordings and screen sharing" + (key.map { " (\($0))" } ?? "")
                     : "Visible in recordings" + (key.map { " (\($0) to hide)" } ?? ""))
    }
}

private struct ScriptText: NSViewRepresentable {
    let session: ScriptSession
    let position: Int
    let revision: Int
    let fontSize: Double
    let lines: Int
    let highlight: Int
    /// AppKit views ignore SwiftUI's opacity on some systems, so the text fades itself too.
    let shown: Bool

    final class Coordinator { var shown: Bool? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ScriptTextView {
        let view = ScriptTextView()
        view.alphaValue = shown ? 1 : 0
        context.coordinator.shown = shown
        return view
    }

    func updateNSView(_ view: ScriptTextView, context: Context) {
        view.update(session: session, position: position, fontSize: CGFloat(fontSize), lines: lines, highlight: highlight)
        let coordinator = context.coordinator
        guard coordinator.shown != shown else { return }
        coordinator.shown = shown
        let shown = self.shown
        // Fade in once the notch has grown enough to hold the text; fade out straight away.
        DispatchQueue.main.asyncAfter(deadline: .now() + (shown ? 0.12 : 0)) { [weak view] in
            MainActor.assumeIsolated {
                guard let view, coordinator.shown == shown else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = shown ? 0.22 : 0.08
                    view.animator().alphaValue = shown ? 1 : 0
                }
            }
        }
    }
}

private struct ChecklistPrompt: View {
    let session: ChecklistSession
    let revision: Int
    let fontSize: Double
    let lines: Int
    let restartKey: String?
    let backKey: String?

    /// How to carry on from the end, with the shortcuts as they are set now.
    private var endHint: String {
        [restartKey.map { "\($0) to start over" }, backKey.map { "\($0) to bring one back" }]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    var body: some View {
        let position = session.position
        let items = session.items
        VStack(alignment: .leading, spacing: CGFloat(fontSize) * 0.28) {
            if position > 0, position <= items.count, lines >= 3 {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: CGFloat(fontSize) * 0.5, weight: .bold))
                    Text(items[position - 1]).lineLimit(1)
                }
                .font(.system(size: CGFloat(fontSize) * 0.58, weight: .medium))
                .foregroundStyle(Theme.tertiary)
            }
            if position < items.count {
                Text(items[position])
                    .font(.system(size: CGFloat(fontSize), weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(max(lines - 1, 1))
                    .fixedSize(horizontal: false, vertical: true)
                if position + 1 < items.count {
                    Text("Next · \(items[position + 1])")
                        .font(.system(size: CGFloat(fontSize) * 0.6, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
            } else {
                Text("All \(items.count) points covered")
                    .font(.system(size: CGFloat(fontSize), weight: .semibold))
                    .foregroundStyle(Color.white)
                Text(endHint)
                    .font(.system(size: CGFloat(fontSize) * 0.55, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .animation(.easeOut(duration: 0.25), value: position)
    }
}
