import CueCore
import SwiftUI

/// The black shape under the notch: square top corners when pinned to the top edge, round when floating.
struct PrompterShape: Shape {
    var attached: Bool
    var radius: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        if !attached { return Path(roundedRect: rect, cornerRadius: radius, style: .continuous) }
        return UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: radius,
                                      bottomTrailingRadius: radius, topTrailingRadius: 0, style: .continuous)
            .path(in: rect)
    }
}

struct PrompterView: View {
    @ObservedObject var controller: Controller
    @ObservedObject var model: PrompterModel

    var body: some View {
        let g = model.geometry
        let shape = PrompterShape(attached: g.attached)
        ZStack(alignment: .top) {
            shape.fill(Color.black)
            if !g.attached { shape.stroke(Color.white.opacity(0.09), lineWidth: 1) }
            VStack(spacing: 0) {
                StatusRow(controller: controller, notchWidth: g.notchWidth)
                    .frame(height: g.topBand)
                content
                    .padding(.top, 6)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(width: g.frame.width, height: g.frame.height)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        if let script = controller.script {
            ScriptText(session: script, position: script.position, revision: controller.revision,
                       fontSize: controller.settings.fontSize, lines: controller.settings.lines,
                       highlight: controller.settings.highlightWords)
        } else if let checklist = controller.checklist {
            ChecklistPrompt(session: checklist, revision: controller.revision,
                            fontSize: controller.settings.fontSize, lines: controller.settings.lines)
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
            if controller.settings.showPace, !controller.paceText.isEmpty {
                Text(controller.paceText).foregroundStyle(Theme.tertiary).lineLimit(1)
            } else if !controller.progressText.isEmpty {
                Text(controller.progressText).foregroundStyle(Theme.tertiary).lineLimit(1)
            }
            PrivacyLight(hidden: controller.settings.hideFromRecordings, clickThrough: controller.settings.clickThrough)
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .padding(.horizontal, 16)
        .animation(.easeOut(duration: 0.2), value: controller.judgeFlash)
    }

    private var statusText: String {
        switch controller.state {
        case .preparing: return controller.preparingText
        case .listening: return "Listening"
        case .paused: return controller.notice?.kind == .warning ? "Can't listen · see Cue" : "Paused"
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
        .help(hidden ? "Hidden from screenshots, recordings and screen sharing (⌃⌥H)" : "Visible in recordings (⌃⌥H to hide)")
    }
}

private struct ScriptText: NSViewRepresentable {
    let session: ScriptSession
    let position: Int
    let revision: Int
    let fontSize: Double
    let lines: Int
    let highlight: Int

    func makeNSView(context: Context) -> ScriptTextView { ScriptTextView() }

    func updateNSView(_ view: ScriptTextView, context: Context) {
        view.update(session: session, position: position, fontSize: CGFloat(fontSize), lines: lines, highlight: highlight)
    }
}

private struct ChecklistPrompt: View {
    let session: ChecklistSession
    let revision: Int
    let fontSize: Double
    let lines: Int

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
                Text("⌃⌥R to start over · ⌃⌥← to bring one back")
                    .font(.system(size: CGFloat(fontSize) * 0.55, weight: .medium))
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .animation(.easeOut(duration: 0.25), value: position)
    }
}
