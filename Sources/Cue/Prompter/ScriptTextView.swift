import AppKit
import CueCore

/// Draws the script with TextKit and scrolls it smoothly so the next words to say stay near the top.
/// Read words dim, the next few are bright, cues are italic; only colours change as you speak, so
/// following along never re-lays out the text.
final class ScriptTextView: NSView {
    private let storage = NSTextStorage()
    private let layoutManager = NSLayoutManager()
    private let container = NSTextContainer()

    private weak var session: ScriptSession?
    private var ranges: [NSRange] = []
    private var tokens: [ScriptToken] = []
    private var position = 0
    private var fontSize: CGFloat = 0
    private var lines = 3
    private var highlight = 6
    private var builtWidth: CGFloat = -1

    private var scrollY: CGFloat = 0
    private var targetY: CGFloat = 0
    private var link: CADisplayLink?
    private var lastStep: CFTimeInterval = 0

    private static let read = NSColor(white: 1, alpha: 0.32)
    private static let next = NSColor(white: 1, alpha: 1)
    private static let upcoming = NSColor(white: 1, alpha: 0.72)
    private static let cue = NSColor(white: 1, alpha: 0.38)
    private static let cueRead = NSColor(white: 1, alpha: 0.2)

    override init(frame: NSRect) {
        super.init(frame: frame)
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layoutManager.allowsNonContiguousLayout = true
        wantsLayer = true
        layer?.masksToBounds = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var lineHeight: CGFloat { (fontSize * PrompterGeometry.lineHeightMultiple).rounded() }

    func update(session: ScriptSession, position: Int, fontSize: CGFloat, lines: Int, highlight: Int) {
        let newText = session !== self.session || fontSize != self.fontSize
        self.lines = lines
        if newText || highlight != self.highlight {
            self.session = session
            self.fontSize = fontSize
            self.highlight = highlight
            self.position = position
            tokens = session.tokens
            rebuild()
            return
        }
        guard position != self.position else { return }
        let old = self.position
        self.position = position
        recolor(from: min(old, position), to: max(old, position) + highlight + 1)
        scroll(animated: abs(position - old) < 400)
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - builtWidth) > 0.5, !tokens.isEmpty {
            container.size = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
            builtWidth = bounds.width
            scroll(animated: false)
        }
    }

    private func rebuild() {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        paragraph.lineBreakMode = .byWordWrapping
        let natural = font.ascender - font.descender
        let baseline = max((lineHeight - natural) / 2, 0)

        let text = NSMutableAttributedString()
        ranges = []
        ranges.reserveCapacity(tokens.count)
        for token in tokens {
            let start = text.length
            let attributes: [NSAttributedString.Key: Any] = [
                .font: token.isCue ? italic : font,
                .paragraphStyle: paragraph,
                .baselineOffset: baseline,
                .foregroundColor: Self.upcoming,
            ]
            text.append(NSAttributedString(string: token.text, attributes: attributes))
            ranges.append(NSRange(location: start, length: text.length - start))
            let gap = token.breaksAfter > 0 ? "\n" : (token.spaceAfter ? " " : "")
            if !gap.isEmpty { text.append(NSAttributedString(string: gap, attributes: [.font: font, .paragraphStyle: paragraph])) }
        }
        storage.setAttributedString(text)
        recolor(from: 0, to: tokens.count)
        if bounds.width > 0 {
            container.size = NSSize(width: bounds.width, height: .greatestFiniteMagnitude)
            builtWidth = bounds.width
        }
        scroll(animated: false)
    }

    private func color(_ i: Int) -> NSColor {
        let token = tokens[i]
        if i < position { return token.isCue ? Self.cueRead : Self.read }
        if token.isCue { return Self.cue }
        return i < position + highlight ? Self.next : Self.upcoming
    }

    private func recolor(from: Int, to: Int) {
        let lo = max(from, 0), hi = min(to, tokens.count)
        guard lo < hi else { return }
        storage.beginEditing()
        for i in lo..<hi { storage.addAttribute(.foregroundColor, value: color(i), range: ranges[i]) }
        storage.endEditing()
        needsDisplay = true
    }

    /// Scrolls so the line holding the next word sits on the first line, or the second when there's room
    /// to keep the line just read in view.
    private func scroll(animated: Bool) {
        guard !tokens.isEmpty, bounds.width > 0 else { return }
        let index = min(position, tokens.count - 1)
        let glyph = layoutManager.glyphIndexForCharacter(at: ranges[index].location)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let context: CGFloat = lines >= 3 ? 1 : 0
        targetY = max(0, line.minY - context * lineHeight)
        if !animated || abs(targetY - scrollY) > lineHeight * 8 {
            scrollY = targetY
            stopLink()
            needsDisplay = true
        } else if abs(targetY - scrollY) > 0.5 {
            startLink()
        }
    }

    private func startLink() {
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        lastStep = 0
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastStep == 0 ? 1.0 / 60 : min(now - lastStep, 0.1)
        lastStep = now
        let factor = CGFloat(1 - exp(-dt * 11))
        scrollY += (targetY - scrollY) * factor
        if abs(targetY - scrollY) < 0.4 {
            scrollY = targetY
            stopLink()
        }
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopLink() }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !tokens.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        // Never paint outside the text area: the prompter's rounded corners are right below it.
        NSBezierPath(rect: bounds).addClip()

        let visible = NSRect(x: 0, y: scrollY, width: bounds.width, height: bounds.height)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: NSPoint(x: 0, y: -scrollY))

        // Fade the peeking line at the bottom, and the top edge once text has scrolled under it.
        let fade = min(lineHeight * 0.7, bounds.height / 3)
        fadeRect(NSRect(x: 0, y: bounds.height - fade, width: bounds.width, height: fade), opaqueAtTop: false)
        if scrollY > 1 {
            fadeRect(NSRect(x: 0, y: 0, width: bounds.width, height: lineHeight * 0.35), opaqueAtTop: true)
        }
    }

    /// Black fading to clear inside `rect` only (this view is flipped: small y is the top).
    private func fadeRect(_ rect: NSRect, opaqueAtTop: Bool) {
        guard let gradient = NSGradient(starting: NSColor.black.withAlphaComponent(0), ending: .black) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        let clearEdge = NSPoint(x: rect.minX, y: opaqueAtTop ? rect.maxY : rect.minY)
        let blackEdge = NSPoint(x: rect.minX, y: opaqueAtTop ? rect.minY : rect.maxY)
        gradient.draw(from: clearEdge, to: blackEdge, options: [])
        NSGraphicsContext.restoreGraphicsState()
    }
}
