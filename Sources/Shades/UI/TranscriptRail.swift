import AppKit

final class TranscriptRailPreview: QuietView {
    static let cardWidth: CGFloat = Opal.Space.block * 10

    private let words: NSAttributedString

    init(text: String) {
        words = TypeRole.caption.words(text, MessagesInk.text, cut: .byTruncatingTail)
        super.init(frame: .zero)
        wantsLayer = true
        Opal.Lift.menu.raise(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func fitHeight() -> CGFloat {
        let inner = Self.cardWidth - Opal.Space.medium * 2
        let box = words.boundingRect(with: NSSize(width: inner, height: TypeRole.caption.line * 3), options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
        return min(ceil(box.height), TypeRole.caption.line * 3) + Opal.Space.small * 2
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .group, fill: MessagesInk.raised, edge: MessagesInk.line)
        let inner = bounds.insetBy(dx: Opal.Space.medium, dy: Opal.Space.small)
        words.draw(with: inner, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
    }
}

final class TranscriptRailMark: QuietView, FocusUpdating {
    static let hitWidth: CGFloat = Opal.Space.large
    static let hitHeight: CGFloat = Opal.Space.block
    private static let activeWidth: CGFloat = Opal.Space.large
    private static let inactiveWidth: CGFloat = Opal.Space.cozy
    private static let lineHeight: CGFloat = Opal.Space.hair
    private static let inactiveAlpha: CGFloat = 0.4

    private(set) var messageID: String
    private(set) var previewText: String
    var isActive = false { didSet { if isActive != oldValue { needsDisplay = true } } }
    var onJump: (() -> Void)?
    var onPreviewChange: ((Bool) -> Void)?

    private var hovering = false {
        didSet {
            guard hovering != oldValue else { return }
            needsDisplay = true
            onPreviewChange?(hovering || QuietFocus.shows(self))
        }
    }
    private var tracker: NSTrackingArea?
    private var focusRing: QuietFocus.Ring?

    init(messageID: String, previewText: String) {
        self.messageID = messageID
        self.previewText = previewText
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(previewText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(messageID nextID: String, previewText nextText: String) {
        messageID = nextID
        if previewText != nextText {
            previewText = nextText
            setAccessibilityLabel(nextText)
        }
    }

    override var acceptsFirstResponder: Bool { QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { QuietFocus.fullKeyboardAccess() && QuietFocus.isOpen(self) }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        focusChanged()
        onPreviewChange?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        focusChanged()
        onPreviewChange?(hovering)
        return true
    }

    func focusChanged() {
        let shown = QuietFocus.shows(self)
        if shown, focusRing == nil {
            wantsLayer = true
            let ring = QuietFocus.Ring()
            ring.install(on: self)
            focusRing = ring
        }
        focusRing?.update(on: self, rect: bounds, corner: .code, shown: shown)
    }

    override func layout() {
        super.layout()
        guard let focusRing else { return }
        focusRing.update(on: self, rect: bounds, corner: .code, shown: QuietFocus.shows(self), animated: false)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracker == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracker = area
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onJump?()
    }

    override func keyDown(with event: NSEvent) {
        if QuietFocus.isSpace(event) || event.keyCode == 36 || event.keyCode == 76 {
            Motion.byKey { onJump?() }
            return
        }
        super.keyDown(with: event)
    }

    override func accessibilityPerformPress() -> Bool {
        onJump?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let lit = isActive || hovering || QuietFocus.shows(self)
        let width = lit ? Self.activeWidth : Self.inactiveWidth
        let line = NSRect(
            x: 0,
            y: ((bounds.height - Self.lineHeight) / 2).rounded(),
            width: width,
            height: Self.lineHeight
        )
        let color = lit ? MessagesInk.text : MessagesInk.soft.withAlphaComponent(Self.inactiveAlpha)
        color.setFill()
        NSBezierPath(capsule: line).fill()
    }
}

final class TranscriptRail: QuietView {
    static let minimumPaneWidth: CGFloat = Opal.Space.block * 28
    static let maxHeight: CGFloat = Opal.Space.block * 16
    static let maxHeightShare: CGFloat = 0.6

    struct Turn: Equatable {
        let messageID: String
        let text: String
    }

    var onJump: ((String) -> Void)?
    var onPreview: ((TranscriptRailMark?) -> Void)?

    private(set) var turns: [Turn] = []
    private(set) var marks: [TranscriptRailMark] = []
    private(set) var activeID: String?
    private var activeIndex: Int?
    private var indexByID: [String: Int] = [:]
    private var lastViewportHeight: CGFloat = 0
    private var lastTurnsVersion: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(turns next: [Turn], version: Int? = nil, activeID nextActive: String?, viewportHeight: CGFloat) {
        let turnsChanged: Bool
        if let version, let lastTurnsVersion, version == lastTurnsVersion {
            turnsChanged = false
        } else {
            turnsChanged = next != turns
        }
        let heightChanged = viewportHeight != lastViewportHeight
        guard turnsChanged || heightChanged || nextActive != activeID else { return }
        lastTurnsVersion = version
        if turnsChanged {
            turns = next
            indexByID.removeAll(keepingCapacity: true)
            if marks.count > next.count {
                for mark in marks[next.count...] {
                    mark.removeFromSuperview()
                }
                marks.removeLast(marks.count - next.count)
            }
            for (index, turn) in next.enumerated() {
                indexByID[turn.messageID] = index
                if index < marks.count {
                    let mark = marks[index]
                    mark.update(messageID: turn.messageID, previewText: turn.text)
                    mark.isActive = false
                    mark.onJump = { [weak self] in self?.onJump?(turn.messageID) }
                } else {
                    let mark = TranscriptRailMark(messageID: turn.messageID, previewText: turn.text)
                    mark.onJump = { [weak self] in self?.onJump?(turn.messageID) }
                    mark.onPreviewChange = { [weak self, weak mark] shown in
                        guard let self else { return }
                        self.onPreview?(shown ? mark : nil)
                    }
                    addSubview(mark)
                    marks.append(mark)
                }
            }
            activeIndex = nil
        }
        if turnsChanged || heightChanged {
            lastViewportHeight = viewportHeight
            let maxRailHeight = min(floor(viewportHeight * Self.maxHeightShare), Self.maxHeight)
            let count = max(marks.count, 1)
            let slotHeight = min(TranscriptRailMark.hitHeight, max(floor(maxRailHeight / CGFloat(count)), Opal.Space.small))
            let totalHeight = slotHeight * CGFloat(marks.count)
            let nextSize = NSSize(width: TranscriptRailMark.hitWidth, height: totalHeight)
            if frame.size != nextSize { frame.size = nextSize }
            for (index, mark) in marks.enumerated() {
                let target = NSRect(x: 0, y: CGFloat(index) * slotHeight, width: TranscriptRailMark.hitWidth, height: slotHeight)
                if mark.frame != target { mark.frame = target }
            }
        }
        if turnsChanged || activeID != nextActive {
            if let oldIndex = activeIndex, marks.indices.contains(oldIndex) {
                marks[oldIndex].isActive = false
            }
            activeID = nextActive
            if let nextActive, let nextIdx = indexByID[nextActive], marks.indices.contains(nextIdx) {
                marks[nextIdx].isActive = true
                activeIndex = nextIdx
            } else {
                activeIndex = nil
            }
        }
    }
}
