import AppKit
import ShadesCore

final class UsageChartView: SettingsControl {
    private static let barArea = Opal.Space.section * 3
    private static let detailHeight = TypeRole.body.line + Opal.Space.small
    private static let labelHeight = TypeRole.caption.line + Opal.Space.tight

    private(set) var bars: [UsageReport.Bar] = []
    private var measure: UsageReport.Measure = .cost
    private var span: UsageReport.Span = .week
    private var calendar = Calendar.current
    private(set) var hovered: Int? { didSet { if hovered != oldValue { changed() } } }
    var picked: Int? { didSet { if picked != oldValue { changed() } } }

    var naturalHeight: CGFloat { Self.detailHeight + Self.barArea + Self.labelHeight }

    var shownIndex: Int? { hovered ?? picked ?? bars.lastIndex { $0.isCurrent } }

    var detail: String {
        guard let index = shownIndex, bars.indices.contains(index) else { return "" }
        return UsageWords.barDetail(bars[index], span: span, calendar: calendar)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Usage by day")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ bars: [UsageReport.Bar], measure: UsageReport.Measure, span: UsageReport.Span, calendar: Calendar) {
        let same = bars == self.bars && measure == self.measure && span == self.span
        self.bars = bars
        self.measure = measure
        self.span = span
        self.calendar = calendar
        if let picked, !bars.indices.contains(picked) { self.picked = nil }
        setAccessibilityLabel(span == .weeks ? "Usage by week" : "Usage by day")
        if !same { changed() }
    }

    private func changed() {
        setAccessibilityValue(detail)
        needsDisplay = true
    }

    func slot(_ index: Int) -> NSRect {
        guard !bars.isEmpty else { return .zero }
        let width = bounds.width / CGFloat(bars.count)
        return NSRect(x: width * CGFloat(index), y: Self.detailHeight, width: width, height: Self.barArea + Self.labelHeight)
    }

    private func index(at point: NSPoint) -> Int? {
        bars.indices.first { slot($0).contains(point) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        hovered = index(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hovered = nil
    }

    override func press(at point: NSPoint?) {
        guard let point, let index = index(at: point) else { return }
        picked = picked == index ? nil : index
    }

    override func keyDown(with event: NSEvent) {
        let current = picked ?? shownIndex ?? 0
        switch event.keyCode {
        case 123: picked = max(current - 1, 0)
        case 124: picked = min(current + 1, max(bars.count - 1, 0))
        default: super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        TypeRole.body.words(detail, MessagesInk.text, cut: .byTruncatingTail)
            .draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: TypeRole.body.line))
        let largest = bars.map { $0.totals.value(measure) }.max() ?? 0
        let shown = shownIndex
        let labelEvery = bars.count > 14 ? 7 : 1
        for (index, bar) in bars.enumerated() {
            let slot = slot(index)
            let gap = min(Opal.Space.small, slot.width * 0.3)
            let column = slot.insetBy(dx: gap / 2, dy: 0)
            let floor = Self.detailHeight + Self.barArea
            if bar.isFuture {
                MessagesInk.control.setFill()
                NSRect(x: column.minX, y: floor - Opal.line * 2, width: column.width, height: Opal.line * 2).fill()
            } else {
                let value = bar.totals.value(measure)
                let height = largest > 0 ? max(Self.barArea * CGFloat(value / largest), value > 0 ? Opal.Space.hair : Opal.line * 2) : Opal.line * 2
                let rect = NSRect(x: column.minX, y: floor - height, width: column.width, height: height)
                (index == shown ? MessagesInk.text : bar.isCurrent ? MessagesInk.dim : MessagesInk.faint).setFill()
                NSBezierPath(rect, .code).fill()
            }
            if index % labelEvery == 0 || index == bars.count - 1 {
                TypeRole.caption.words(bar.label, index == shown ? MessagesInk.strong : MessagesInk.soft, align: .center, cut: .byClipping)
                    .draw(in: NSRect(x: slot.minX - slot.width, y: floor + Opal.Space.tight, width: slot.width * 3, height: TypeRole.caption.line))
            }
        }
        if showsFocus { QuietFocus.ring(bounds.insetBy(dx: -Opal.Space.snug, dy: -Opal.Space.hair), .group) }
    }
}

final class UsageLineRow: SettingsControl {
    enum Kind { case model, provider, source }

    static let height = Opal.Space.block + Opal.Space.tight
    static let outset = Opal.Space.small

    let line: UsageReport.Line
    let kind: Kind
    let measure: UsageReport.Measure
    let largest: Double
    var isPicked = false {
        didSet {
            guard isPicked != oldValue else { return }
            setAccessibilityValue(isPicked)
            needsDisplay = true
        }
    }
    var onPress: (() -> Void)?

    init(line: UsageReport.Line, kind: Kind, measure: UsageReport.Measure, largest: Double) {
        self.line = line
        self.kind = kind
        self.measure = measure
        self.largest = largest
        super.init(frame: .zero)
        isArmed = kind != .source
        alphaValue = 1
        setAccessibilityElement(true)
        setAccessibilityRole(kind == .source ? .staticText : .checkBox)
        setAccessibilityLabel("\(line.name), \(value)")
        setAccessibilityValue(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var value: String {
        let totals = line.totals
        switch measure {
        case .tokens:
            return UsageWords.tokens(totals.tokens) + (totals.unpricedTokens > 0 && totals.unpricedTokens < totals.tokens ? " (\(UsageWords.tokens(totals.unpricedTokens)) unpriced)" : "")
        case .cost:
            if totals.pricedUSD <= 0, totals.unpricedTokens > 0 { return "Unpriced · \(UsageWords.tokens(totals.unpricedTokens)) tokens" }
            return UsageWords.money(totals.pricedUSD) + (totals.unpricedTokens > 0 ? " + \(UsageWords.tokens(totals.unpricedTokens)) unpriced" : "")
        }
    }

    override var acceptsFirstResponder: Bool { kind != .source && super.acceptsFirstResponder }
    override var canBecomeKeyView: Bool { kind != .source && super.canBecomeKeyView }

    override func press(at point: NSPoint?) { onPress?() }

    override func draw(_ dirtyRect: NSRect) {
        let row = bounds
        if isPicked {
            MessagesInk.tintOpen.setFill()
            NSBezierPath(row, .control).fill()
        } else if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(row, .control).fill()
        }
        let inside = row.insetBy(dx: Self.outset, dy: 0)
        let valueWords = TypeRole.count.words(value, line.totals.pricedUSD <= 0 && measure == .cost ? MessagesInk.warning : MessagesInk.text)
        let valueWidth = min(ceil(valueWords.size().width), inside.width / 2)
        let textY = Opal.Space.tight
        valueWords.draw(in: NSRect(x: inside.maxX - valueWidth, y: textY, width: valueWidth, height: TypeRole.count.line))
        TypeRole.name.words(line.name, isPicked ? MessagesInk.strong : MessagesInk.text, cut: .byTruncatingTail)
            .draw(in: NSRect(x: inside.minX, y: textY - Opal.Space.hair, width: inside.width - valueWidth - Opal.Space.small, height: TypeRole.name.line))
        let share = largest > 0 ? CGFloat(line.totals.value(measure) / largest) : 0
        Opal.meter(in: NSRect(x: inside.minX, y: row.height - Opal.Space.small - 1.5, width: inside.width, height: 3), fraction: share)
        if showsFocus { QuietFocus.rowRing(row, .control) }
    }
}

final class UsageLimitCard: QuietView {
    private static let rowHeight = TypeRole.name.line + Opal.Space.small + TypeRole.caption.line + Opal.Space.medium

    let limits: ProviderLimits
    var now = Date() { didSet { if now != oldValue { needsDisplay = true } } }

    init(limits: ProviderLimits) {
        self.limits = limits
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(accessibilityWords)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var windows: [UsageWindow] { limits.activeWindows(at: now) }

    private var extraLines: [String] {
        var lines = limits.banked.map { UsageWords.banked($0, now: now) }
        if let unavailable = limits.unavailable { lines.append(unavailable) }
        return lines
    }

    private var accessibilityWords: String {
        ([limits.name] + windows.map { "\($0.label): \(UsageWords.windowLine($0, now: now))" } + extraLines).joined(separator: ", ")
    }

    func naturalHeight(width: CGFloat) -> CGFloat {
        let pad = Opal.Space.medium
        return pad + TypeRole.name.line + Opal.Space.medium + CGFloat(windows.count) * Self.rowHeight + CGFloat(extraLines.count) * TypeRole.caption.line + pad
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .card, fill: MessagesInk.raised, edge: MessagesInk.line)
        let pad = Opal.Space.medium
        let inner = bounds.insetBy(dx: pad, dy: pad)
        TypeRole.name.words(limits.name, MessagesInk.strong).draw(in: NSRect(x: inner.minX, y: inner.minY, width: inner.width / 2, height: TypeRole.name.line))
        let checked = TypeRole.caption.words(ClaudeUsage.formatFreshness(checkedAt: limits.checkedAt, now: now), MessagesInk.soft, align: .right)
        checked.draw(in: NSRect(x: inner.midX, y: inner.minY + Opal.Space.hair, width: inner.width / 2, height: TypeRole.caption.line))
        var y = inner.minY + TypeRole.name.line + Opal.Space.medium
        for window in windows {
            let line = UsageWords.windowLine(window, now: now)
            let lineWords = TypeRole.count.words(line, MessagesInk.text, align: .right)
            let lineWidth = min(ceil(lineWords.size().width), inner.width / 2)
            lineWords.draw(in: NSRect(x: inner.maxX - lineWidth, y: y, width: lineWidth, height: TypeRole.count.line))
            TypeRole.body.words(window.label, MessagesInk.text, cut: .byTruncatingTail)
                .draw(in: NSRect(x: inner.minX, y: y, width: inner.width - lineWidth - Opal.Space.small, height: TypeRole.body.line))
            let elapsed = elapsedFraction(window)
            let used = CGFloat(window.usedPercent / 100)
            Opal.meter(in: NSRect(x: inner.minX, y: y + TypeRole.name.line + Opal.Space.hair, width: inner.width, height: Opal.Space.small), fraction: used, over: elapsed.map { used > $0 } ?? (used >= 1), tick: elapsed)
            let pace = UsageWords.pace(window, now: now) ?? window.modelIDs.map { "Only for \($0.joined(separator: ", "))" } ?? ""
            TypeRole.caption.words(pace, MessagesInk.soft, cut: .byTruncatingTail)
                .draw(in: NSRect(x: inner.minX, y: y + TypeRole.name.line + Opal.Space.small, width: inner.width, height: TypeRole.caption.line))
            y += Self.rowHeight
        }
        for extra in extraLines {
            TypeRole.caption.words(extra, MessagesInk.soft, cut: .byTruncatingTail).draw(in: NSRect(x: inner.minX, y: y, width: inner.width, height: TypeRole.caption.line))
            y += TypeRole.caption.line
        }
    }

    private func elapsedFraction(_ window: UsageWindow) -> CGFloat? {
        guard let resetsAt = window.resetsAt, let duration = window.duration, duration > 0 else { return nil }
        let left = resetsAt.timeIntervalSince(now)
        return CGFloat(min(max(1 - left / duration, 0), 1))
    }
}
