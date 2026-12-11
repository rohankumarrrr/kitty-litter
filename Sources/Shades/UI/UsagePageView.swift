import AppKit
import ShadesCore

final class UsagePageView: QuietView {
    private static let topBarHeight = Opal.Space.section

    var onShowSidebar: (() -> Void)?
    var now: () -> Date = Date.init
    var local = Calendar.current

    var showsSidebarButton = false {
        didSet {
            guard showsSidebarButton != oldValue else { return }
            sidebarButton.isHidden = !showsSidebarButton
            needsLayout = true
        }
    }

    let sidebarButton: QuietButton = {
        let button = QuietButton("", style: .quiet, size: .icon, leadingSymbol: "sidebar.leading")
        button.setAccessibilityLabel("Show sidebar")
        button.toolTip = "Show sidebar (⌘B)"
        button.isHidden = true
        return button
    }()

    let shell = PageShell()
    let spanPicker = QuietSegments(UsageWords.spans.map(\.1), selected: 0)
    let measurePicker = QuietSegments(UsageWords.measures.map(\.1), selected: 0)
    let clearFilterButton = QuietButton(UsageWords.clearFilter, style: .quiet, size: .small, leadingSymbol: "xmark")
    let chart = UsageChartView()
    private(set) var limitCards: [UsageLimitCard] = []
    private(set) var lineRows: [UsageLineRow] = []

    private let columnView = PageDocumentView()
    private let header = UsageText(role: .page, ink: MessagesInk.strong)
    private let subtitle = UsageText(role: .body, ink: MessagesInk.soft)
    private let limitsLabel = PageGroupLabel(UsageWords.limitsTitle)
    private let costLabel = PageGroupLabel(UsageWords.costTitle)
    private let limitsNote = UsageText(role: .body, ink: MessagesInk.soft)
    private let figure = UsageText(role: .figure, ink: MessagesInk.strong)
    private let totalLine = UsageText(role: .body, ink: MessagesInk.soft)
    private let unpricedLine = UsageText(role: .body, ink: MessagesInk.warning)
    private let problemLine = UsageText(role: .body, ink: MessagesInk.danger)
    private let footnote = UsageText(role: .caption, ink: MessagesInk.soft)
    private var groupLabels: [PageGroupLabel] = []

    private(set) var board = UsageBoard()
    private(set) var span: UsageReport.Span = .week
    private(set) var measure: UsageReport.Measure = .cost
    private(set) var filter = UsageReport.Filter()
    private var shownLines: [[UsageReport.Line]] = []
    private var shownMeasure: UsageReport.Measure?
    private var shownLimits: [ProviderLimits]?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        setAccessibilityLabel(UsageWords.title)
        sidebarButton.onPress = { [weak self] in self?.onShowSidebar?() }
        addSubview(shell)
        addSubview(sidebarButton)
        shell.document.addSubview(columnView)
        header.text = UsageWords.title
        subtitle.text = UsageWords.subtitle
        spanPicker.setAccessibilityLabel("Range")
        measurePicker.setAccessibilityLabel("Show")
        spanPicker.onPick = { [weak self] index in self?.pick(span: UsageWords.spans[index].0) }
        measurePicker.onPick = { [weak self] index in self?.pick(measure: UsageWords.measures[index].0) }
        clearFilterButton.onPress = { [weak self] in self?.pick(filter: UsageReport.Filter()) }
        clearFilterButton.isHidden = true
        for view: NSView in [header, subtitle, limitsLabel, limitsNote, costLabel, spanPicker, measurePicker, clearFilterButton, figure, totalLine, unpricedLine, chart, problemLine, footnote] {
            columnView.addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    func show(_ board: UsageBoard) {
        self.board = board
        refresh()
    }

    func restyle() {
        shownLimits = nil
        shownLines = []
        refresh()
        subviews(of: columnView).forEach { $0.needsDisplay = true }
    }

    func pick(span: UsageReport.Span) {
        guard span != self.span else { return }
        self.span = span
        if let index = UsageWords.spans.firstIndex(where: { $0.0 == span }) { spanPicker.pick(UsageWords.spans[index].1) }
        chart.picked = nil
        refresh()
    }

    func pick(measure: UsageReport.Measure) {
        guard measure != self.measure else { return }
        self.measure = measure
        if let index = UsageWords.measures.firstIndex(where: { $0.0 == measure }) { measurePicker.pick(UsageWords.measures[index].1) }
        refresh()
    }

    func pick(filter: UsageReport.Filter) {
        self.filter = filter
        refresh()
    }

    private func refresh() {
        let at = now()
        let report = board.report(now: at, local: local)
        let slice = report.slice(span, filter: filter, by: measure)

        if board.limits != shownLimits {
            shownLimits = board.limits
            limitCards.forEach { $0.removeFromSuperview() }
            limitCards = board.limits.map { UsageLimitCard(limits: $0) }
            limitCards.forEach(columnView.addSubview)
        }
        limitCards.forEach { $0.now = at }
        limitsNote.text = board.limits.isEmpty ? (board.isLoading ? UsageWords.loading : UsageWords.noLimits) : ""

        let hasNumbers = board.weekly != nil || board.daily != nil
        figure.text = hasNumbers ? UsageWords.value(slice.totals, measure) : ""
        totalLine.text = hasNumbers ? UsageWords.totalLine(slice, measure: measure, weeks: report.weeks) : (board.isLoading ? UsageWords.loading : "")
        unpricedLine.text = UsageWords.unpricedLine(slice, models: slice.unpricedModels) ?? ""
        problemLine.text = board.problem ?? ""
        clearFilterButton.isHidden = filter.isEmpty
        chart.show(slice.bars, measure: measure, span: span, calendar: local)
        chart.isHidden = !hasNumbers

        var notes: [String] = []
        if let pricing = UsageWords.pricing(report.pricing, now: at) { notes.append(pricing) }
        notes.append(UsageWords.notCounted)
        if let shared = UsageWords.sharedFolder(slice.sources) { notes.append(shared) }
        if span != .month, let start = UsageWords.weekStart(report.weeks) { notes.append(start) }
        if hasNumbers { notes.append(UsageWords.scanned(report.scanMilliseconds, refreshing: board.isLoading || report.isRefreshing)) }
        footnote.text = notes.joined(separator: " ")

        let groups = [slice.models, slice.providers, slice.sources.count > 1 ? slice.sources : []]
        if groups != shownLines || measure != shownMeasure {
            shownLines = groups
            shownMeasure = measure
            rebuildLines(groups)
        }
        for row in lineRows {
            row.isPicked = row.kind == .model ? filter.model == row.line.key : row.kind == .provider ? filter.provider == row.line.key : false
        }
        layoutDocument()
    }

    private func rebuildLines(_ groups: [[UsageReport.Line]]) {
        lineRows.forEach { $0.removeFromSuperview() }
        groupLabels.forEach { $0.removeFromSuperview() }
        lineRows = []
        groupLabels = []
        let kinds: [(UsageLineRow.Kind, String)] = [(.model, "By model"), (.provider, "By provider"), (.source, "By record folder")]
        for (index, lines) in groups.enumerated() where !lines.isEmpty {
            let (kind, title) = kinds[index]
            let label = PageGroupLabel(title)
            groupLabels.append(label)
            columnView.addSubview(label)
            let largest = lines.map { $0.totals.value(measure) }.max() ?? 0
            for line in lines {
                let row = UsageLineRow(line: line, kind: kind, measure: measure, largest: largest)
                row.onPress = { [weak self] in self?.toggle(row) }
                lineRows.append(row)
                columnView.addSubview(row)
            }
        }
    }

    private func toggle(_ row: UsageLineRow) {
        switch row.kind {
        case .model: pick(filter: UsageReport.Filter(provider: filter.provider, model: filter.model == row.line.key ? nil : row.line.key))
        case .provider: pick(filter: UsageReport.Filter(provider: filter.provider == row.line.key ? nil : row.line.key, model: filter.model))
        case .source: break
        }
    }

    private func layoutDocument() {
        let width = bounds.width
        let column = PageShell.column(in: width)
        let pad = Opal.Space.large
        let inner = column.width
        var y: CGFloat = showsSidebarButton ? Self.topBarHeight + Opal.Space.large : PageShell.topPadding

        func place(_ view: NSView, height: CGFloat, gap: CGFloat = 0) {
            view.frame = NSRect(x: pad, y: y, width: inner, height: height)
            y += height + gap
        }
        func text(_ view: UsageText, gap: CGFloat) {
            guard !view.text.isEmpty else { return view.frame = .zero }
            place(view, height: view.naturalHeight(width: inner), gap: gap)
        }

        text(header, gap: Opal.Space.small)
        text(subtitle, gap: Opal.Space.block)
        place(limitsLabel, height: limitsLabel.naturalHeight)
        text(limitsNote, gap: Opal.Space.medium)
        for card in limitCards {
            place(card, height: card.naturalHeight(width: inner), gap: Opal.Space.medium)
        }
        y += Opal.Space.block - Opal.Space.medium

        place(costLabel, height: costLabel.naturalHeight)
        spanPicker.frame.origin = NSPoint(x: pad, y: y)
        measurePicker.frame.origin = NSPoint(x: pad + spanPicker.frame.width + Opal.Space.small, y: y)
        clearFilterButton.frame.origin = NSPoint(x: pad + inner - clearFilterButton.frame.width, y: y + ((QuietSegments.height - clearFilterButton.frame.height) / 2).rounded())
        y += QuietSegments.height + Opal.Space.large
        text(problemLine, gap: Opal.Space.small)
        text(figure, gap: Opal.Space.hair)
        text(totalLine, gap: Opal.Space.small)
        text(unpricedLine, gap: Opal.Space.small)
        if !chart.isHidden { place(chart, height: chart.naturalHeight, gap: Opal.Space.block) }

        var lastKind: UsageLineRow.Kind?
        var labels = groupLabels.makeIterator()
        for row in lineRows {
            if row.kind != lastKind, let label = labels.next() {
                if lastKind != nil { y += Opal.Space.medium }
                place(label, height: label.naturalHeight)
                lastKind = row.kind
            }
            row.frame = NSRect(x: pad - UsageLineRow.outset, y: y, width: inner + UsageLineRow.outset * 2, height: UsageLineRow.height)
            y += UsageLineRow.height
        }
        y += Opal.Space.block
        text(footnote, gap: 0)

        let total = max(y + PageShell.bottomPadding, shell.bounds.height)
        let document = NSRect(x: 0, y: 0, width: width, height: total)
        if shell.document.frame != document { shell.document.frame = document }
        let columnFrame = NSRect(x: column.minX - pad, y: 0, width: inner + pad * 2, height: total)
        if columnView.frame != columnFrame { columnView.frame = columnFrame }
    }

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(subviews)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if point.y < Self.topBarHeight { window?.performDrag(with: event) }
    }

    override func layout() {
        super.layout()
        if shell.frame != bounds { shell.frame = bounds }
        if showsSidebarButton {
            sidebarButton.frame.origin = NSPoint(x: Opal.Space.large, y: ((Self.topBarHeight - sidebarButton.frame.height) / 2).rounded())
        }
        layoutDocument()
    }
}

final class UsageText: QuietView {
    let role: TypeRole
    let ink: NSColor
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            setAccessibilityLabel(text)
            needsDisplay = true
        }
    }

    init(role: TypeRole, ink: NSColor) {
        self.role = role
        self.ink = ink
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func naturalHeight(width: CGFloat) -> CGFloat {
        guard width > 0, !text.isEmpty else { return role.line }
        return max(role.line, ceil(role.words(text, ink).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height))
    }

    override func draw(_ dirtyRect: NSRect) {
        role.words(text, ink).draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}
