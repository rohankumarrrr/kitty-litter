import AppKit

final class LinkBar: QuietView {
    private static let pad = Opal.Space.medium
    private static let verticalInset = Opal.Space.tight
    private static var titleHeight: CGFloat { TypeRole.label.line + Opal.Space.hair }
    private static let buttonGap = Opal.Space.small

    var onOpen: ((URL) -> Void)?
    var onShowPicture: ((URL) -> Void)?
    var onCancel: (() -> Void)?
    private(set) var link: URL?
    private(set) var isPicture = false
    let open = QuietButton(CatWords.openLink, style: .filled, size: .small)
    let cancel = QuietButton("Cancel", style: .text, size: .small)

    override init(frame: NSRect) {
        super.init(frame: frame)
        isHidden = true
        open.onPress = { [weak self] in
            guard let self, let link = self.link else { return }
            if self.isPicture { self.onShowPicture?(link) } else { self.onOpen?(link) }
        }
        cancel.onPress = { [weak self] in self?.onCancel?() }
        addSubview(open)
        addSubview(cancel)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ link: URL?, picture: Bool = false) {
        self.link = link
        isPicture = picture
        open.retitle(picture ? CatWords.showPicture : CatWords.openLink)
        isHidden = link == nil
        setAccessibilityLabel(link.map { "\(title) \($0.absoluteString)" })
        needsLayout = true
        needsDisplay = true
    }

    var title: String { isPicture ? CatWords.showPicture(from: link?.host ?? "") : CatWords.openLink(to: link?.host ?? "") }

    private var address: NSAttributedString { TypeRole.smallCode.words(link?.absoluteString ?? "", MessagesInk.text, cut: .byCharWrapping) }

    private func addressHeight(width: CGFloat) -> CGFloat {
        let column = ChannelComposer.column(in: width).width
        let minTextWidth = Opal.Space.block * 2
        return ceil(address.boundingRect(with: NSSize(width: max(column - Self.pad * 2, minTextWidth), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
    }

    func height(for width: CGFloat) -> CGFloat {
        guard link != nil else { return 0 }
        return Self.verticalInset * 2 + Self.pad + Self.titleHeight + addressHeight(width: width) + Self.buttonGap + open.frame.height + Self.pad
    }

    // Outside the repo: insetting a rect past empty gives CGRect.null, whose origin is at infinity.
    private var glass: NSRect {
        let column = ChannelComposer.column(in: bounds.width)
        return NSRect(x: column.x, y: Self.verticalInset, width: column.width, height: max(bounds.height - Self.verticalInset * 2, 0))
    }

    override func layout() {
        super.layout()
        let glass = glass
        let top = glass.maxY - Self.pad - open.frame.height
        open.frame.origin = NSPoint(x: glass.maxX - Self.pad - open.frame.width, y: top)
        cancel.frame.origin = NSPoint(x: open.frame.minX - Opal.Space.snug - cancel.frame.width, y: top)
    }

    override func draw(_ dirtyRect: NSRect) {
        let glass = glass
        Opal.floating(glass)
        let words = glass.insetBy(dx: Self.pad, dy: Self.pad)
        TypeRole.label.words(title, MessagesInk.soft, cut: .byTruncatingMiddle).draw(in: NSRect(x: words.minX, y: words.minY, width: words.width, height: Self.titleHeight))
        let top = words.minY + Self.titleHeight
        let room = max(open.frame.minY - Self.buttonGap - top, 0)
        address.draw(with: NSRect(x: words.minX, y: top, width: words.width, height: min(addressHeight(width: bounds.width), room)), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
