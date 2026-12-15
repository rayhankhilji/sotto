import AppKit
import SottoKit
import SwiftUI

/// The compiled prompt, exactly as returned, in Spline Sans Mono with the added terms highlighted.
///
/// AppKit text (TextKit 1) because the card needs things SwiftUI `Text` can't do: rounded highlight
/// backgrounds that animate from their leading edge, hit-testing a hovered term for its gloss, and the
/// same view turning editable in place (SPEC §1.5, §1.6).
public struct PromptTextView: NSViewRepresentable {
    public struct Hover: Equatable {
        public var term: Int
        /// The term's rect in this view's coordinates (flipped, top-left origin).
        public var rect: CGRect
    }

    let text: String
    let terms: [TermUse]
    let style: SottoTokens.TextStyle
    let maxHeight: CGFloat
    let editable: Bool
    @Binding var draft: String
    /// 0...1 per term: how much of each highlight is drawn (the highlighter pass).
    let highlightProgress: [Double]
    let focusedTerm: Int?
    let onHover: (Hover?) -> Void
    /// Whether more text is below the visible part (drives the well's bottom fade).
    let onMoreBelow: (Bool) -> Void
    /// Where the keyboard-focused term sits, so its gloss can open beside it.
    let onFocusAnchor: (Hover) -> Void

    public init(text: String, terms: [TermUse], style: SottoTokens.TextStyle = SottoTokens.Typography.prompt, maxHeight: CGFloat = 380,
                editable: Bool = false, draft: Binding<String> = .constant(""), highlightProgress: [Double] = [],
                focusedTerm: Int? = nil, onHover: @escaping (Hover?) -> Void = { _ in },
                onMoreBelow: @escaping (Bool) -> Void = { _ in }, onFocusAnchor: @escaping (Hover) -> Void = { _ in }) {
        self.text = text
        self.terms = terms
        self.style = style
        self.maxHeight = maxHeight
        self.editable = editable
        self._draft = draft
        self.highlightProgress = highlightProgress
        self.focusedTerm = focusedTerm
        self.onHover = onHover
        self.onMoreBelow = onMoreBelow
        self.onFocusAnchor = onFocusAnchor
    }

    /// The first occurrence of each term (SPEC: highlight only the first), in prompt order.
    public static func highlights(in text: String, terms: [TermUse]) -> [TermMatch] {
        PromptHighlights.firstOccurrences(in: text, terms: terms)
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let textView = HighlightTextView(frame: .zero, textContainer: container)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.textContainerInset = .zero
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.delegate = context.coordinator
        textView.onHover = { [weak coordinator = context.coordinator] hover in coordinator?.parent.onHover(hover) }
        textView.setAccessibilityLabel("Compiled prompt")

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = textView
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        context.coordinator.textView = textView
        context.coordinator.scrollView = scroll
        update(textView, coordinator: context.coordinator)
        return scroll
    }

    public func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        update(textView, coordinator: context.coordinator)
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let textView = context.coordinator.textView, let layout = textView.layoutManager,
              let container = textView.textContainer else { return nil }
        let width = proposal.width ?? 528
        container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = ceil(layout.usedRect(for: container).height)
        return CGSize(width: width, height: min(max(height, Self.lineHeight(style)), maxHeight))
    }

    static func lineHeight(_ style: SottoTokens.TextStyle) -> CGFloat { CGFloat(style.size * style.lineHeight) }

    static func font(_ style: SottoTokens.TextStyle) -> NSFont {
        let weight: NSFont.Weight = style.weight >= 600 ? .semibold : style.weight >= 500 ? .medium : .regular
        if Theme.monoAvailable, let f = NSFont(name: style.family, size: style.size) { return f }
        return .monospacedSystemFont(ofSize: style.size, weight: weight)
    }

    private func update(_ textView: HighlightTextView, coordinator: Coordinator) {
        let shown = editable ? draft : text
        // Restyle only when the text or terms change; settle frames only move the highlights.
        let key = "\(style.size)|\(terms.map(\.term).joined(separator: "\u{1F}"))|\(shown)"
        if key != coordinator.lastKey {
            coordinator.lastKey = key
            let matches = Self.highlights(in: shown, terms: terms)
            if textView.string != shown {
                let selection = textView.selectedRanges
                textView.textStorage?.setAttributedString(Self.attributed(shown, style: style, matches: matches))
                if editable { textView.selectedRanges = selection }
            } else if let storage = textView.textStorage {
                // Same characters (an edit just landed): recolour, because an edit can break a term.
                storage.beginEditing()
                storage.setAttributes(Self.baseAttributes(style), range: NSRange(location: 0, length: storage.length))
                for m in matches { storage.addAttributes(Self.termAttributes, range: NSRange(m.range, in: shown)) }
                storage.endEditing()
            }
            textView.terms = matches.map { NSRange($0.range, in: shown) }
        }
        textView.typingAttributes = Self.baseAttributes(style)
        textView.isEditable = editable
        textView.isSelectable = true
        textView.insertionPointColor = Theme.C.text.nsColor
        textView.progress = highlightProgress
        if textView.focusedTerm != focusedTerm, let f = focusedTerm {
            Task { @MainActor [weak textView, weak coordinator] in
                if let rect = textView?.anchor(forTerm: f) { coordinator?.parent.onFocusAnchor(Hover(term: f, rect: rect)) }
            }
        }
        textView.focusedTerm = focusedTerm
        textView.needsDisplay = true
        Task { @MainActor [weak coordinator] in coordinator?.reportScroll() }
        if editable, textView.window?.firstResponder !== textView {
            Task { @MainActor [weak textView] in
                guard let textView else { return }
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    static func baseAttributes(_ style: SottoTokens.TextStyle) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        let lineHeight = Self.lineHeight(style)
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        let font = Self.font(style)
        return [
            .font: font,
            .foregroundColor: Theme.C.text.nsColor,
            .kern: style.tracking,
            .paragraphStyle: paragraph,
            // Centre glyphs in the taller line.
            .baselineOffset: (lineHeight - font.ascender + font.descender) / 4,
        ]
    }

    static var termAttributes: [NSAttributedString.Key: Any] { [.foregroundColor: Theme.C.signalText.nsColor] }

    static func attributed(_ text: String, style: SottoTokens.TextStyle, matches: [TermMatch]) -> NSAttributedString {
        let s = NSMutableAttributedString(string: text, attributes: baseAttributes(style))
        for m in matches { s.addAttributes(termAttributes, range: NSRange(m.range, in: text)) }
        return s
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptTextView
        weak var textView: HighlightTextView?
        weak var scrollView: NSScrollView?
        var lastKey = ""
        var moreBelow = false

        init(_ parent: PromptTextView) { self.parent = parent }

        @objc func scrolled(_ note: Notification) { reportScroll() }

        func reportScroll() {
            guard let scrollView, let doc = scrollView.documentView else { return }
            let visible = scrollView.contentView.bounds
            let more = doc.frame.height - visible.maxY > 1
            guard more != moreBelow else { return }
            moreBelow = more
            Task { @MainActor [weak self] in self?.parent.onMoreBelow(more) }
        }

        public func textDidChange(_ notification: Notification) {
            guard parent.editable, let textView else { return }
            parent.draft = textView.string
        }
    }
}

/// Draws each term's highlight as a rounded `signalTint` rect behind the glyphs, scaled from its leading
/// edge by `progress`, plus the 2 pt focus ring on the keyboard-focused term. Reports hovered terms.
public final class HighlightTextView: NSTextView {
    var terms: [NSRange] = []
    var progress: [Double] = []
    var focusedTerm: Int?
    var onHover: ((PromptTextView.Hover?) -> Void)?
    private var hovered: Int?
    private var tracking: NSTrackingArea?

    public override func draw(_ dirtyRect: NSRect) {
        drawHighlights()
        super.draw(dirtyRect)
    }

    /// Highlights go under the glyphs; `drawsBackground` is off, so `super.draw` doesn't paint over them.
    private func drawHighlights() {
        guard let layout = layoutManager, let container = textContainer else { return }
        let tint = Theme.C.signalTint.nsColor
        for (i, range) in terms.enumerated() {
            let p = i < progress.count ? progress[i] : 1
            guard p > 0 else { continue }
            for r in rects(for: range, layout: layout, container: container) {
                var box = r.insetBy(dx: -3, dy: 0)
                box.size.width *= p
                tint.setFill()
                NSBezierPath(roundedRect: box, xRadius: SottoTokens.Radius.xs, yRadius: SottoTokens.Radius.xs).fill()
            }
        }
        if let f = focusedTerm, f < terms.count {
            Theme.C.focus.nsColor.setStroke()
            for r in rects(for: terms[f], layout: layout, container: container) {
                let ring = NSBezierPath(roundedRect: r.insetBy(dx: -5, dy: -2), xRadius: 6, yRadius: 6)
                ring.lineWidth = 2
                ring.stroke()
            }
        }
    }

    /// One rect per line fragment the range covers, in view coordinates.
    func rects(for range: NSRange, layout: NSLayoutManager, container: NSTextContainer) -> [CGRect] {
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var out: [CGRect] = []
        layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                       in: container) { rect, _ in
            out.append(rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y))
        }
        return out
    }

    /// A rect in this view, in the enclosing scroll view's frame with a top-left origin (SwiftUI's space).
    func topLeftRect(_ r: CGRect) -> CGRect {
        guard let scroll = enclosingScrollView else { return r }
        var out = convert(r, to: scroll)
        if !scroll.isFlipped { out.origin.y = scroll.bounds.height - out.maxY }
        return out
    }

    /// The first line rect of term `i`, for anchoring its gloss when it has keyboard focus.
    func anchor(forTerm i: Int) -> CGRect? {
        guard i < terms.count, let layout = layoutManager, let container = textContainer,
              let first = rects(for: terms[i], layout: layout, container: container).first else { return nil }
        scrollToVisible(first.insetBy(dx: 0, dy: -8))
        return topLeftRect(first)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard let layout = layoutManager, let container = textContainer else { return }
        let point = convert(event.locationInWindow, from: nil)
        let hit = terms.indices.first { i in rects(for: terms[i], layout: layout, container: container).contains { $0.insetBy(dx: -3, dy: 0).contains(point) } }
        guard hit != hovered else { return }
        hovered = hit
        if let hit, let first = rects(for: terms[hit], layout: layout, container: container).first {
            onHover?(PromptTextView.Hover(term: hit, rect: topLeftRect(first)))
        } else {
            onHover?(nil)
        }
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hovered != nil {
            hovered = nil
            onHover?(nil)
        }
    }
}
