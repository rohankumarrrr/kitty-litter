import AppKit
import ShadesCore

final class IssueRowView: ChannelRowView {
    private static let gap = Opal.Space.medium
    private static let dot: CGFloat = 8

    var onPress: (() -> Void)?
    private let thread: AgentThread
    private let waitingOn: WaitingOn?
    private let now: () -> Date

    init(thread: AgentThread, waitingOn: WaitingOn? = nil, now: @escaping () -> Date) {
        self.thread = thread
        self.waitingOn = waitingOn
        self.now = now
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    override func accessibilityLabel() -> String? {
        var words = [thread.title]
        words.append(contentsOf: CatWords.details(thread, waitingOn, now: now()).dropFirst())
        if let line { words.append(line) }
        return words.joined(separator: ", ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isPressable: Bool { true }
    override func press() { onPress?() }
    override func fit(width: CGFloat) -> CGFloat { titleHeight + (waitingOn == nil ? 0 : TypeRole.caption.line) }

    private var titleHeight: CGFloat { TypeRole.body.line + Opal.Space.small * 2 }
    private var highlightFrame: NSRect {
        NSRect(x: Self.textLeft - Opal.Space.small, y: Self.edge.height, width: bounds.width - Self.textLeft - Self.margin + Opal.Space.small * 2, height: bounds.height - Self.edge.height * 2)
    }
    private var line: String? { waitingOn.map { CatWords.waitingOn($0, sayingItsWords: true, now: now()) } }

    override func draw(_ dirtyRect: NSRect) {
        let left = Self.textLeft
        if let highlight {
            highlight.setFill()
            NSBezierPath(highlightFrame, .control).fill()
        }
        (thread.dot(waitingOn).map(Ink.hex) ?? MessagesInk.soft).setFill()
        NSBezierPath(ovalIn: NSRect(x: left, y: ((titleHeight - Self.dot) / 2).rounded(), width: Self.dot, height: Self.dot)).fill()

        var edge = bounds.width - Self.margin
        for text in CatWords.details(thread, waitingOn, now: now()) {
            let label = TypeRole.time.words(text, MessagesInk.soft)
            let size = label.size()
            edge -= ceil(size.width)
            label.draw(at: NSPoint(x: edge, y: titleHeight / 2 - size.height / 2))
            edge -= Self.gap
        }

        let words = left + Self.dot + Opal.Space.small
        TypeRole.body.words(thread.title, MessagesInk.text, cut: .byTruncatingTail)
            .draw(in: NSRect(x: words, y: Opal.Space.small, width: max(edge - words, 40), height: TypeRole.body.line))
        if let line {
            TypeRole.time.words(line, waitingOn == .nothing ? MessagesInk.warning : MessagesInk.soft, cut: .byTruncatingTail)
                .draw(in: NSRect(x: words, y: Opal.Space.small + TypeRole.body.line, width: bounds.width - words - Self.margin, height: TypeRole.time.line))
        }
        if showsRing { QuietFocus.ring(highlightFrame, .control) }
    }
}
