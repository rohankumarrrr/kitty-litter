import AppKit
import ShadesContext

struct QueuedMessage: Equatable, Identifiable {
    let id: String
    let text: String
    let attachments: [Drop]
    let target: MessageTarget
    let alsoSent: Bool
    var isUpNext: Bool = false

    var summary: String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        if !line.isEmpty { return line }
        if attachments.count == 1 { return attachments[0].name }
        return "\(attachments.count) files"
    }
}

final class ComposerQueueView: QuietView {
    var onSendNow: ((String) -> Void)?
    var onRemove: ((String) -> Void)?
    var onDrop: (([Drop]) -> Bool)?

    private(set) var items: [QueuedMessage] = []
    private(set) var rows: [ComposerQueueRow] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        registerForDraggedTypes(Drop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ items: [QueuedMessage]) {
        guard items != self.items else { return }
        self.items = items
        rows.forEach { $0.removeFromSuperview() }
        rows = items.map { item in
            let row = ComposerQueueRow(item: item)
            row.onSendNow = { [weak self] in self?.onSendNow?(item.id) }
            row.onRemove = { [weak self] in self?.onRemove?(item.id) }
            addSubview(row)
            return row
        }
        isHidden = items.isEmpty
        needsLayout = true
    }

    func height(for width: CGFloat) -> CGFloat {
        guard !rows.isEmpty, width > 0 else { return 0 }
        let total = rows.reduce(CGFloat(0)) { $0 + $1.height(for: width) }
        return total + CGFloat(max(rows.count - 1, 0)) * Opal.Space.small
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for row in rows {
            let rowHeight = row.height(for: bounds.width)
            row.frame = NSRect(x: 0, y: y, width: bounds.width, height: rowHeight)
            y += rowHeight + Opal.Space.small
        }
    }

    static func joined(_ items: [QueuedMessage]) -> (text: String, attachments: [Drop], alsoSent: Bool) {
        let text = items.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        var files: [Drop] = []
        for drop in items.flatMap(\.attachments) where files.count < ComposerAttachmentStrip.maxCount && !files.contains(drop) {
            files.append(drop)
        }
        return (text, files, items.contains(where: \.alsoSent))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Drop.all(sender.draggingPasteboard).contains(where: \.isFile) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(Drop.all(sender.draggingPasteboard)) ?? false
    }
}

final class ComposerQueueRow: QuietView {
    var onSendNow: (() -> Void)?
    var onRemove: (() -> Void)?

    let item: QueuedMessage
    let sendNow: QuietButton
    let remove: QuietButton
    private let bubble = ComposerQueueBubble()

    init(item: QueuedMessage) {
        self.item = item
        sendNow = QuietButton("Send now", style: .text, size: .tiny)
        remove = QuietButton("Remove", style: .text, size: .tiny)
        super.init(frame: .zero)
        bubble.text = Self.displayText(for: item)
        bubble.alphaValue = 0.6
        addSubview(bubble)

        sendNow.setAccessibilityLabel("Send now: \(item.summary)")
        sendNow.onPress = { [weak self] in self?.onSendNow?() }
        addSubview(sendNow)

        remove.setAccessibilityLabel("Remove: \(item.summary)")
        remove.onPress = { [weak self] in self?.onRemove?() }
        addSubview(remove)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func displayText(for item: QueuedMessage) -> String {
        var parts: [String] = []
        if !item.text.isEmpty { parts.append(item.text) }
        if !item.attachments.isEmpty {
            let count = item.attachments.count
            parts.append(count == 1 ? item.attachments[0].name : "\(count) files")
        }
        return parts.joined(separator: "\n")
    }

    private func bubbleSize(for width: CGFloat) -> NSSize {
        let maxBubble = max(width * 0.8, 120)
        return bubble.size(maxWidth: maxBubble)
    }

    func height(for width: CGFloat) -> CGFloat {
        bubbleSize(for: width).height + Opal.Space.tight + max(sendNow.frame.height, TypeRole.caption.line)
    }

    override func layout() {
        super.layout()
        let size = bubbleSize(for: bounds.width)
        bubble.frame = NSRect(x: bounds.width - size.width, y: 0, width: size.width, height: size.height)
        let actionsY = bubble.frame.maxY + Opal.Space.tight
        remove.frame.origin = NSPoint(x: bounds.width - remove.frame.width, y: actionsY)
        sendNow.frame.origin = NSPoint(x: remove.frame.minX - Opal.Space.small - sendNow.frame.width, y: actionsY)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let statusText = item.isUpNext ? "Up next" : "Queued"
        let status = TypeRole.caption.words(statusText, MessagesInk.soft)
        let dot = TypeRole.caption.words("·", MessagesInk.soft)
        let statusSize = status.size()
        let dotSize = dot.size()
        let y = sendNow.frame.midY - statusSize.height / 2
        let statusX = sendNow.frame.minX - Opal.Space.small - dotSize.width - Opal.Space.tight - statusSize.width
        status.draw(at: NSPoint(x: max(statusX, 0), y: y))
        dot.draw(at: NSPoint(x: sendNow.frame.minX - Opal.Space.tight - dotSize.width, y: y))
        dot.draw(at: NSPoint(x: remove.frame.minX - Opal.Space.tight - dotSize.width, y: y))
    }
}

private final class ComposerQueueBubble: QuietView {
    var text = "" { didSet { needsDisplay = true } }

    func size(maxWidth: CGFloat) -> NSSize {
        let words = TypeRole.said.words(text, MessagesInk.text)
        let innerWidth = max(maxWidth - Opal.Space.medium * 2, 40)
        let rect = words.boundingRect(with: NSSize(width: innerWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
        return NSSize(
            width: min(maxWidth, ceil(rect.width) + Opal.Space.medium * 2),
            height: max(ceil(rect.height), TypeRole.said.line) + Opal.Space.small * 2
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        Opal.surface(bounds, .card, fill: Ink.hex(Opal.selected))
        let words = TypeRole.said.words(text, MessagesInk.text)
        let inset = bounds.insetBy(dx: Opal.Space.medium, dy: Opal.Space.small)
        words.draw(with: inset, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
