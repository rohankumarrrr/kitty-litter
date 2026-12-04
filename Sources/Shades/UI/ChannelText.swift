import AppKit

enum ChannelMarkdown {
    static let copyRoom: CGFloat = 22
    static let largestTable = 400
    private static let deepestIndent = 3

    static let chipFill = Ink.hex(Opal.control)
    static let chipEdge = Ink.hex(Opal.fieldEdge)

    static func chipWords(_ state: String?) -> NSColor {
        switch state {
        case "open": return Ink.hex(Opal.good)
        case "merged": return Ink.hex(Opal.lilac)
        case "closed": return Ink.hex(Opal.errorText)
        default: return MessagesInk.text
        }
    }

    static func attributed(_ text: String, as role: TypeRole = .reply, color: NSColor = MessagesInk.text, pulls: [String: String] = [:]) -> NSAttributedString {
        attributed(Markup(text, pulls: pulls), as: role, color: color)
    }

    static func attributed(_ markup: Markup, as role: TypeRole = .reply, color: NSColor = MessagesInk.text) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let em = role.font.pointSize
        for (index, block) in markup.blocks.enumerated() {
            let style = role.paragraph()
            style.paragraphSpacing = em
            if index > 0, markup.blocks[index - 1].kind == .table { style.paragraphSpacingBefore = em }
            switch block.kind {
            case .paragraph:
                result.append(line(block.spans ?? [], as: role, color: color, style: style))
            case .heading:
                let heading = TypeRole.heading3.paragraph()
                heading.paragraphSpacing = em / 2
                if index > 0 { heading.paragraphSpacingBefore = em / 2 }
                result.append(line(block.spans ?? [], as: .heading3, color: color, style: heading))
            case .item:
                let marker = block.marker ?? ""
                let markerWidth = marker.hasSuffix(".") ? em * 1.5 : em
                let indent = CGFloat(min((block.depth ?? 1) - 1, deepestIndent)) * em
                style.firstLineHeadIndent = indent
                style.headIndent = indent + markerWidth
                style.tabStops = [NSTextTab(textAlignment: .left, location: indent + markerWidth)]
                let goesOn = index + 1 < markup.blocks.count && markup.blocks[index + 1].kind == .item
                if goesOn { style.paragraphSpacing = em / 2 }
                let item = NSMutableAttributedString(string: marker.isEmpty ? "\t" : "\(marker)\t", attributes: role.attributes(color, paragraph: style))
                item.append(line(block.spans ?? [], as: role, color: color, style: style))
                result.append(item)
            case .quote:
                let quote = NSTextBlock(fill: nil, padding: Opal.Space.medium)
                quote.setWidth(0, type: .absoluteValueType, for: .padding, edge: .minY)
                quote.setWidth(0, type: .absoluteValueType, for: .padding, edge: .maxY)
                quote.setWidth(Opal.Space.hair, type: .absoluteValueType, for: .border, edge: .minX)
                quote.setBorderColor(color.withAlphaComponent(0.35), for: .minX)
                style.textBlocks = [quote]
                result.append(line(block.spans ?? [], as: role, color: color, style: style))
            case .code:
                result.append(code(block.code ?? "", color: color))
            case .table:
                let rows = block.rows ?? []
                if rows.map(\.count).reduce(0, +) > largestTable {
                    let text = rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " | ") }.joined(separator: "\n")
                    result.append(code(text, color: color))
                } else {
                    result.append(table(rows, color: color))
                }
            case .rule:
                let rule = NSTextBlock(fill: nil, padding: 0)
                rule.setWidth(Opal.line, type: .absoluteValueType, for: .border, edge: .minY)
                rule.setBorderColor(color.withAlphaComponent(0.25), for: .minY)
                rule.setWidth(Opal.Space.tight, type: .absoluteValueType, for: .margin, edge: .minY)
                let thin = NSMutableParagraphStyle()
                thin.maximumLineHeight = Opal.Space.tight
                thin.paragraphSpacing = em
                thin.textBlocks = [rule]
                result.append(NSAttributedString(string: "\u{200B}\n", attributes: [.font: role.font, .paragraphStyle: thin]))
            }
        }
        if result.string.hasSuffix("\n") { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
        return result
    }

    private static func code(_ code: String, color: NSColor) -> NSAttributedString {
        let block = NSTextBlock(fill: color.withAlphaComponent(0.08), padding: Opal.Space.small)
        block.setWidth(copyRoom, type: .absoluteValueType, for: .padding, edge: .minY)
        let style = TypeRole.code.paragraph()
        style.textBlocks = [block]
        var attributes = TypeRole.code.attributes(color, paragraph: style)
        attributes[.channelCode] = ChannelCode(code)
        return NSAttributedString(string: code + "\n", attributes: attributes)
    }

    private static func line(_ spans: [Markup.Span], as role: TypeRole, color: NSColor, style: NSParagraphStyle) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for span in spans { result.append(attributed(span, as: role, color: color, style: style)) }
        result.append(NSAttributedString(string: "\n", attributes: role.attributes(color, paragraph: style)))
        return result
    }

    private static func attributed(_ span: Markup.Span, as role: TypeRole, color: NSColor, style: NSParagraphStyle) -> NSAttributedString {
        var run = span.bold == true ? role.strong : role
        if span.italic == true { run = run.italic }
        if span.code == true { run = role == .body ? .smallCode : .code }
        if span.pull != nil { run = role == .body ? .label : .name }
        var attributes = role.attributes(color, paragraph: style, as: run)
        if span.code == true { attributes[.channelChip] = ChannelChip(fill: Ink.hex(Opal.control), edge: nil, corner: .code) }
        if span.strike == true { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        var text = span.text
        if let link = span.link {
            attributes[.link] = link
            attributes[.toolTip] = link.absoluteString
            attributes[.cursor] = NSCursor.pointingHand
            if let pull = span.pull {
                text = "\u{00A0}" + ([text] + [pull.state].compactMap { $0 }).joined(separator: " · ").replacingOccurrences(of: " ", with: "\u{00A0}") + "\u{00A0}"
                attributes[.foregroundColor] = chipWords(pull.state)
                attributes[.channelChip] = ChannelChip(fill: chipFill, edge: chipEdge, corner: nil)
            } else {
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
        }
        return NSAttributedString(string: text, attributes: attributes)
    }

    private static func table(_ rows: [[[Markup.Span]]], color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let table = NSTextTable()
        table.numberOfColumns = max(rows.map(\.count).max() ?? 1, 1)
        table.setValue(100, type: .percentageValueType, for: .width)
        table.collapsesBorders = true
        table.hidesEmptyCells = false
        for (rowIndex, row) in rows.enumerated() {
            for (column, cell) in row.enumerated() {
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setWidth(Opal.Space.snug, type: .absoluteValueType, for: .padding)
                block.setWidth(Opal.line, type: .absoluteValueType, for: .border)
                block.setBorderColor(color.withAlphaComponent(0.25))
                if rowIndex == 0 { block.backgroundColor = color.withAlphaComponent(0.06) }
                let style = TypeRole.body.paragraph()
                style.textBlocks = [block]
                result.append(line(cell, as: rowIndex == 0 ? TypeRole.body.strong : .body, color: color, style: style))
            }
        }
        return result
    }
}

extension NSAttributedString.Key {
    static let channelCode = NSAttributedString.Key("ShadesChannelCode")
    static let channelChip = NSAttributedString.Key("ShadesChannelChip")
}

final class ChannelChip: NSObject {
    let fill: NSColor
    let edge: NSColor?
    let corner: Opal.Corner?

    init(fill: NSColor, edge: NSColor?, corner: Opal.Corner?) {
        self.fill = fill
        self.edge = edge
        self.corner = corner
    }

    func draw(in rect: NSRect) {
        fill.setFill()
        shape(rect).fill()
        edge?.setStroke()
        if edge != nil { shape(rect, inset: Opal.line / 2).stroke() }
    }

    private func shape(_ rect: NSRect, inset: CGFloat = 0) -> NSBezierPath {
        corner.map { NSBezierPath(rect, $0, inset: inset) } ?? NSBezierPath(capsule: rect, inset: inset)
    }
}

final class ChannelCode: NSObject {
    let text: String
    init(_ text: String) { self.text = text }
}

private extension NSTextBlock {
    convenience init(fill: NSColor?, padding: CGFloat) {
        self.init()
        setValue(100, type: .percentageValueType, for: .width)
        setWidth(padding, type: .absoluteValueType, for: .padding)
        setWidth(Opal.Space.small, type: .absoluteValueType, for: .margin, edge: .maxY)
        backgroundColor = fill
    }
}

private final class ChipLayoutManager: NSLayoutManager {
    // Outside the repo: AppKit fills a selection with these greys while its window isn't key.
    private static let systemSelection: [NSColor] = [.unemphasizedSelectedContentBackgroundColor, .unemphasizedSelectedTextBackgroundColor]

    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int, forCharacterRange charRange: NSRange, color: NSColor) {
        guard Self.systemSelection.contains(color), let fill = firstTextView?.selectedTextAttributes[.backgroundColor] as? NSColor else {
            return super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: color)
        }
        fill.setFill()
        super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: fill)
        color.setFill()
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        defer { super.drawBackground(forGlyphRange: glyphsToShow, at: origin) }
        guard let storage = textStorage, let container = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.channelChip, in: characters) { value, range, _ in
            guard let chip = value as? ChannelChip, let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let words = ceil(font.ascender - font.descender) + Opal.Space.hair
            let above = location(forGlyphAt: glyphs.location).y - font.ascender - Opal.Space.hair / 2
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                chip.draw(in: NSRect(x: origin.x + rect.minX - Opal.Space.hair, y: origin.y + rect.minY + above, width: rect.width + Opal.Space.hair * 2, height: words))
            }
        }
    }
}

final class ChannelTextBlock {
    private let layoutManager: NSLayoutManager = ChipLayoutManager()
    private let container = NSTextContainer()
    private let storage: NSTextStorage
    private var textView: ChannelTextView?
    private var shimmer: Shimmer?
    var isAtWork = false
    private var origin = NSPoint.zero
    private var fitted: (width: CGFloat, maxLines: Int?)?
    private(set) var height: CGFloat = 0
    private(set) var width: CGFloat = 0
    private var right: CGFloat = 0
    private(set) var isCut = false
    private let hasBlocks: Bool
    private var cutAt: CGFloat = 0

    init(_ text: NSAttributedString) {
        storage = NSTextStorage(attributedString: text)
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        container.lineFragmentPadding = 0
        var hasBlocks = false
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if (value as? NSParagraphStyle)?.textBlocks.isEmpty == false {
                hasBlocks = true
                stop.pointee = true
            }
        }
        self.hasBlocks = hasBlocks
    }

    @discardableResult
    func fit(width: CGFloat, maxLines: Int? = nil) -> CGFloat {
        if let fitted, fitted.width == width, fitted.maxLines == maxLines { return height }
        fitted = (width, maxLines)
        container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        let cutPast = maxLines.map { $0 + $0 / 3 }
        // Outside the repo: TextKit never finishes a layout that stops partway through a code block or table.
        container.maximumNumberOfLines = hasBlocks ? 0 : cutPast.map { $0 + 1 } ?? 0
        container.lineBreakMode = .byWordWrapping
        isCut = false
        let rects = lineRects
        let lines = rects.map(\.width)
        if let maxLines, let cutPast, lines.count > cutPast {
            let lastWithWords = lines.prefix(maxLines).lastIndex { $0 > 0 } ?? maxLines - 1
            if !hasBlocks {
                container.maximumNumberOfLines = lastWithWords + 1
                container.lineBreakMode = .byTruncatingTail
            }
            isCut = true
            cutAt = ceil(rects.prefix(lastWithWords + 1).map(\.maxY).max() ?? 0)
        }
        layoutManager.ensureLayout(for: container)
        height = hasBlocks && isCut ? cutAt : ceil(layoutManager.usedRect(for: container).height)
        let shown = lineRects
        right = hasBlocks ? width : ceil(shown.map(\.maxX).max() ?? 0)
        self.width = hasBlocks ? width : right - floor(shown.map(\.minX).min() ?? 0)
        return height
    }

    var view: ChannelTextView {
        if let textView { return textView }
        let view = ChannelTextView(frame: .zero, textContainer: container)
        view.selectedTextAttributes = Self.selection(on: wordsColor)
        view.clipsToBounds = true
        textView = view
        return view
    }

    @MainActor
    func place(at origin: NSPoint, in superview: NSView) {
        self.origin = origin
        if superview.superview != nil || textView?.superview === superview { show(in: superview) }
    }

    @MainActor
    func show(in superview: NSView) {
        if view.superview !== superview { superview.addSubview(view, positioned: .below, relativeTo: nil) }
        view.frame = NSRect(x: origin.x, y: origin.y, width: right, height: height)
        guard isAtWork else { return }
        let shimmer = shimmer ?? Shimmer(on: view)
        shimmer.isOn = true
        self.shimmer = shimmer
        view.onWindow = { [weak shimmer] in shimmer?.fit() }
    }

    func restyle(_ text: NSAttributedString) {
        storage.setAttributedString(text)
        fitted = nil
        textView?.selectedTextAttributes = Self.selection(on: wordsColor)
    }

    var codeBlocks: [(frame: NSRect, code: String)] {
        var found: [(NSRect, String)] = []
        let shown = layoutManager.characterRange(forGlyphRange: layoutManager.glyphRange(for: container), actualGlyphRange: nil)
        storage.enumerateAttribute(.channelCode, in: shown) { value, range, _ in
            guard let code = value as? ChannelCode,
                  let block = (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.first
            else { return }
            let frame = layoutManager.boundsRect(for: block, glyphRange: layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil))
            if frame.height > 0, frame.minY < height { found.append((frame, code.text)) }
        }
        return found
    }

    private var wordsColor: NSColor? {
        storage.length > 0 ? storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil
    }

    private static func selection(on words: NSColor?) -> [NSAttributedString.Key: Any] {
        MessagesInk.selection(on: words ?? MessagesInk.text)
    }

    private var lineRects: [NSRect] {
        layoutManager.ensureLayout(for: container)
        var rows: [CGFloat: NSRect] = [:]
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(for: container)) { _, used, _, _, _ in
            rows[used.minY] = rows[used.minY].map { $0.union(used) } ?? used
        }
        return rows.values.sorted { $0.minY < $1.minY }
    }
}

final class ChannelTextView: NSTextView {
    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        isEditable = false
        isSelectable = true
        isRichText = false
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        usesFontPanel = false
        importsGraphics = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticTextCompletionEnabled = false
        linkTextAttributes = [:]
    }

    override func mouseDown(with event: NSEvent) {
        guard let link = link(at: convert(event.locationInWindow, from: nil)) else { return super.mouseDown(with: event) }
        clicked(onLink: link, at: 0)
    }

    override func clicked(onLink link: Any, at charIndex: Int) {
        guard let link = link as? URL else { return }
        tryToPerform(#selector(ChannelPane.ask(toOpen:)), with: link)
    }

    // Outside the repo: NSTextView's own menu has Open Link and Open With, which open a link at once.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = superview?.menu(for: event) else {
            let menu = NSMenu()
            menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
            return menu
        }
        if selectedRange().length > 0, let item = menu.item(withTitle: "Copy") {
            item.target = self
            item.action = #selector(copy(_:))
        }
        return menu
    }

    func link(at point: NSPoint) -> URL? {
        guard let layoutManager, let textContainer, let textStorage, layoutManager.numberOfGlyphs > 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else { return nil }
        return textStorage.attribute(.link, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var hearsFrameChanges = false

    // Outside the repo: each time its superview changes, an NSTextView starts hearing frame changes to follow a clip view, every view's when it has no superview, and a message's text sits in no clip view.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        hearsFrameChanges = true
    }

    var onWindow: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if hearsFrameChanges { stopHearingFrameChanges() }
        onWindow?()
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        stopHearingFrameChanges()
    }

    deinit {
        if hearsFrameChanges { NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil) }
    }

    private func stopHearingFrameChanges() {
        NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
        hearsFrameChanges = false
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { true }
    override var canBecomeKeyView: Bool { false }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        super.rightMouseDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        setSelectedRange(NSRange(location: 0, length: 0))
        return super.resignFirstResponder()
    }
}
