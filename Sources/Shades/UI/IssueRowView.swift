import AppKit
import ShadesCore

final class IssueRowView: ChannelRowView {
    private static let gap: CGFloat = 14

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
    override func fit(width: CGFloat) -> CGFloat { titleHeight + (waitingOn == nil ? 0 : MessagesInk.meta + 7) }

    private var titleHeight: CGFloat { MessagesInk.body + 17 }
    private var line: String? { waitingOn.map { CatWords.waitingOn($0, sayingItsWords: true, now: now()) } }

    override func draw(_ dirtyRect: NSRect) {
        let left = Self.textLeft
        if let highlight {
            highlight.setFill()
            NSBezierPath(roundedRect: NSRect(x: left - 8, y: 1, width: bounds.width - left - Self.margin + 16, height: bounds.height - 2), xRadius: Opal.Corner.control, yRadius: Opal.Corner.control).fill()
        }
        (thread.dot(waitingOn).map(Ink.hex) ?? MessagesInk.soft).setFill()
        NSBezierPath(ovalIn: NSRect(x: left, y: (titleHeight / 2 - 4).rounded(), width: 8, height: 8)).fill()

        var edge = bounds.width - Self.margin
        for text in CatWords.details(thread, waitingOn, now: now()) {
            let label = NSAttributedString(string: text, attributes: [.font: MessagesInk.font(ofSize: MessagesInk.meta, tabular: true), .foregroundColor: MessagesInk.soft])
            let size = label.size()
            edge -= ceil(size.width)
            label.draw(at: NSPoint(x: edge, y: titleHeight / 2 - size.height / 2))
            edge -= Self.gap
        }

        let truncating = NSMutableParagraphStyle()
        truncating.lineBreakMode = .byTruncatingTail
        NSAttributedString(string: thread.title, attributes: [
            .font: MessagesInk.font(ofSize: MessagesInk.body),
            .foregroundColor: MessagesInk.text,
            .paragraphStyle: truncating,
        ]).draw(in: NSRect(x: left + 16, y: 6, width: max(edge - left - 16, 40), height: MessagesInk.body + 4))
        if let line {
            NSAttributedString(string: line, attributes: [
                .font: MessagesInk.font(ofSize: MessagesInk.meta, tabular: true),
                .foregroundColor: waitingOn == .nothing ? MessagesInk.warning : MessagesInk.soft,
                .paragraphStyle: truncating,
            ]).draw(in: NSRect(x: left + 16, y: titleHeight - 3, width: bounds.width - left - 16 - Self.margin, height: MessagesInk.meta + 4))
        }
        if showsRing {
            QuietFocus.ring(NSRect(x: left - 8, y: 1, width: bounds.width - left - Self.margin + 16, height: bounds.height - 2), radius: Opal.Corner.control)
        }
    }
}
