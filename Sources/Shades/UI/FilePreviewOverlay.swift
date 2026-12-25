import AppKit
import PDFKit
import ShadesCore

enum FilePreviewRequest: Equatable {
    case workspace(threadID: String, file: WorkspaceFileRef)
    case attachment(threadID: String, file: ChannelFile)
    case remote(url: URL)

    var name: String {
        switch self {
        case .workspace(_, let file): return file.name
        case .attachment(_, let file): return file.name
        case .remote(let url): return RemoteFilePreview.displayName(for: url)
        }
    }

    var threadID: String {
        switch self {
        case .workspace(let threadID, _), .attachment(let threadID, _): return threadID
        case .remote: return ""
        }
    }

    var folder: String? {
        switch self {
        case .workspace(_, let file): return file.folder
        case .attachment: return nil
        case .remote(let url): return url.host
        }
    }

    var mimeType: String? {
        switch self {
        case .workspace(_, let file): return file.mediaType
        case .attachment(_, let file): return file.mimeType
        case .remote: return nil
        }
    }

    var kind: FilePreviewKind {
        switch self {
        case .workspace(_, let file): return file.kind.previewKind
        case .attachment(_, let file): return FilePreviewKind.classify(name: file.name, mimeType: file.mimeType)
        case .remote(let url): return RemoteFilePreview.previewableKind(for: url) ?? .binary
        }
    }

    var remoteURL: URL? {
        if case .remote(let url) = self { return url }
        return nil
    }
}

final class AttachedFileTileButton: QuietView, FocusUpdating {
    static let width: CGFloat = 176
    static let height: CGFloat = ImageTileButton.side

    let file: ChannelFile
    var onPress: (() -> Void)?
    var isArmed = true {
        didSet {
            guard isArmed != oldValue else { return }
            if !isArmed {
                hovering = false
                pressing = false
            }
            needsDisplay = true
        }
    }

    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }
    private var pressing = false {
        didSet {
            guard pressing != oldValue else { return }
            if isArmed { Motion.give(self, pressing) }
            needsDisplay = true
        }
    }
    private let focusRing = QuietFocus.Ring()

    init(file: ChannelFile, isArmed: Bool, onPress: @escaping () -> Void) {
        self.file = file
        self.isArmed = isArmed
        self.onPress = onPress
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.height))
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        focusRing.install(on: self)
        toolTip = file.name
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(CatWords.attached(file.name))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var showsFocusRing: Bool { isArmed && QuietFocus.shows(self) }

    override func layout() {
        super.layout()
        focusRing.update(on: self, rect: bounds, corner: .card, shown: showsFocusRing, animated: false)
    }

    func focusChanged() {
        focusRing.update(on: self, rect: bounds, corner: .card, shown: showsFocusRing, animated: true)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if focusRing.isShown != showsFocusRing {
            focusRing.update(on: self, rect: bounds, corner: .card, shown: showsFocusRing, animated: false)
        }
        let fill: NSColor = if isArmed && pressing {
            MessagesInk.press
        } else if isArmed && hovering {
            MessagesInk.controlHover
        } else {
            MessagesInk.raised
        }
        let edge = isArmed && hovering ? MessagesInk.fieldEdge : MessagesInk.line
        Opal.surface(bounds, .card, fill: fill, edge: edge)

        let pad = Opal.Space.medium
        let glyph = NSRect(x: pad, y: pad, width: Opal.Space.row, height: Opal.Space.row)
        let symbol = file.source != nil && !file.isVideo && file.mimeType == nil
            ? "photo"
            : FilePresentation.symbol(for: file.name, mimeType: file.mimeType, isVideo: file.isVideo)
        Icon.strip.draw(symbol, MessagesInk.soft, in: glyph)

        let nameWidth = max(bounds.width - pad * 2, Opal.Space.large)
        let subtitle = FilePresentation.subtitle(for: file.name, byteCount: file.byteCount)
        let captionSpace = subtitle.isEmpty ? 0 : TypeRole.caption.line + Opal.Space.hair
        let label = TypeRole.name.words(file.name, MessagesInk.text, cut: .byTruncatingMiddle)
        let nameTop = bounds.height - pad - captionSpace - TypeRole.name.line * 2
        let nameRect = NSRect(x: pad, y: nameTop, width: nameWidth, height: TypeRole.name.line * 2)
        label.draw(with: nameRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if !subtitle.isEmpty {
            let detail = TypeRole.caption.words(subtitle, MessagesInk.soft, cut: .byTruncatingTail)
            let detailRect = NSRect(x: pad, y: bounds.height - pad - TypeRole.caption.line, width: nameWidth, height: TypeRole.caption.line)
            detail.draw(in: detailRect)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isArmed { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        guard isArmed else { return }
        hovering = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        pressing = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isArmed else { return }
        pressing = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isArmed else { return }
        pressing = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let inside = isArmed && pressing && bounds.contains(convert(event.locationInWindow, from: nil))
        pressing = false
        if inside { onPress?() }
    }

    override var acceptsFirstResponder: Bool { isArmed && QuietFocus.allows(self) }
    override var canBecomeKeyView: Bool { isArmed && QuietFocus.allows(self) && !isHiddenOrHasHiddenAncestor && QuietFocus.isOpen(self) }

    override func becomeFirstResponder() -> Bool {
        QuietFocus.took(self)
        focusChanged()
        scrollToVisible(bounds)
        return true
    }

    override func resignFirstResponder() -> Bool {
        pressing = false
        QuietFocus.left(self)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isArmed, QuietFocus.isSpace(event) || event.keyCode == 36 else { return super.keyDown(with: event) }
        if !event.isARepeat { pressing = true }
    }

    override func keyUp(with event: NSEvent) {
        guard isArmed, QuietFocus.isSpace(event) || event.keyCode == 36, pressing else { return super.keyUp(with: event) }
        pressing = false
        onPress?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isArmed else { return false }
        onPress?()
        return true
    }
}

final class FilePreviewOverlay: QuietView {
    static let maxRenderedMarkdownCharacters = 60_000
    static let maxHighlightedCharacters = 60_000

    struct Loaded: @unchecked Sendable {
        var name: String
        var kind: FilePreviewKind
        var label: String
        var folder: String?
        var mimeType: String?
        var data: Data
        var rawText: String?
        var textTruncated: Bool
        var json: FilePreviewFormat.JSONReading?
        var prettyJSON: String? {
            if case .pretty(let text) = json { text } else { nil }
        }
        var table: DelimitedTable?
        var image: NSImage?
        var pdfDocument: PDFDocument?
        var workspaceFile: WorkspaceFileRef?

        nonisolated init(
            name: String,
            data: Data,
            mimeType: String? = nil,
            folder: String? = nil,
            workspaceFile: WorkspaceFileRef? = nil,
            explicitKind: FilePreviewKind? = nil
        ) {
            self.name = name
            self.data = data
            self.mimeType = mimeType
            self.folder = folder
            self.workspaceFile = workspaceFile
            let detected = explicitKind ?? workspaceFile?.kind.previewKind ?? FilePreviewKind.classify(name: name, mimeType: mimeType)
            self.label = workspaceFile?.displayLabel ?? FilePreviewKind.displayLabel(for: name, mimeType: mimeType)

            switch detected {
            case .pdf:
                let document = data.count <= detected.maxPreviewBytes ? PDFDocument(data: data) : nil
                self.pdfDocument = document
                self.kind = document != nil ? .pdf : .binary
                self.rawText = nil
                self.textTruncated = false
                self.json = nil
                self.table = nil
                self.image = nil
            case .image:
                let decoded = data.count <= detected.maxPreviewBytes ? NSImage(data: data) : nil
                self.image = decoded
                self.kind = decoded != nil ? .image : .binary
                self.rawText = nil
                self.textTruncated = false
                self.json = nil
                self.table = nil
                self.pdfDocument = nil
            case .markdown, .json, .csv, .tsv, .code, .text:
                if data.count <= detected.maxPreviewBytes, let decoded = FilePreviewFormat.decodeText(data) {
                    self.kind = detected
                    self.rawText = decoded.text
                    self.textTruncated = decoded.truncated
                    self.json = detected == .json && !decoded.truncated ? FilePreviewFormat.readJSON(data) : nil
                    if detected == .csv {
                        self.table = DelimitedTable.parse(decoded.text, delimiter: ",")
                    } else if detected == .tsv {
                        self.table = DelimitedTable.parse(decoded.text, delimiter: "\t")
                    } else {
                        self.table = nil
                    }
                } else {
                    self.kind = .binary
                    self.rawText = nil
                    self.textTruncated = false
                    self.json = nil
                    self.table = nil
                }
                self.image = nil
                self.pdfDocument = nil
            case .binary:
                if workspaceFile?.kind == .other,
                   data.count <= FilePreviewKind.text.maxPreviewBytes,
                   let decoded = FilePreviewFormat.decodeText(data) {
                    self.kind = .text
                    self.rawText = decoded.text
                    self.textTruncated = decoded.truncated
                } else {
                    self.kind = .binary
                    self.rawText = nil
                    self.textTruncated = false
                }
                self.json = nil
                self.table = nil
                self.image = nil
                self.pdfDocument = nil
            }
        }
    }

    enum State {
        case loading
        case failed(String)
        case loaded(Loaded)
    }

    enum DisplayMode: Equatable {
        case formatted
        case raw
    }

    private static let widthShare: CGFloat = 0.92
    private static let heightShare: CGFloat = 0.88
    private static let maxCardWidth: CGFloat = 880
    private static let copySymbol = "doc.on.doc"
    private static let headerHeight: CGFloat = Opal.Space.section + Opal.Space.tight
    private static let footerHeight: CGFloat = Opal.Space.block + Opal.Space.small
    private static let noticeHeight: CGFloat = Opal.Space.row + Opal.Space.small

    let request: FilePreviewRequest
    let closeButton: QuietButton
    let copyButton: QuietButton
    let openExternalButton: QuietButton
    let retryButton: QuietButton
    let primaryOpenButton: QuietButton
    let zoomOutButton: QuietButton
    let zoomResetButton: QuietButton
    let zoomInButton: QuietButton
    private(set) var modeControl: QuietSegments?
    private(set) var displayMode: DisplayMode = .formatted
    private(set) var state: State = .loading
    private(set) var cardFrame = NSRect.zero
    private(set) var textView: NSTextView?
    private(set) var pdfView: PDFView?
    private(set) var tableView: FilePreviewTableView?
    private(set) var imageView: FilePreviewImageView?

    var onClose: (() -> Void)?
    var onCopy: ((String) -> Void)?
    var onOpenExternal: ((_ data: Data, _ name: String, _ workspaceFile: WorkspaceFileRef?, _ mimeType: String?) -> Void)?
    var onOpenRemote: ((URL) -> Void)?
    var onRetry: (() -> Void)?
    var onOpenLink: ((URL) -> Void)?

    private let card = FilePreviewCard()
    private let bodyHost = QuietView(frame: .zero)
    private var contentScroll: OverlayScrollView?
    private var pdfPageText = ""
    private var copyText: String?
    private var copyTick: Timer?

    init(request: FilePreviewRequest, onClose: @escaping () -> Void) {
        self.request = request
        self.onClose = onClose

        let close = QuietButton(CatWords.closeThread, style: .quiet, size: .iconSmall)
        close.symbol = "xmark"
        close.toolTip = CatWords.closeThread
        closeButton = close

        let copy = QuietButton(CatWords.copy, style: .quiet, size: .small, leadingSymbol: Self.copySymbol)
        copy.toolTip = CatWords.copy
        copy.isHidden = true
        copyButton = copy

        let isRemote = request.remoteURL != nil
        let openExt = QuietButton(isRemote ? CatWords.openInBrowser : CatWords.openExternally, style: .outlined, size: .small, leadingSymbol: "arrow.up.forward.app")
        openExt.toolTip = isRemote ? CatWords.openInBrowser : CatWords.openInDefaultApp
        openExt.isHidden = true
        openExternalButton = openExt

        let retry = QuietButton("Try again", style: .outlined, size: .small)
        retry.isHidden = true
        retryButton = retry

        let primaryOpen = QuietButton(isRemote ? CatWords.openInBrowser : CatWords.openInDefaultApp, style: .filled, size: .standard, leadingSymbol: "arrow.up.forward.app")
        primaryOpen.isHidden = true
        primaryOpenButton = primaryOpen

        let zOut = QuietButton("Zoom out", style: .quiet, size: .iconTiny)
        zOut.symbol = "minus"
        zOut.isHidden = true
        zoomOutButton = zOut

        let zReset = QuietButton("100%", style: .quiet, size: .tiny)
        zReset.isHidden = true
        zoomResetButton = zReset

        let zIn = QuietButton("Zoom in", style: .quiet, size: .iconTiny)
        zIn.symbol = "plus"
        zIn.isHidden = true
        zoomInButton = zIn

        super.init(frame: .zero)
        card.owner = self
        addSubview(card)
        card.addSubview(bodyHost)
        card.addSubview(closeButton)
        card.addSubview(copyButton)
        card.addSubview(openExternalButton)
        card.addSubview(retryButton)
        card.addSubview(primaryOpenButton)
        card.addSubview(zoomOutButton)
        card.addSubview(zoomResetButton)
        card.addSubview(zoomInButton)

        closeButton.onPress = { [weak self] in self?.onClose?() }
        copyButton.onPress = { [weak self] in self?.copyPressed() }
        openExternalButton.onPress = { [weak self] in self?.openExternalPressed() }
        primaryOpenButton.onPress = { [weak self] in self?.openExternalPressed() }
        retryButton.onPress = { [weak self] in
            self?.showLoading()
            self?.onRetry?()
        }
        zoomOutButton.onPress = { [weak self] in self?.adjustZoom(factor: 0.85) }
        zoomResetButton.onPress = { [weak self] in self?.resetZoom() }
        zoomInButton.onPress = { [weak self] in self?.adjustZoom(factor: 1.18) }

        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var acceptsFirstResponder: Bool { true }

    func showLoading() {
        state = .loading
        displayMode = .formatted
        rebuildContent()
    }

    func showError(_ message: String = CatWords.couldntPreviewFile) {
        state = .failed(message)
        rebuildContent()
    }

    func showLoaded(_ loaded: Loaded) {
        state = .loaded(loaded)
        displayMode = .formatted
        rebuildContent()
    }

    func setDisplayMode(_ mode: DisplayMode) {
        guard mode != displayMode else { return }
        displayMode = mode
        if let control = modeControl {
            let wanted = mode == .formatted ? 0 : 1
            if control.selected != wanted, control.titles.indices.contains(wanted) {
                control.pick(control.titles[wanted])
            }
        }
        rebuildBody()
    }

    fileprivate var headerSubtitle: String {
        switch state {
        case .loading:
            return [FilePreviewKind.displayLabel(for: request.name, mimeType: request.mimeType), request.folder]
                .compactMap { $0 }.joined(separator: " \u{00b7} ")
        case .failed:
            return FilePreviewKind.displayLabel(for: request.name, mimeType: request.mimeType)
        case .loaded(let loaded):
            let bytes = WorkspaceFile.formattedBytes(loaded.data.count)
            return [loaded.label, bytes, loaded.folder].compactMap { $0 }.joined(separator: " \u{00b7} ")
        }
    }

    fileprivate var headerSymbol: String {
        if case .loaded(let loaded) = state, let ref = loaded.workspaceFile {
            return ref.kind.symbol
        }
        if case .workspace(_, let ref) = request {
            return ref.kind.symbol
        }
        return FilePresentation.symbol(for: request.name, mimeType: request.mimeType)
    }

    var noticeLine: String? {
        guard case .loaded(let loaded) = state else { return nil }
        if loaded.textTruncated || loaded.table?.truncated == true {
            return CatWords.previewTruncated
        }
        switch loaded.json {
        case .invalid: return CatWords.invalidJSONNotice
        case .tooLargeToFormat: return CatWords.largeJSONNotice
        case .pretty, .nothingToFormat, nil: return nil
        }
    }

    fileprivate var showsFooter: Bool {
        if case .loaded(let loaded) = state { return loaded.kind == .pdf && loaded.pdfDocument != nil }
        return false
    }

    fileprivate var footerLabel: String { pdfPageText }

    private func modeTitles(for loaded: Loaded) -> [String]? {
        switch loaded.kind {
        case .markdown:
            return (loaded.rawText?.count ?? 0) <= Self.maxRenderedMarkdownCharacters ? [CatWords.renderedMode, CatWords.rawMode] : nil
        case .json:
            return loaded.prettyJSON != nil ? [CatWords.prettyMode, CatWords.rawMode] : nil
        case .csv, .tsv:
            return loaded.table != nil ? [CatWords.tableMode, CatWords.rawMode] : nil
        default:
            return nil
        }
    }

    private func rebuildContent() {
        modeControl?.removeFromSuperview()
        modeControl = nil
        copyText = nil
        copyButton.isHidden = true
        openExternalButton.isHidden = true
        retryButton.isHidden = true
        primaryOpenButton.isHidden = true
        zoomOutButton.isHidden = true
        zoomResetButton.isHidden = true
        zoomInButton.isHidden = true

        switch state {
        case .loading:
            clearBody()
        case .failed:
            clearBody()
            retryButton.isHidden = false
        case .loaded(let loaded):
            openExternalButton.isHidden = false
            if let titles = modeTitles(for: loaded) {
                let segments = QuietSegments(titles, selected: displayMode == .formatted ? 0 : 1)
                segments.onPick = { [weak self] index in
                    self?.displayMode = index == 0 ? .formatted : .raw
                    self?.rebuildBody()
                }
                card.addSubview(segments)
                modeControl = segments
            }
            if loaded.kind == .pdf, loaded.pdfDocument != nil {
                zoomOutButton.isHidden = false
                zoomResetButton.isHidden = false
                zoomInButton.isHidden = false
            }
            rebuildBody()
        }
        needsLayout = true
        card.needsDisplay = true
    }

    private func clearBody() {
        NotificationCenter.default.removeObserver(self)
        contentScroll?.removeFromSuperview()
        contentScroll = nil
        textView = nil
        pdfView?.removeFromSuperview()
        pdfView = nil
        tableView = nil
        imageView?.removeFromSuperview()
        imageView = nil
        pdfPageText = ""
    }

    private func rebuildBody() {
        clearBody()
        primaryOpenButton.isHidden = true
        copyButton.isHidden = true
        copyText = nil

        guard case .loaded(let loaded) = state else {
            needsLayout = true
            card.needsDisplay = true
            return
        }

        switch loaded.kind {
        case .markdown:
            if let raw = loaded.rawText {
                copyText = raw
                copyButton.isHidden = false
                if displayMode == .formatted, raw.count <= Self.maxRenderedMarkdownCharacters {
                    installTextView(attributed: ChannelMarkdown.attributed(raw, as: .reply, color: MessagesInk.text), usesChipLayout: true)
                } else {
                    installTextView(attributed: NSAttributedString(string: raw, attributes: TypeRole.code.attributes(MessagesInk.text)), usesChipLayout: false)
                }
            }
        case .json:
            if let raw = loaded.rawText {
                let shown = displayMode == .formatted ? (loaded.prettyJSON ?? raw) : raw
                copyText = shown
                copyButton.isHidden = false
                let attributed = displayMode == .formatted && loaded.prettyJSON != nil && shown.count <= Self.maxHighlightedCharacters
                    ? Self.highlightedJSON(shown)
                    : NSAttributedString(string: shown, attributes: TypeRole.code.attributes(MessagesInk.text))
                installTextView(attributed: attributed, usesChipLayout: false)
            }
        case .csv, .tsv:
            if let raw = loaded.rawText {
                copyText = raw
                copyButton.isHidden = false
                if displayMode == .formatted, let table = loaded.table {
                    installTableView(table)
                } else {
                    installTextView(attributed: NSAttributedString(string: raw, attributes: TypeRole.code.attributes(MessagesInk.text)), usesChipLayout: false)
                }
            }
        case .code, .text:
            if let raw = loaded.rawText {
                copyText = raw
                copyButton.isHidden = false
                installTextView(attributed: NSAttributedString(string: raw, attributes: TypeRole.code.attributes(MessagesInk.text)), usesChipLayout: false)
            }
        case .pdf:
            if let document = loaded.pdfDocument {
                installPDFView(document)
            } else {
                primaryOpenButton.isHidden = false
            }
        case .image:
            if let image = loaded.image {
                let view = FilePreviewImageView(image: image)
                bodyHost.addSubview(view)
                imageView = view
            } else {
                primaryOpenButton.isHidden = false
            }
        case .binary:
            primaryOpenButton.isHidden = false
        }

        needsLayout = true
        card.needsDisplay = true
    }

    private func installTextView(attributed: NSAttributedString, usesChipLayout: Bool) {
        let scroll = OverlayScrollView(frame: bodyHost.bounds)
        scroll.hasVerticalScroller = true
        scroll.verticalScroller = OverlayScroller()
        scroll.hasHorizontalScroller = false

        let storage = NSTextStorage(attributedString: attributed)
        let manager: NSLayoutManager = usesChipLayout ? ChipLayoutManager() : NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: max(bodyHost.bounds.width - Opal.Space.roomy * 2, Opal.Space.section * 4), height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)

        let view = PreviewLinkTextView(frame: bodyHost.bounds, textContainer: container)
        view.onOpenLink = { [weak self] in self?.onOpenLink?($0) }
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textContainerInset = NSSize(width: Opal.Space.roomy, height: Opal.Space.large)
        view.selectedTextAttributes = MessagesInk.selection(on: MessagesInk.text)
        view.autoresizingMask = [.width]

        scroll.documentView = view
        bodyHost.addSubview(scroll)
        contentScroll = scroll
        textView = view
    }

    private func installTableView(_ table: DelimitedTable) {
        let scroll = OverlayScrollView(frame: bodyHost.bounds)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.verticalScroller = OverlayScroller()
        scroll.horizontalScroller = OverlayScroller()

        let view = FilePreviewTableView(table: table)
        scroll.documentView = view
        bodyHost.addSubview(scroll)
        contentScroll = scroll
        tableView = view
    }

    private func installPDFView(_ document: PDFDocument) {
        let view = PDFView(frame: bodyHost.bounds)
        view.document = document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = MessagesInk.paper
        bodyHost.addSubview(view)
        pdfView = view
        updatePDFPageText()
        NotificationCenter.default.addObserver(self, selector: #selector(pdfPageChanged), name: .PDFViewPageChanged, object: view)
        NotificationCenter.default.addObserver(self, selector: #selector(pdfScaleChanged), name: .PDFViewScaleChanged, object: view)
    }

    @objc private func pdfScaleChanged() {
        showZoom()
        needsLayout = true
    }

    private func showZoom() {
        guard let pdfView else { return }
        zoomResetButton.retitle("\(Int((pdfView.scaleFactor * 100).rounded()))%")
    }

    @objc private func pdfPageChanged() {
        updatePDFPageText()
        card.needsDisplay = true
    }

    private func updatePDFPageText() {
        guard let pdfView, let document = pdfView.document, document.pageCount > 0 else {
            pdfPageText = ""
            return
        }
        let current = pdfView.currentPage.map { document.index(for: $0) + 1 } ?? 1
        pdfPageText = CatWords.pageOf(current, document.pageCount)
    }

    private func adjustZoom(factor: CGFloat) {
        guard let pdfView else { return }
        pdfView.autoScales = false
        pdfView.scaleFactor = min(max(pdfView.scaleFactor * factor, 0.25), 5.0)
        showZoom()
        needsLayout = true
    }

    private func resetZoom() {
        guard let pdfView else { return }
        pdfView.autoScales = true
        showZoom()
        needsLayout = true
    }

    private func copyPressed() {
        guard let copyText else { return }
        onCopy?(copyText)
        copyButton.flash(CatWords.copied)
        copyButton.leadingSymbol = "checkmark"
        copyTick?.invalidate()
        copyTick = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak copyButton] _ in
            MainActor.assumeIsolated { copyButton?.leadingSymbol = Self.copySymbol }
        }
    }

    private func openExternalPressed() {
        if let remoteURL = request.remoteURL {
            onOpenRemote?(remoteURL)
            return
        }
        guard case .loaded(let loaded) = state else { return }
        onOpenExternal?(loaded.data, loaded.name, loaded.workspaceFile, loaded.mimeType)
    }

    override func layout() {
        super.layout()
        let width = min(max((bounds.width * Self.widthShare).rounded(), Opal.Space.section * 7), Self.maxCardWidth)
        let height = max((bounds.height * Self.heightShare).rounded(), Opal.Space.section * 5)
        let clampedW = min(width, max(bounds.width - Opal.Space.large * 2, Opal.Space.block))
        let clampedH = min(height, max(bounds.height - Opal.Space.large * 2, Opal.Space.block))
        cardFrame = NSRect(
            x: ((bounds.width - clampedW) / 2).rounded(),
            y: ((bounds.height - clampedH) / 2).rounded(),
            width: clampedW,
            height: clampedH
        )
        card.frame = cardFrame

        var right = cardFrame.width - Opal.Space.large
        closeButton.frame.origin = NSPoint(
            x: right - closeButton.frame.width,
            y: ((Self.headerHeight - closeButton.frame.height) / 2).rounded()
        )
        right = closeButton.frame.minX - Opal.Space.small

        if !openExternalButton.isHidden {
            openExternalButton.frame.origin = NSPoint(
                x: right - openExternalButton.frame.width,
                y: ((Self.headerHeight - openExternalButton.frame.height) / 2).rounded()
            )
            right = openExternalButton.frame.minX - Opal.Space.snug
        }

        if !copyButton.isHidden {
            copyButton.frame.origin = NSPoint(
                x: right - copyButton.frame.width,
                y: ((Self.headerHeight - copyButton.frame.height) / 2).rounded()
            )
            right = copyButton.frame.minX - Opal.Space.snug
        }

        if let modeControl {
            modeControl.frame.origin = NSPoint(
                x: right - modeControl.frame.width,
                y: ((Self.headerHeight - modeControl.frame.height) / 2).rounded()
            )
            right = modeControl.frame.minX - Opal.Space.medium
        }
        card.titleRightLimit = right

        let noticeRoom: CGFloat = noticeLine != nil ? Self.noticeHeight : 0
        let footerRoom: CGFloat = showsFooter ? Self.footerHeight : 0
        let bodyTop = Self.headerHeight + Opal.line + noticeRoom
        let bodyHeight = max(cardFrame.height - bodyTop - footerRoom, 0)
        bodyHost.frame = NSRect(x: Opal.line, y: bodyTop, width: max(cardFrame.width - Opal.line * 2, 0), height: bodyHeight)

        contentScroll?.frame = bodyHost.bounds
        if let textView {
            let contentWidth = max(bodyHost.bounds.width, Opal.Space.section * 4)
            textView.frame.size.width = contentWidth
            textView.textContainer?.containerSize = NSSize(width: max(contentWidth - Opal.Space.roomy * 2, Opal.Space.section * 2), height: .greatestFiniteMagnitude)
            textView.layoutManager?.ensureLayout(for: textView.textContainer!)
            if let used = textView.layoutManager?.usedRect(for: textView.textContainer!) {
                textView.frame.size.height = max(ceil(used.height) + Opal.Space.large * 2, bodyHost.bounds.height)
            }
        }
        pdfView?.frame = bodyHost.bounds
        showZoom()
        imageView?.frame = bodyHost.bounds

        if !retryButton.isHidden {
            retryButton.frame.origin = NSPoint(
                x: ((cardFrame.width - retryButton.frame.width) / 2).rounded(),
                y: (bodyHost.frame.midY + Opal.Space.large).rounded()
            )
        }
        if !primaryOpenButton.isHidden {
            primaryOpenButton.frame.origin = NSPoint(
                x: ((cardFrame.width - primaryOpenButton.frame.width) / 2).rounded(),
                y: (bodyHost.frame.midY + Opal.Space.block).rounded()
            )
        }
        if showsFooter {
            let footerTop = cardFrame.height - Self.footerHeight
            var zRight = cardFrame.width - Opal.Space.large
            zoomInButton.frame.origin = NSPoint(x: zRight - zoomInButton.frame.width, y: footerTop + ((Self.footerHeight - zoomInButton.frame.height) / 2).rounded())
            zRight = zoomInButton.frame.minX - Opal.Space.tight
            zoomResetButton.frame.origin = NSPoint(x: zRight - zoomResetButton.frame.width, y: footerTop + ((Self.footerHeight - zoomResetButton.frame.height) / 2).rounded())
            zRight = zoomResetButton.frame.minX - Opal.Space.tight
            zoomOutButton.frame.origin = NSPoint(x: zRight - zoomOutButton.frame.width, y: footerTop + ((Self.footerHeight - zoomOutButton.frame.height) / 2).rounded())
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.scrim.setFill()
        bounds.fill()
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !cardFrame.contains(point) { onClose?() }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClose?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    static func highlightedJSON(_ text: String) -> NSAttributedString {
        let plainAttrs = TypeRole.code.attributes(MessagesInk.soft)
        guard text.count <= maxHighlightedCharacters else {
            return NSAttributedString(string: text, attributes: TypeRole.code.attributes(MessagesInk.text))
        }
        let result = NSMutableAttributedString(string: text, attributes: plainAttrs)
        let keyColor = MessagesInk.link
        let stringColor = MessagesInk.good
        let numberColor = Ink.hex(Opal.info)
        let keywordColor = MessagesInk.warning

        result.beginEditing()
        defer { result.endEditing() }

        let utf16 = text.utf16
        var index = utf16.startIndex
        var offset = 0
        while index < utf16.endIndex {
            let unit = utf16[index]
            if unit == 0x22 {
                let startOffset = offset
                var end = utf16.index(after: index)
                var endOffset = offset + 1
                var escaped = false
                while end < utf16.endIndex {
                    let c = utf16[end]
                    if escaped {
                        escaped = false
                    } else if c == 0x5C {
                        escaped = true
                    } else if c == 0x22 {
                        end = utf16.index(after: end)
                        endOffset += 1
                        break
                    }
                    end = utf16.index(after: end)
                    endOffset += 1
                }
                var look = end
                while look < utf16.endIndex, utf16[look] == 0x20 || utf16[look] == 0x09 {
                    look = utf16.index(after: look)
                }
                let isKey = look < utf16.endIndex && utf16[look] == 0x3A
                result.addAttribute(.foregroundColor, value: isKey ? keyColor : stringColor, range: NSRange(location: startOffset, length: endOffset - startOffset))
                index = end
                offset = endOffset
            } else if unit == 0x2D || (unit >= 0x30 && unit <= 0x39) {
                let startOffset = offset
                var end = utf16.index(after: index)
                var endOffset = offset + 1
                while end < utf16.endIndex {
                    let c = utf16[end]
                    if (c >= 0x30 && c <= 0x39) || c == 0x2E || c == 0x65 || c == 0x45 || c == 0x2B || c == 0x2D {
                        end = utf16.index(after: end)
                        endOffset += 1
                    } else {
                        break
                    }
                }
                result.addAttribute(.foregroundColor, value: numberColor, range: NSRange(location: startOffset, length: endOffset - startOffset))
                index = end
                offset = endOffset
            } else if (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A) {
                let startOffset = offset
                let startIndex = index
                var end = utf16.index(after: index)
                var endOffset = offset + 1
                while end < utf16.endIndex {
                    let c = utf16[end]
                    if (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) {
                        end = utf16.index(after: end)
                        endOffset += 1
                    } else {
                        break
                    }
                }
                if let token = String(utf16[startIndex..<end]),
                   token == "true" || token == "false" || token == "null" {
                    result.addAttribute(.foregroundColor, value: keywordColor, range: NSRange(location: startOffset, length: endOffset - startOffset))
                }
                index = end
                offset = endOffset
            } else {
                index = utf16.index(after: index)
                offset += 1
            }
        }
        return result
    }
}

private final class FilePreviewCard: QuietView {
    weak var owner: FilePreviewOverlay?
    var titleRightLimit: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        Opal.Lift.dialog.raise(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        Opal.surface(bounds, .card, fill: MessagesInk.raised, edge: MessagesInk.fieldEdge)

        let headerH = Opal.Space.section + Opal.Space.tight
        let iconBox = NSRect(
            x: Opal.Space.large,
            y: ((headerH - Opal.Space.block) / 2).rounded(),
            width: Opal.Space.block,
            height: Opal.Space.block
        )
        Opal.surface(iconBox, .control, fill: MessagesInk.paper, edge: MessagesInk.line)
        Icon.standard.draw(owner.headerSymbol, MessagesInk.soft, in: iconBox)

        let titleLeft = iconBox.maxX + Opal.Space.medium
        let titleWidth = max(titleRightLimit - titleLeft, 0)
        if titleWidth > 0 {
            let blockHeight = TypeRole.name.line + Opal.Space.hair + TypeRole.caption.line
            let top = ((headerH - blockHeight) / 2).rounded()
            TypeRole.name.words(owner.request.name, MessagesInk.strong, cut: .byTruncatingMiddle)
                .draw(in: NSRect(x: titleLeft, y: top, width: titleWidth, height: TypeRole.name.line))
            TypeRole.caption.words(owner.headerSubtitle, MessagesInk.soft, cut: .byTruncatingTail)
                .draw(in: NSRect(x: titleLeft, y: top + TypeRole.name.line + Opal.Space.hair, width: titleWidth, height: TypeRole.caption.line))
        }

        MessagesInk.line.setFill()
        NSRect(x: Opal.line, y: headerH, width: max(bounds.width - Opal.line * 2, 0), height: Opal.line).fill()

        var bodyTop = headerH + Opal.line
        if let notice = owner.noticeLine {
            let noticeRect = NSRect(x: Opal.line, y: bodyTop, width: max(bounds.width - Opal.line * 2, 0), height: Opal.Space.row + Opal.Space.small)
            MessagesInk.control.setFill()
            noticeRect.fill()
            TypeRole.caption.words(notice, MessagesInk.warning, cut: .byTruncatingTail)
                .draw(in: NSRect(x: Opal.Space.large, y: bodyTop + ((noticeRect.height - TypeRole.caption.line) / 2).rounded(), width: max(bounds.width - Opal.Space.large * 2, 0), height: TypeRole.caption.line))
            bodyTop = noticeRect.maxY
            MessagesInk.line.setFill()
            NSRect(x: Opal.line, y: bodyTop - Opal.line, width: max(bounds.width - Opal.line * 2, 0), height: Opal.line).fill()
        }

        let footerH: CGFloat = owner.showsFooter ? (Opal.Space.block + Opal.Space.small) : 0
        let bodyRect = NSRect(x: Opal.line, y: bodyTop, width: max(bounds.width - Opal.line * 2, 0), height: max(bounds.height - bodyTop - footerH - Opal.line, 0))
        MessagesInk.paper.setFill()
        bodyRect.fill()

        switch owner.state {
        case .loading:
            let words = TypeRole.body.words(CatWords.previewLoading, MessagesInk.soft, align: .center)
            let rect = NSRect(x: Opal.Space.large, y: (bodyRect.midY - TypeRole.body.line / 2).rounded(), width: max(bounds.width - Opal.Space.large * 2, 0), height: TypeRole.body.line)
            words.draw(in: rect)
        case .failed(let message):
            let words = TypeRole.body.words(message, MessagesInk.danger, align: .center)
            let rect = NSRect(x: Opal.Space.large, y: (bodyRect.midY - TypeRole.body.line).rounded(), width: max(bounds.width - Opal.Space.large * 2, 0), height: TypeRole.body.line)
            words.draw(in: rect)
        case .loaded(let loaded) where loaded.kind == .binary:
            let tileSide = Opal.Space.section
            let tileRect = NSRect(
                x: ((bounds.width - tileSide) / 2).rounded(),
                y: (bodyRect.midY - Opal.Space.section * 2).rounded(),
                width: tileSide,
                height: tileSide
            )
            Opal.surface(tileRect, .group, fill: MessagesInk.raised, edge: MessagesInk.line)
            Icon.strip.draw(owner.headerSymbol, MessagesInk.soft, in: tileRect)
            let title = TypeRole.title.words(loaded.name, MessagesInk.strong, align: .center, cut: .byTruncatingMiddle)
            title.draw(in: NSRect(x: Opal.Space.roomy, y: tileRect.maxY + Opal.Space.large, width: max(bounds.width - Opal.Space.roomy * 2, 0), height: TypeRole.title.line))
            let detail = TypeRole.body.words(CatWords.previewUnsupported, MessagesInk.soft, align: .center)
            detail.draw(in: NSRect(x: Opal.Space.roomy, y: tileRect.maxY + Opal.Space.large + TypeRole.title.line + Opal.Space.tight, width: max(bounds.width - Opal.Space.roomy * 2, 0), height: TypeRole.body.line))
        default:
            break
        }

        if owner.showsFooter {
            let footerTop = bounds.height - footerH
            MessagesInk.line.setFill()
            NSRect(x: Opal.line, y: footerTop, width: max(bounds.width - Opal.line * 2, 0), height: Opal.line).fill()
            TypeRole.caption.words(owner.footerLabel, MessagesInk.soft)
                .draw(in: NSRect(x: Opal.Space.large, y: footerTop + ((footerH - TypeRole.caption.line) / 2).rounded(), width: max(bounds.width / 2, 0), height: TypeRole.caption.line))
        }
    }
}

private final class PreviewLinkTextView: NSTextView {
    var onOpenLink: ((URL) -> Void)?

    override func clicked(onLink link: Any, at charIndex: Int) {
        let url: URL? = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
        if let url, Markup.opens(url) {
            onOpenLink?(url)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard selectedRange().length > 0 else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: CatWords.copy, action: #selector(copy(_:)), keyEquivalent: "")
        return menu
    }
}

final class FilePreviewImageView: QuietView {
    let image: NSImage

    init(image: NSImage) {
        self.image = image
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let inset = bounds.insetBy(dx: Opal.Space.large, dy: Opal.Space.large)
        guard inset.width > 0, inset.height > 0 else { return }
        let source = image.size
        guard source.width > 0, source.height > 0 else { return }
        let scale = min(inset.width / source.width, inset.height / source.height, 1)
        let w = (source.width * scale).rounded()
        let h = (source.height * scale).rounded()
        let rect = NSRect(x: (inset.midX - w / 2).rounded(), y: (inset.midY - h / 2).rounded(), width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect, .control).addClip()
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class FilePreviewTableView: QuietView {
    private static let rowHeight: CGFloat = Opal.Space.block
    private static let cellPadX: CGFloat = Opal.Space.medium
    private static let minColWidth: CGFloat = Opal.Space.section * 2
    private static let maxColWidth: CGFloat = Opal.Space.section * 6

    let table: DelimitedTable
    private let columnWidths: [CGFloat]
    private let columnOffsets: [CGFloat]

    init(table: DelimitedTable) {
        self.table = table
        let count = table.columnCount
        var widths = Array(repeating: Self.minColWidth, count: count)
        let sample = [table.headers] + Array(table.rows.prefix(100))
        for row in sample {
            for (index, cell) in row.enumerated() where index < count {
                let measured = ceil(TypeRole.smallCode.words(cell, MessagesInk.text).size().width) + Self.cellPadX * 2
                widths[index] = min(max(widths[index], measured), Self.maxColWidth)
            }
        }
        var offsets: [CGFloat] = []
        var cursor: CGFloat = 0
        for width in widths {
            offsets.append(cursor)
            cursor += width
        }
        self.columnWidths = widths
        self.columnOffsets = offsets
        let totalHeight = CGFloat(table.rows.count + (table.headers.isEmpty ? 0 : 1)) * Self.rowHeight
        super.init(frame: NSRect(x: 0, y: 0, width: max(cursor, Self.minColWidth), height: max(totalHeight, Self.rowHeight)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        MessagesInk.paper.setFill()
        dirtyRect.fill()
        guard !table.headers.isEmpty else { return }

        let totalWidth = bounds.width
        let firstRow = max(0, Int(floor(dirtyRect.minY / Self.rowHeight)))
        let lastRow = min(table.rows.count, Int(ceil(dirtyRect.maxY / Self.rowHeight)))
        guard firstRow <= lastRow else { return }

        for visualRow in firstRow...lastRow {
            let y = CGFloat(visualRow) * Self.rowHeight
            let rowRect = NSRect(x: 0, y: y, width: totalWidth, height: Self.rowHeight)
            let isHeader = visualRow == 0
            let cells: [String]
            if isHeader {
                MessagesInk.raised.setFill()
                rowRect.fill()
                cells = table.headers
            } else {
                let dataIndex = visualRow - 1
                guard table.rows.indices.contains(dataIndex) else { continue }
                if dataIndex.isMultiple(of: 2) {
                    MessagesInk.control.withAlphaComponent(0.25).setFill()
                    rowRect.fill()
                }
                cells = table.rows[dataIndex]
            }

            let role: TypeRole = isHeader ? .label : .smallCode
            let color = isHeader ? MessagesInk.strong : MessagesInk.text
            let textY = y + ((Self.rowHeight - role.line) / 2).rounded()

            for (colIndex, text) in cells.enumerated() where colIndex < columnWidths.count {
                let x = columnOffsets[colIndex]
                let width = columnWidths[colIndex]
                if x + width < dirtyRect.minX || x > dirtyRect.maxX { continue }
                let cellRect = NSRect(x: x + Self.cellPadX, y: textY, width: max(width - Self.cellPadX * 2, 0), height: role.line)
                role.words(text, color, cut: .byTruncatingTail).draw(in: cellRect)
                MessagesInk.line.setFill()
                NSRect(x: x + width - Opal.line, y: y, width: Opal.line, height: Self.rowHeight).fill()
            }

            MessagesInk.line.setFill()
            NSRect(x: 0, y: y + Self.rowHeight - Opal.line, width: totalWidth, height: Opal.line).fill()
        }
    }
}
