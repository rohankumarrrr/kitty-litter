import AppKit

enum ChannelMarkdown {
    static let codeHeaderHeight: CGFloat = Opal.Space.row + Opal.Space.large
    static let copyRoom: CGFloat = codeHeaderHeight
    static let largestTable = 400
    private static let deepestIndent = 3

    static let chipFill = MessagesInk.control
    static let chipEdge = MessagesInk.fieldEdge

    static func chipWords(_ state: String?) -> NSColor {
        switch state {
        case "open": return Ink.hex(Opal.good)
        case "merged": return Ink.hex(Opal.lilac)
        case "closed": return Ink.hex(Opal.errorText)
        default: return MessagesInk.text
        }
    }

    static func attributed(
        _ text: String,
        as role: TypeRole = .reply,
        color: NSColor = MessagesInk.text,
        pulls: [String: String] = [:],
        workspaceRoots: [String] = [],
        isServer: Bool = false,
        allowWorkspaceFiles: Bool = false
    ) -> NSAttributedString {
        if Markup.isPlainText(text) {
            let style = role.paragraph()
            style.paragraphSpacing = role.font.pointSize
            return NSAttributedString(string: text, attributes: role.attributes(color, paragraph: style))
        }
        return attributed(
            Markup(text, pulls: pulls, workspaceRoots: workspaceRoots, isServer: isServer, allowWorkspaceFiles: allowWorkspaceFiles),
            as: role,
            color: color
        )
    }

    static func attributed(_ markup: Markup, as role: TypeRole = .reply, color: NSColor = MessagesInk.text) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let em = role.font.pointSize
        let strongColor = color == MessagesInk.text ? MessagesInk.strong : color
        for (index, block) in markup.blocks.enumerated() {
            let style = role.paragraph()
            style.paragraphSpacing = em
            if index > 0, markup.blocks[index - 1].kind == .table { style.paragraphSpacingBefore = em }
            switch block.kind {
            case .paragraph:
                result.append(line(block.spans ?? [], as: role, color: color, style: style))
            case .heading:
                let headingRole: TypeRole
                let beforeFactor: CGFloat
                let afterFactor: CGFloat
                switch block.level {
                case 1:
                    headingRole = .heading1
                    beforeFactor = 1.4
                    afterFactor = 0.5
                case 2:
                    headingRole = .heading2
                    beforeFactor = 1.25
                    afterFactor = 0.45
                default:
                    headingRole = .heading3
                    beforeFactor = 1.1
                    afterFactor = 0.4
                }
                let heading = headingRole.paragraph()
                heading.paragraphSpacing = em * afterFactor
                if index > 0 { heading.paragraphSpacingBefore = em * beforeFactor }
                result.append(line(block.spans ?? [], as: headingRole, color: strongColor, style: heading))
            case .item:
                let marker = block.marker ?? ""
                let markerWidth = marker.hasSuffix(".") ? em * 1.5 : em
                let indent = CGFloat(min((block.depth ?? 1) - 1, deepestIndent)) * em
                style.firstLineHeadIndent = indent
                style.headIndent = indent + markerWidth
                style.tabStops = [NSTextTab(textAlignment: .left, location: indent + markerWidth)]
                let goesOn = index + 1 < markup.blocks.count && markup.blocks[index + 1].kind == .item
                if goesOn { style.paragraphSpacing = em * 0.4 }
                let item = NSMutableAttributedString(string: marker.isEmpty ? "\t" : "\(marker)\t", attributes: role.attributes(color, paragraph: style))
                item.append(line(block.spans ?? [], as: role, color: color, style: style))
                result.append(item)
            case .quote:
                let quote = NSTextBlock(fill: nil, padding: Opal.Space.large)
                quote.setWidth(0, type: .absoluteValueType, for: .padding, edge: .minY)
                quote.setWidth(0, type: .absoluteValueType, for: .padding, edge: .maxY)
                quote.setWidth(0, type: .absoluteValueType, for: .padding, edge: .maxX)
                quote.setWidth(Opal.Space.hair, type: .absoluteValueType, for: .border, edge: .minX)
                quote.setBorderColor(MessagesInk.fieldEdge, for: .minX)
                style.textBlocks = [quote]
                result.append(line(block.spans ?? [], as: role, color: MessagesInk.soft, style: style))
            case .code:
                result.append(code(block.code ?? "", language: block.language, color: color))
            case .table:
                let rows = block.rows ?? []
                if rows.map(\.count).reduce(0, +) > largestTable {
                    let text = rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " | ") }.joined(separator: "\n")
                    result.append(code(text, language: nil, color: color))
                } else {
                    result.append(table(rows, color: color))
                }
            case .rule:
                let rule = NSTextBlock(fill: nil, padding: 0)
                rule.setWidth(Opal.line, type: .absoluteValueType, for: .border, edge: .minY)
                rule.setBorderColor(MessagesInk.line, for: .minY)
                rule.setWidth(Opal.Space.large, type: .absoluteValueType, for: .margin, edge: .minY)
                let thin = TypeRole.caption.paragraph()
                thin.minimumLineHeight = Opal.Space.tight
                thin.maximumLineHeight = Opal.Space.tight
                thin.paragraphSpacing = Opal.Space.large
                thin.textBlocks = [rule]
                result.append(NSAttributedString(string: "\u{200B}\n", attributes: TypeRole.caption.attributes(.clear, paragraph: thin)))
            }
        }
        if result.string.hasSuffix("\n") { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
        return result
    }

    private static func code(_ code: String, language: String?, color: NSColor) -> NSAttributedString {
        let block = NSTextBlock(fill: nil, padding: Opal.Space.large)
        block.setWidth(codeHeaderHeight + Opal.Space.medium, type: .absoluteValueType, for: .padding, edge: .minY)
        block.setWidth(Opal.Space.medium, type: .absoluteValueType, for: .padding, edge: .maxY)
        block.setWidth(Opal.Space.large, type: .absoluteValueType, for: .margin, edge: .maxY)
        let style = TypeRole.code.paragraph()
        style.textBlocks = [block]
        var attributes = TypeRole.code.attributes(color, paragraph: style)
        attributes[.channelCode] = ChannelCode(code, language: language)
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
        let spanColor = span.bold == true && color == MessagesInk.text ? MessagesInk.strong : color
        var attributes = role.attributes(spanColor, paragraph: style, as: run)
        if span.code == true { attributes[.channelChip] = ChannelChip(fill: MessagesInk.control, edge: nil, corner: .code) }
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
                attributes[.foregroundColor] = MessagesInk.link
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attributes[.underlineColor] = MessagesInk.link.withAlphaComponent(0.3)
            }
        } else if let filePath = span.file {
            attributes[.channelFile] = filePath
            attributes[.toolTip] = filePath
            attributes[.cursor] = NSCursor.pointingHand
            attributes[.foregroundColor] = MessagesInk.link
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attributes[.underlineColor] = MessagesInk.link.withAlphaComponent(0.3)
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
        let headerColor = color == MessagesInk.text ? MessagesInk.strong : color
        for (rowIndex, row) in rows.enumerated() {
            let isLast = rowIndex == rows.count - 1
            for (column, cell) in row.enumerated() {
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setWidth(Opal.Space.small, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(Opal.Space.small, type: .absoluteValueType, for: .padding, edge: .maxY)
                block.setWidth(column == 0 ? 0 : Opal.Space.medium, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(Opal.Space.medium, type: .absoluteValueType, for: .padding, edge: .maxX)
                if !isLast {
                    block.setWidth(Opal.line, type: .absoluteValueType, for: .border, edge: .maxY)
                    block.setBorderColor(rowIndex == 0 ? MessagesInk.fieldEdge : MessagesInk.line, for: .maxY)
                }
                let cellRole = rowIndex == 0 ? TypeRole.body.strong.tabular : TypeRole.body.tabular
                let style = cellRole.paragraph()
                style.textBlocks = [block]
                result.append(line(cell, as: cellRole, color: rowIndex == 0 ? headerColor : color, style: style))
            }
        }
        return result
    }
}

extension NSAttributedString.Key {
    static let channelCode = NSAttributedString.Key("ShadesChannelCode")
    static let channelChip = NSAttributedString.Key("ShadesChannelChip")
    static let channelFile = NSAttributedString.Key("ShadesChannelFile")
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
    let language: String?
    init(_ text: String, language: String? = nil) {
        self.text = text
        self.language = language
    }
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

final class ChipLayoutManager: NSLayoutManager {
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
        var drawnCodes: Set<ObjectIdentifier> = []
        storage.enumerateAttribute(.channelCode, in: characters) { value, range, _ in
            guard let code = value as? ChannelCode,
                  let block = (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.first,
                  drawnCodes.insert(ObjectIdentifier(block)).inserted
            else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let box = boundsRect(for: block, glyphRange: glyphs).offsetBy(dx: origin.x, dy: origin.y)
            guard box.height > 0 else { return }
            MessagesInk.raised.setFill()
            NSBezierPath(box, .card).fill()
            MessagesInk.line.setStroke()
            let edge = NSBezierPath(box, .card, inset: Opal.line / 2)
            edge.lineWidth = Opal.line
            edge.stroke()
            MessagesInk.line.setFill()
            NSRect(x: box.minX + Opal.line, y: box.minY + ChannelMarkdown.codeHeaderHeight, width: max(box.width - Opal.line * 2, 0), height: Opal.line).fill()
            if let language = code.language {
                let label = TypeRole.caption.words(language, MessagesInk.soft)
                label.draw(at: NSPoint(x: box.minX + Opal.Space.large, y: box.minY + ((ChannelMarkdown.codeHeaderHeight - TypeRole.caption.line) / 2).rounded()))
            }
        }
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
    var onOpenFile: ((String) -> Void)? {
        didSet { textView?.onOpenFile = onOpenFile }
    }
    var isAtWork = false
    private var origin = NSPoint.zero
    private var fitted: (width: CGFloat, maxLines: Int?)?
    private(set) var height: CGFloat = 0
    private(set) var width: CGFloat = 0
    private var right: CGFloat = 0
    private(set) var isCut = false
    private let hasBlocks: Bool
    private let hasTables: Bool
    private var cutAt: CGFloat = 0

    init(_ text: NSAttributedString) {
        storage = NSTextStorage(attributedString: text)
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        container.lineFragmentPadding = 0
        var hasBlocks = false
        var hasTables = false
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            guard let blocks = (value as? NSParagraphStyle)?.textBlocks, !blocks.isEmpty else { return }
            hasBlocks = true
            if blocks.contains(where: { $0 is NSTextTableBlock }) {
                hasTables = true
                stop.pointee = true
            }
        }
        self.hasBlocks = hasBlocks
        self.hasTables = hasTables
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
        guard let maxLines, let cutPast else {
            layoutManager.ensureLayout(for: container)
            height = ceil(layoutManager.usedRect(for: container).height)
            if hasBlocks {
                right = width
                self.width = width
            } else {
                let bounds = horizontalBounds()
                right = bounds.right
                self.width = bounds.width
            }
            return height
        }
        if !hasTables {
            layoutManager.ensureLayout(for: container)
            let range = layoutManager.glyphRange(for: container)
            var count = 0
            var minX = CGFloat.greatestFiniteMagnitude
            var maxX: CGFloat = 0
            var lastWithWords = -1
            var lastWithWordsMaxY: CGFloat = 0
            var maxYUpToLimit: CGFloat = 0
            let trackBounds = !hasBlocks
            layoutManager.enumerateLineFragments(forGlyphRange: range) { _, used, _, _, _ in
                if count < maxLines {
                    if used.width > 0 {
                        lastWithWords = count
                        lastWithWordsMaxY = max(lastWithWordsMaxY, used.maxY)
                    }
                    maxYUpToLimit = max(maxYUpToLimit, used.maxY)
                }
                if trackBounds {
                    if used.minX < minX { minX = used.minX }
                    if used.maxX > maxX { maxX = used.maxX }
                }
                count += 1
            }
            if count > cutPast {
                let targetLast = lastWithWords >= 0 ? lastWithWords : maxLines - 1
                isCut = true
                cutAt = ceil(lastWithWords >= 0 ? lastWithWordsMaxY : maxYUpToLimit)
                if hasBlocks {
                    height = cutAt
                    right = width
                    self.width = width
                    return height
                }
                container.maximumNumberOfLines = targetLast + 1
                container.lineBreakMode = .byTruncatingTail
                layoutManager.ensureLayout(for: container)
                height = ceil(layoutManager.usedRect(for: container).height)
                let bounds = horizontalBounds()
                right = bounds.right
                self.width = bounds.width
                return height
            }
            height = ceil(layoutManager.usedRect(for: container).height)
            if hasBlocks {
                right = width
                self.width = width
            } else {
                right = ceil(maxX)
                self.width = count == 0 ? 0 : right - floor(minX)
            }
            return height
        }
        let rects = lineRects
        if rects.count > cutPast {
            let lastWithWords = rects.prefix(maxLines).lastIndex { $0.width > 0 } ?? maxLines - 1
            isCut = true
            cutAt = ceil(rects.prefix(lastWithWords + 1).map(\.maxY).max() ?? 0)
            height = cutAt
            right = width
            self.width = width
            return height
        }
        height = ceil(layoutManager.usedRect(for: container).height)
        right = width
        self.width = width
        return height
    }

    var string: String { storage.string }

    var view: ChannelTextView {
        if let textView { return textView }
        let view = ChannelTextView(frame: .zero, textContainer: container)
        view.onOpenFile = onOpenFile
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
        let nextFrame = NSRect(x: origin.x, y: origin.y, width: right, height: height)
        if view.frame != nextFrame { view.frame = nextFrame }
        guard isAtWork else { return }
        let shimmer = shimmer ?? Shimmer(on: view)
        shimmer.isOn = true
        self.shimmer = shimmer
        view.onWindow = { [weak shimmer] in shimmer?.fit() }
    }

    @MainActor
    func hide() {
        textView?.removeFromSuperview()
    }

    func restyle(_ text: NSAttributedString) {
        storage.setAttributedString(text)
        fitted = nil
        textView?.invalidateLinkCache()
        textView?.selectedTextAttributes = Self.selection(on: wordsColor)
    }

    var codeBlocks: [(frame: NSRect, code: String)] {
        guard hasBlocks else { return [] }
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

    private func horizontalBounds() -> (right: CGFloat, width: CGFloat) {
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX: CGFloat = 0
        var any = false
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(for: container)) { _, used, _, _, _ in
            any = true
            if used.minX < minX { minX = used.minX }
            if used.maxX > maxX { maxX = used.maxX }
        }
        let right = ceil(maxX)
        return (right, any ? right - floor(minX) : 0)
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

    var onOpenFile: ((String) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let filePath = file(at: point) {
            onOpenFile?(filePath)
            return
        }
        guard let link = link(at: point) else { return super.mouseDown(with: event) }
        clicked(onLink: link, at: 0)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 49, activateSelectedLinkOrFile() {
            return
        }
        super.keyDown(with: event)
    }

    @discardableResult
    func activateSelectedLinkOrFile() -> Bool {
        guard let textStorage, textStorage.length > 0 else { return false }
        let selected = selectedRange()
        let location = min(selected.location, textStorage.length - 1)
        if let filePath = textStorage.attribute(.channelFile, at: location, effectiveRange: nil) as? String {
            onOpenFile?(filePath)
            return true
        }
        if let link = textStorage.attribute(.link, at: location, effectiveRange: nil) as? URL {
            clicked(onLink: link, at: location)
            return true
        }
        return false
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

    private var hoveredLinkRange: NSRange?
    private var linkTracking: NSTrackingArea?
    private var cachedHasPlainLink: Bool?

    func invalidateLinkCache() {
        cachedHasPlainLink = nil
    }

    private var hasPlainLink: Bool {
        if let cachedHasPlainLink { return cachedHasPlainLink }
        guard let storage = textStorage, storage.length > 0 else {
            cachedHasPlainLink = false
            return false
        }
        var found = false
        let whole = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.link, in: whole) { value, range, stop in
            if value != nil, storage.attribute(.channelChip, at: range.location, effectiveRange: nil) == nil {
                found = true
                stop.pointee = true
            }
        }
        if !found {
            storage.enumerateAttribute(.channelFile, in: whole) { value, _, stop in
                if value != nil {
                    found = true
                    stop.pointee = true
                }
            }
        }
        cachedHasPlainLink = found
        return found
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hasPlainLink else {
            if let linkTracking {
                removeTrackingArea(linkTracking)
                self.linkTracking = nil
            }
            return
        }
        if linkTracking == nil {
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area)
            linkTracking = area
        }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHoveredLink(at: convert(event.locationInWindow, from: nil))
        super.mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        setHoveredLink(nil)
        super.mouseExited(with: event)
    }

    private func updateHoveredLink(at point: NSPoint) {
        guard let layoutManager, let textContainer, let textStorage, layoutManager.numberOfGlyphs > 0 else {
            return setHoveredLink(nil)
        }
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else {
            return setHoveredLink(nil)
        }
        let character = layoutManager.characterIndexForGlyph(at: glyph)
        var effective = NSRange(location: NSNotFound, length: 0)
        if textStorage.attribute(.channelFile, at: character, effectiveRange: &effective) as? String != nil {
            setHoveredLink(effective)
            return
        }
        guard textStorage.attribute(.link, at: character, effectiveRange: &effective) as? URL != nil,
              textStorage.attribute(.channelChip, at: character, effectiveRange: nil) == nil
        else { return setHoveredLink(nil) }
        setHoveredLink(effective)
    }

    private func setHoveredLink(_ range: NSRange?) {
        guard range != hoveredLinkRange else { return }
        if let previous = hoveredLinkRange {
            layoutManager?.removeTemporaryAttribute(.underlineStyle, forCharacterRange: previous)
        }
        hoveredLinkRange = range
        if let range {
            layoutManager?.addTemporaryAttribute(.underlineStyle, value: 0, forCharacterRange: range)
        }
        needsDisplay = true
    }

    func link(at point: NSPoint) -> URL? {
        guard let layoutManager, let textContainer, let textStorage, layoutManager.numberOfGlyphs > 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else { return nil }
        return textStorage.attribute(.link, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL
    }

    func file(at point: NSPoint) -> String? {
        guard let layoutManager, let textContainer, let textStorage, layoutManager.numberOfGlyphs > 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(point) else { return nil }
        return textStorage.attribute(.channelFile, at: layoutManager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? String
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
