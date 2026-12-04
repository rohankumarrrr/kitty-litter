import AppKit
import ShadesContext
import ShadesCore

final class ComposerNoticeView: NSTextField {
    var onDrop: (([Drop]) -> Bool)?

    private(set) var text: String?
    private(set) var isDestructive = false
    private var measuredWidth: CGFloat = 0
    private var measuredSize: TextSize = MessagesInk.textSize
    private var measuredHeight: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        isHidden = true
        registerForDraggedTypes(Drop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func show(_ text: String?, destructive: Bool = false) -> Bool {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = trimmed?.isEmpty == true ? nil : trimmed
        guard next != self.text || destructive != isDestructive else { return false }
        self.text = next
        isDestructive = destructive
        measuredWidth = 0
        isHidden = next == nil
        if let next {
            attributedStringValue = TypeRole.body.words(next, destructive ? MessagesInk.danger : MessagesInk.soft)
            setAccessibilityLabel(next)
        } else {
            stringValue = ""
            setAccessibilityLabel(nil)
        }
        needsDisplay = true
        return true
    }

    func restyle() {
        measuredWidth = 0
        guard let text else { return }
        attributedStringValue = TypeRole.body.words(text, isDestructive ? MessagesInk.danger : MessagesInk.soft)
    }

    func height(for width: CGFloat) -> CGFloat {
        guard let text, width > 0 else { return 0 }
        if measuredWidth == width && measuredSize == MessagesInk.textSize { return measuredHeight }
        let words = TypeRole.body.words(text, isDestructive ? MessagesInk.danger : MessagesInk.soft)
        let measured = words.boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
        measuredWidth = width
        measuredSize = MessagesInk.textSize
        measuredHeight = max(ceil(measured), TypeRole.body.line)
        return measuredHeight
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Drop.all(sender.draggingPasteboard).contains(where: \.isFile) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(Drop.all(sender.draggingPasteboard)) ?? false
    }
}

final class ComposerRefusedFilesView: QuietView {
    var onDismiss: (() -> Void)?
    var onDrop: (([Drop]) -> Bool)?

    private(set) var files: [RefusedFile] = []
    let dismiss = QuietButton("Dismiss refused files", style: .text, size: .iconTiny)

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        dismiss.symbol = "xmark"
        dismiss.iconSizeOverride = .tiny
        dismiss.toolTip = "Dismiss refused files"
        dismiss.onPress = { [weak self] in self?.onDismiss?() }
        addSubview(dismiss)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        registerForDraggedTypes(Drop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ files: [RefusedFile]) {
        guard files != self.files else { return }
        self.files = files
        isHidden = files.isEmpty
        setAccessibilityLabel(files.map { "\($0.name): \($0.reason)" }.joined(separator: ", "))
        needsLayout = true
        needsDisplay = true
    }

    func height(for width: CGFloat) -> CGFloat {
        guard !files.isEmpty, width > 0 else { return 0 }
        let textWidth = max(width - Opal.Space.medium * 2 - dismiss.frame.width - Opal.Space.small, 60)
        let lines = files.reduce(CGFloat(0)) { total, file in
            let text = TypeRole.caption.words("\(file.name): \(file.reason)", MessagesInk.danger)
            let box = text.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height
            return total + max(ceil(box), TypeRole.caption.line)
        }
        let gaps = CGFloat(max(files.count - 1, 0)) * Opal.Space.tight
        return max(Opal.Space.small * 2 + lines + gaps, Opal.Space.small * 2 + dismiss.frame.height)
    }

    override func layout() {
        super.layout()
        dismiss.frame.origin = NSPoint(
            x: bounds.width - Opal.Space.small - dismiss.frame.width,
            y: Opal.Space.small
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !files.isEmpty else { return }
        Opal.dashedSurface(bounds, .group, fill: Ink.hex(Opal.errorSurface), edge: Ink.hex(Opal.error).withAlphaComponent(0.5))
        let textWidth = max(dismiss.frame.minX - Opal.Space.medium - Opal.Space.small, 60)
        var y = Opal.Space.small
        for file in files {
            let text = TypeRole.caption.words("\(file.name): \(file.reason)", MessagesInk.danger)
            let box = max(ceil(text.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height), TypeRole.caption.line)
            text.draw(with: NSRect(x: Opal.Space.medium, y: y, width: textWidth, height: box), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            y += box + Opal.Space.tight
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Drop.all(sender.draggingPasteboard).contains(where: \.isFile) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(Drop.all(sender.draggingPasteboard)) ?? false
    }
}
