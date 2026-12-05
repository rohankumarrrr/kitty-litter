import AppKit
import CoreImage

struct PhonePairingCard: Equatable {
    var address: String?
    var code: String

    var link: String? { address.map { "\($0)/#pair=\(code)" } }
}

@MainActor
final class PairingPanel {
    private static let width: CGFloat = 320
    private static let padding = Opal.Space.row
    private static let pictureSide: CGFloat = 200

    let panel: QuietPanel
    var onClose: (() -> Void)?

    init(panel: QuietPanel? = nil) {
        let panel = panel ?? QuietPanel(allowsKey: false)
        self.panel = panel
        panel.sharingType = .none
    }

    var isVisible: Bool { panel.isShowing }

    func show(_ card: PhonePairingCard, centeredIn visible: NSRect) {
        let root = PairingRootView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = Opal.Space.large
        stack.edgeInsets = NSEdgeInsets(top: Self.padding, left: Self.padding, bottom: Self.padding, right: Self.padding)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithAttributedString: TypeRole.title.words(CatWords.pairTitle, MessagesInk.strong))
        stack.addArrangedSubview(title)

        if let link = card.link, let picture = Self.picture(of: link) {
            let image = NSImageView(image: picture)
            image.imageScaling = .scaleNone
            image.setAccessibilityLabel(CatWords.pairPicture)
            image.wantsLayer = true
            image.layer?.backgroundColor = Ink.hex(Opal.white).cgColor
            image.layer?.cornerRadius = Opal.Corner.control.rawValue
            image.widthAnchor.constraint(equalToConstant: Self.pictureSide + Opal.Space.large).isActive = true
            image.heightAnchor.constraint(equalToConstant: Self.pictureSide + Opal.Space.large).isActive = true
            stack.addArrangedSubview(image)
        }

        let code = NSTextField(labelWithAttributedString: TypeRole.figure.words(card.code, MessagesInk.strong))
        code.setAccessibilityLabel(card.code.map(String.init).joined(separator: " "))
        stack.addArrangedSubview(code)
        stack.setCustomSpacing(Opal.Space.small, after: code)

        let words = NSTextField(wrappingLabelWithString: "")
        words.attributedStringValue = TypeRole.body.words(CatWords.pairHow(card.address), MessagesInk.soft, align: .center)
        words.preferredMaxLayoutWidth = Self.width - Self.padding * 2
        stack.addArrangedSubview(words)
        stack.setCustomSpacing(Self.padding, after: words)

        let cancel = QuietButton(CatWords.pairCancel, style: .plain, size: .small) { [weak self] in self?.close() }
        cancel.widthAnchor.constraint(equalToConstant: cancel.frame.width).isActive = true
        cancel.heightAnchor.constraint(equalToConstant: cancel.frame.height).isActive = true
        stack.addArrangedSubview(cancel)

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        panel.contentView = root
        root.layoutSubtreeIfNeeded()
        let size = root.fittingSize
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded()))
        panel.invalidateShadow()
        panel.orderFrontRegardless()
    }

    func close() {
        hide()
        onClose?()
    }

    func hide() {
        panel.orderOut(nil)
        panel.contentView = nil
    }

    static func picture(of text: String) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage else { return nil }
        let scale = (pictureSide / code.extent.width).rounded(.down)
        let representation = NSCIImageRep(ciImage: code.transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }
}

private final class PairingRootView: NSView {
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Opal.floating(bounds)
    }
}
