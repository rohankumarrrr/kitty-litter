import AppKit
import ShadesCore

final class PageDocumentView: QuietView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
}

final class PageShell: QuietView {
    static let maxContentWidth: CGFloat = 736
    static let topPadding = Opal.Space.section
    static let bottomPadding = Opal.Space.section + Opal.Space.large
    static let sectionGap = Opal.Space.section

    let scroll = QuietScrollView()
    let document = PageDocumentView()

    static func column(in width: CGFloat) -> NSRect {
        let side = Opal.Space.large
        let scaledMax = ceil(maxContentWidth * ChannelComposer.textScale)
        let columnWidth = min(max(width - side * 2, 0), scaledMax)
        let x = max(((width - columnWidth) / 2).rounded(), side)
        return NSRect(x: x, y: 0, width: columnWidth, height: 0)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.documentView = document
        addSubview(scroll)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func layout() {
        super.layout()
        if scroll.frame != bounds { scroll.frame = bounds }
    }
}

class SidebarPageView: QuietView {
    static let topBarHeight = Opal.Space.section

    var onShowSidebar: (() -> Void)?
    var showsSidebarButton = false {
        didSet {
            guard showsSidebarButton != oldValue else { return }
            sidebarButton.isHidden = !showsSidebarButton
            needsLayout = true
        }
    }

    let sidebarButton = QuietButton.sidebar()
    let shell = PageShell()
    let columnView = PageDocumentView()

    var dragsWindowOnTopBar: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        sidebarButton.onPress = { [weak self] in self?.onShowSidebar?() }
        addSubview(shell)
        addSubview(sidebarButton)
        shell.document.addSubview(columnView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard dragsWindowOnTopBar else {
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if point.y < Self.topBarHeight {
            window?.performDrag(with: event)
        }
    }

    func layoutChrome() {
        if shell.frame != bounds { shell.frame = bounds }
        if showsSidebarButton {
            let origin = NSPoint(
                x: Opal.Space.large,
                y: ((Self.topBarHeight - sidebarButton.frame.height) / 2).rounded()
            )
            if sidebarButton.frame.origin != origin { sidebarButton.frame.origin = origin }
        }
    }

    func layoutChromeBelowTopBar() {
        let barHeight = showsSidebarButton ? Self.topBarHeight : 0
        if showsSidebarButton {
            let origin = NSPoint(
                x: Opal.Space.medium,
                y: ((barHeight - sidebarButton.frame.height) / 2).rounded()
            )
            if sidebarButton.frame.origin != origin { sidebarButton.frame.origin = origin }
        }
        let nextShellFrame = NSRect(x: 0, y: barHeight, width: bounds.width, height: max(bounds.height - barHeight, 0))
        if shell.frame != nextShellFrame { shell.frame = nextShellFrame }
    }

    override func layout() {
        super.layout()
        layoutChrome()
    }
}

class ContextMenuRow: SettingsControl {
    weak var menuHost: NSView?

    var contextMenuEntries: [OpalMenu.Entry] { [] }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let actions = contextMenuEntries.compactMap { entry -> NSAccessibilityCustomAction? in
            guard case .action(let action) = entry else { return nil }
            return NSAccessibilityCustomAction(name: action.title) {
                action.run?()
                return true
            }
        }
        return actions.isEmpty ? nil : actions
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let host = menuHost ?? window?.contentView else { return }
        let point = host.convert(event.locationInWindow, from: nil)
        openContextMenu(at: point, in: host)
    }

    @discardableResult
    func openContextMenu(at point: NSPoint, in host: NSView) -> OpalMenuView {
        let menu = OpalMenuView(contextMenuEntries, density: .context)
        menu.present(at: point, in: host)
        return menu
    }
}

class ThreadActionRow: ContextMenuRow {
    var onOpen: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onMarkRead: (() -> Void)?
    var onMarkUnread: (() -> Void)?
    var onMarkAllRead: (() -> Void)?
    var onOpenInT3: (() -> Void)?

    var threadActionState: (isPinned: Bool, isUnread: Bool, anyUnread: Bool, canOpenInT3: Bool) {
        (false, false, false, false)
    }

    var requiresActionCallbacks: Bool { false }

    override func press(at point: NSPoint?) { onOpen?() }

    override var contextMenuEntries: [OpalMenu.Entry] {
        let state = threadActionState
        var entries: [OpalMenu.Entry] = []
        if !requiresActionCallbacks || onTogglePin != nil {
            entries.append(.action(.init(
                title: state.isPinned ? "Unpin" : "Pin",
                symbol: state.isPinned ? "pin.slash" : "pin",
                run: { [weak self] in self?.onTogglePin?() }
            )))
        }
        if state.isUnread, !requiresActionCallbacks || onMarkRead != nil {
            entries.append(.action(.init(
                title: CatWords.markRead,
                symbol: "checkmark.circle",
                run: { [weak self] in self?.onMarkRead?() }
            )))
        } else if !state.isUnread, !requiresActionCallbacks || onMarkUnread != nil {
            entries.append(.action(.init(
                title: CatWords.markUnread,
                symbol: "circle.fill",
                run: { [weak self] in self?.onMarkUnread?() }
            )))
        }
        if state.anyUnread, !requiresActionCallbacks || onMarkAllRead != nil {
            entries.append(.action(.init(
                title: CatWords.markAllRead,
                symbol: "checkmark.circle.badge.xmark",
                run: { [weak self] in self?.onMarkAllRead?() }
            )))
        }
        if state.canOpenInT3, !requiresActionCallbacks || onOpenInT3 != nil {
            if !entries.isEmpty { entries.append(.separator) }
            entries.append(.action(.init(
                title: CatWords.openInT3,
                symbol: "arrow.up.forward.app",
                run: { [weak self] in self?.onOpenInT3?() }
            )))
        }
        return entries
    }
}

final class PageSectionHeader: QuietView {
    let title: String
    let count: Int?
    let actionButton: QuietButton?

    init(title: String, count: Int? = nil, action: QuietButton? = nil) {
        self.title = title
        self.count = count
        self.actionButton = action
        super.init(frame: .zero)
        if let action { addSubview(action) }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        let label = count.map { "\(title), \($0)" } ?? title
        setAccessibilityLabel(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var naturalHeight: CGFloat {
        max(TypeRole.name.line, actionButton?.frame.height ?? 0) + Opal.Space.small
    }

    override func layout() {
        super.layout()
        if let actionButton {
            actionButton.frame.origin = NSPoint(
                x: bounds.width - actionButton.frame.width,
                y: ((bounds.height - actionButton.frame.height) / 2).rounded()
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let titleWords = TypeRole.name.words(title, MessagesInk.strong, cut: .byTruncatingTail)
        let trailingLimit = actionButton.map { $0.frame.minX - Opal.Space.small } ?? bounds.width
        let titleWidth = min(ceil(titleWords.size().width), max(trailingLimit, 0))
        let y = ((bounds.height - TypeRole.name.line) / 2).rounded()
        titleWords.draw(in: NSRect(x: 0, y: y, width: titleWidth, height: TypeRole.name.line))

        if let count {
            let countWords = TypeRole.count.words(String(count), MessagesInk.soft)
            let countX = titleWidth + Opal.Space.small
            let countWidth = max(trailingLimit - countX, 0)
            if countWidth > 0 {
                countWords.draw(in: NSRect(
                    x: countX,
                    y: ((bounds.height - TypeRole.count.line) / 2).rounded(),
                    width: countWidth,
                    height: TypeRole.count.line
                ))
            }
        }
    }
}

final class PageGroupLabel: QuietView {
    let title: String

    init(_ title: String) {
        self.title = title
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var naturalHeight: CGFloat { TypeRole.label.line + Opal.Space.medium }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let words = TypeRole.label.words(title, MessagesInk.panelLabel)
        words.draw(in: NSRect(
            x: 0,
            y: bounds.height - TypeRole.label.line - Opal.Space.tight,
            width: bounds.width,
            height: TypeRole.label.line
        ))
    }
}

final class PageFlatRow: ThreadActionRow {
    static let horizontalOutset = Opal.Space.small
    private static let minimumHeight = Opal.Space.section
    private static let verticalPadding = Opal.Space.small
    private static let maxPreviewLines: CGFloat = 2

    struct Content: Equatable {
        var id: String
        var title: String
        var preview: String?
        var age: String?
        var statusText: String?
        var statusStyle: OpalBadge.Style = .neutral
        var isUnread: Bool = false
        var isPinned: Bool = false
        var showsDivider: Bool = true
        var canOpenInT3: Bool = false
        var anyUnread: Bool = false
    }

    private(set) var content: Content
    private(set) var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    var drawsQuickly = false { didSet { if drawsQuickly != oldValue { needsDisplay = true } } }

    override var threadActionState: (isPinned: Bool, isUnread: Bool, anyUnread: Bool, canOpenInT3: Bool) {
        (content.isPinned, content.isUnread, content.anyUnread, content.canOpenInT3)
    }

    override var requiresActionCallbacks: Bool { true }

    init(content: Content) {
        self.content = content
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(content next: Content) {
        guard next != content else { return }
        if next.preview != content.preview {
            cachedPreview = nil
            cachedPreviewWords = nil
        }
        content = next
        updateAccessibility()
        needsDisplay = true
    }

    private func updateAccessibility() {
        var parts = [content.title]
        if let status = content.statusText { parts.append(status) }
        if let preview = content.preview, !preview.isEmpty { parts.append(preview) }
        if let age = content.age, !age.isEmpty { parts.append(age) }
        if content.isPinned { parts.append("pinned") }
        if content.isUnread { parts.append(CatWords.unreadLabel) }
        setAccessibilityLabel(parts.joined(separator: ", "))
    }

    override func mouseDown(with event: NSEvent) {
        guard isArmed else { return }
        isPressed = onOpen != nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard isArmed, onOpen != nil else { return }
        isPressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        super.mouseUp(with: event)
    }

    private struct PreviewMeasureKey: Hashable {
        var text: String
        var width: Int
        var textSize: TextSize
        var fontFamily: String?
    }

    private static var sharedPreviewHeights: [PreviewMeasureKey: CGFloat] = [:]
    private static let sharedPreviewHeightLimit = 1024

    private var cachedPreview: (width: CGFloat, textSize: TextSize, fontFamily: String?, height: CGFloat)?
    private var cachedPreviewWords: (textSize: TextSize, fontFamily: String?, words: NSAttributedString)?

    private func previewWords(for text: String) -> NSAttributedString {
        let size = MessagesInk.textSize
        let font = MessagesInk.fontFamily
        if let cached = cachedPreviewWords, cached.textSize == size, cached.fontFamily == font {
            return cached.words
        }
        let words = TypeRole.body.words(text, MessagesInk.soft)
        cachedPreviewWords = (size, font, words)
        return words
    }

    private func previewHeight(for text: String, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let size = MessagesInk.textSize
        let font = MessagesInk.fontFamily
        if let cached = cachedPreview, abs(cached.width - width) < 0.5, cached.textSize == size, cached.fontFamily == font {
            return cached.height
        }
        let key = PreviewMeasureKey(text: text, width: Int(width.rounded()), textSize: size, fontFamily: font)
        if let shared = Self.sharedPreviewHeights[key] {
            cachedPreview = (width, size, font, shared)
            return shared
        }
        let attributed = previewWords(for: text)
        let measured = ceil(attributed.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)
        let height = min(measured, ceil(TypeRole.body.line * Self.maxPreviewLines))
        if Self.sharedPreviewHeights.count >= Self.sharedPreviewHeightLimit {
            Self.sharedPreviewHeights.removeAll(keepingCapacity: true)
        }
        Self.sharedPreviewHeights[key] = height
        cachedPreview = (width, size, font, height)
        return height
    }

    func naturalHeight(columnWidth: CGFloat) -> CGFloat {
        let titleRole: TypeRole = content.isUnread ? .unread : .name
        var height = Self.verticalPadding * 2 + titleRole.line
        if let preview = content.preview, !preview.isEmpty {
            height += Opal.Space.hair + previewHeight(for: preview, width: columnWidth)
        }
        return max(height, Self.minimumHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isPressed {
            MessagesInk.press.setFill()
            NSBezierPath(bounds, .group).fill()
        } else if isHovered {
            MessagesInk.tintHover.setFill()
            NSBezierPath(bounds, .group).fill()
        }

        let inset = Self.horizontalOutset
        var right = bounds.width - inset
        let titleRole: TypeRole = content.isUnread ? .unread : .name
        let textWidth = max(bounds.width - inset * 2, 0)
        let previewText = content.preview.flatMap { $0.isEmpty ? nil : $0 }
        let measuredPreviewHeight: CGFloat
        if let preview = previewText {
            measuredPreviewHeight = drawsQuickly
                ? (cachedPreview?.height ?? TypeRole.body.line)
                : previewHeight(for: preview, width: textWidth)
        } else {
            measuredPreviewHeight = 0
        }
        let titleTop: CGFloat
        if measuredPreviewHeight > 0 {
            let total = titleRole.line + Opal.Space.hair + measuredPreviewHeight
            titleTop = max(((bounds.height - total) / 2).rounded(), Self.verticalPadding)
        } else {
            titleTop = ((bounds.height - titleRole.line) / 2).rounded()
        }
        let metaCenterY = titleTop + titleRole.line / 2

        if let age = content.age, !age.isEmpty {
            let ageWords = TypeRole.time.words(age, MessagesInk.soft)
            let ageWidth = ceil(ageWords.size().width)
            ageWords.draw(in: NSRect(
                x: right - ageWidth,
                y: (metaCenterY - TypeRole.time.line / 2).rounded(),
                width: ageWidth,
                height: TypeRole.time.line
            ))
            right -= ageWidth + Opal.Space.small
        }

        if let status = content.statusText, !status.isEmpty {
            let (fill, ink): (NSColor, NSColor) = switch content.statusStyle {
            case .neutral: (MessagesInk.control, MessagesInk.soft)
            case .warning: (Ink.hex(Opal.warningSurface), MessagesInk.warning)
            case .error: (Ink.hex(Opal.errorSurface), MessagesInk.danger)
            case .outlined: (MessagesInk.paper, MessagesInk.soft)
            }
            let label = TypeRole.label.words(status, ink)
            let badgeWidth = ceil(label.size().width) + Opal.Space.small * 2
            let badgeHeight = OpalBadge.height
            let badgeRect = NSRect(
                x: right - badgeWidth,
                y: (metaCenterY - badgeHeight / 2).rounded(),
                width: badgeWidth,
                height: badgeHeight
            )
            fill.setFill()
            NSBezierPath(capsule: badgeRect).fill()
            if content.statusStyle == .outlined {
                MessagesInk.line.setStroke()
                NSBezierPath(capsule: badgeRect, inset: Opal.line / 2).stroke()
            }
            label.draw(in: NSRect(
                x: badgeRect.minX + Opal.Space.small,
                y: (badgeRect.midY - TypeRole.label.line / 2).rounded(),
                width: badgeRect.width - Opal.Space.small * 2,
                height: TypeRole.label.line
            ))
            right = badgeRect.minX - Opal.Space.small
        }

        if content.isPinned {
            let pinRect = NSRect(
                x: right - Icon.tiny.rawValue,
                y: (metaCenterY - Icon.tiny.rawValue / 2).rounded(),
                width: Icon.tiny.rawValue,
                height: Icon.tiny.rawValue
            )
            Icon.tiny.draw("pin.fill", MessagesInk.soft, in: pinRect)
            right = pinRect.minX - Opal.Space.small
        }

        if content.isUnread {
            let dotRect = NSRect(
                x: right - OpalDot.side,
                y: (metaCenterY - OpalDot.side / 2).rounded(),
                width: OpalDot.side,
                height: OpalDot.side
            )
            OpalDot.Tone.unread.color.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
            right = dotRect.minX - Opal.Space.small
        }

        let titleWords = titleRole.words(content.title, MessagesInk.strong, cut: .byTruncatingTail)
        titleWords.draw(in: NSRect(
            x: inset,
            y: titleTop,
            width: max(right - inset, 0),
            height: titleRole.line
        ))

        if let preview = previewText {
            let previewRect = NSRect(
                x: inset,
                y: titleTop + titleRole.line + Opal.Space.hair,
                width: textWidth,
                height: drawsQuickly ? TypeRole.body.line : measuredPreviewHeight
            )
            if drawsQuickly {
                TypeRole.body.words(preview, MessagesInk.soft, cut: .byTruncatingTail).draw(in: previewRect)
            } else {
                previewWords(for: preview).draw(
                    with: previewRect,
                    options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
                )
            }
        }

        if content.showsDivider && !isHovered && !isPressed {
            MessagesInk.line.setFill()
            NSRect(x: inset, y: bounds.height - Opal.line, width: textWidth, height: Opal.line).fill()
        }

        if showsFocus { QuietFocus.rowRing(bounds, .group) }
    }
}
