import AppKit

enum StoppedNoticeLayout {
    static let horizontalPad: CGFloat = Opal.Space.large
    static let verticalPad: CGFloat = Opal.Space.medium + Opal.Space.hair
    static let tileSide: CGFloat = Opal.Space.block
    static let innerGap: CGFloat = Opal.Space.medium
    static let controlGap: CGFloat = Opal.Space.small

    struct Geometry {
        var card: NSRect
        var tile: NSRect
        var textOrigin: NSPoint
        var actionFrame: NSRect?
        var dismissFrame: NSRect
    }

    @MainActor
    static func fit(
        block: ChannelTextBlock,
        in col: NSRect,
        top: CGFloat,
        action: QuietButton?,
        dismiss: QuietButton
    ) -> Geometry {
        let trailingWidth = (action.map { $0.frame.width + controlGap } ?? 0) + dismiss.frame.width
        let textLeft = col.minX + horizontalPad + tileSide + innerGap
        let textRight = col.maxX - horizontalPad - trailingWidth - innerGap
        let textWidth = max(textRight - textLeft, Opal.Space.section * 2)
        let textHeight = block.fit(width: textWidth)
        let contentHeight = max(tileSide, textHeight, dismiss.frame.height)
        let cardHeight = contentHeight + verticalPad * 2
        let card = NSRect(x: col.minX, y: top, width: col.width, height: cardHeight)
        let tile = NSRect(
            x: card.minX + horizontalPad,
            y: card.minY + ((cardHeight - tileSide) / 2).rounded(),
            width: tileSide,
            height: tileSide
        )
        let textOrigin = NSPoint(
            x: textLeft,
            y: card.minY + ((cardHeight - textHeight) / 2).rounded()
        )
        let dismissFrame = NSRect(
            x: card.maxX - horizontalPad - dismiss.frame.width,
            y: card.minY + ((cardHeight - dismiss.frame.height) / 2).rounded(),
            width: dismiss.frame.width,
            height: dismiss.frame.height
        )
        let actionFrame = action.map { button in
            NSRect(
                x: dismissFrame.minX - controlGap - button.frame.width,
                y: card.minY + ((cardHeight - button.frame.height) / 2).rounded(),
                width: button.frame.width,
                height: button.frame.height
            )
        }
        return Geometry(card: card, tile: tile, textOrigin: textOrigin, actionFrame: actionFrame, dismissFrame: dismissFrame)
    }

    @MainActor
    static func draw(_ geometry: Geometry, tone: StoppedNoticeRow.Tone = .error) {
        Opal.surface(geometry.card, .group, fill: MessagesInk.raised, edge: MessagesInk.line)
        switch tone {
        case .error:
            Opal.surface(geometry.tile, .control, fill: MessagesInk.dangerSurface)
            Icon.standard.draw("exclamationmark.triangle", MessagesInk.danger, in: geometry.tile)
        case .quiet:
            Opal.surface(geometry.tile, .control, fill: MessagesInk.paper, edge: MessagesInk.line)
            Icon.standard.draw("stop.circle", MessagesInk.soft, in: geometry.tile)
        }
    }
}

final class StoppedNoticeRow: ChannelRowView {
    enum Tone: Equatable {
        case error
        case quiet
    }

    let noticeID: String
    let message: String
    let canTryAgain: Bool
    let tone: Tone
    let actionTitle: String

    var onTryAgain: (() -> Void)? { didSet { syncAction() } }
    var onDismiss: (() -> Void)?
    var onOpen: (() -> Void)?

    private let block: ChannelTextBlock
    private var actionButton: QuietButton?
    private let dismissButton: QuietButton
    private var geometry: StoppedNoticeLayout.Geometry?

    init(id: String, text: String, canTryAgain: Bool, tone: Tone = .error, actionTitle: String = CatWords.carryOn) {
        noticeID = id
        message = text
        self.canTryAgain = canTryAgain
        self.tone = tone
        self.actionTitle = actionTitle
        block = ChannelTextBlock(ChannelMarkdown.attributed(text, as: .body, color: tone == .quiet ? MessagesInk.soft : MessagesInk.text))
        dismissButton = QuietButton("Dismiss", style: .quiet, size: .iconSmall)
        dismissButton.symbol = "xmark"
        super.init(frame: .zero)
        dismissButton.onPress = { [weak self] in self?.onDismiss?() }
        addSubview(dismissButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var takesFocus: Bool { true }
    override var textBlocks: [ChannelTextBlock] { [block] }

    var actionControl: QuietButton? { actionButton }
    var dismissControl: QuietButton { dismissButton }
    var cardFrame: NSRect { geometry?.card ?? .zero }

    private func syncAction() {
        actionButton?.removeFromSuperview()
        actionButton = nil
        guard canTryAgain, onTryAgain != nil else { return }
        let button = QuietButton(actionTitle, style: .outlined, size: .small) { [weak self] in self?.onTryAgain?() }
        addSubview(button)
        actionButton = button
    }

    override func mouseUp(with event: NSEvent) {
        guard let onOpen, let geometry else { return super.mouseUp(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        guard geometry.card.contains(point) else { return super.mouseUp(with: event) }
        if actionButton?.frame.contains(point) == true || dismissButton.frame.contains(point) { return super.mouseUp(with: event) }
        onOpen()
    }

    override func fit(width: CGFloat) -> CGFloat {
        let col = Self.column(in: width)
        let built = StoppedNoticeLayout.fit(block: block, in: col, top: Opal.Space.tight, action: actionButton, dismiss: dismissButton)
        geometry = built
        block.place(at: built.textOrigin, in: self)
        if let actionFrame = built.actionFrame { actionButton?.frame = actionFrame }
        dismissButton.frame = built.dismissFrame
        return built.card.maxY + Opal.Space.tight
    }

    override func draw(_ dirtyRect: NSRect) {
        if let geometry {
            StoppedNoticeLayout.draw(geometry, tone: tone)
            if isFocused { QuietFocus.rowRing(geometry.card, .group) }
        }
    }
}
