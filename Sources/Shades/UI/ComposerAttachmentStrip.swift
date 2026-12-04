import AppKit
import ShadesContext

struct RefusedFile: Equatable {
    let name: String
    let reason: String
}

final class ComposerAttachmentStrip: QuietView {
    static let maxCount = Drop.mostAtOnce
    static let tileHeight: CGFloat = Opal.Space.block * 2 + Opal.Space.large
    static let pictureWidth: CGFloat = tileHeight
    static let fileWidth: CGFloat = tileHeight * 2
    static let tileGap = Opal.Space.small

    var onRemove: ((Int) -> Void)?
    var onDrop: (([Drop]) -> Bool)?

    private let scroll = OverlayScrollView()
    private let row = QuietView()
    private(set) var tiles: [ComposerAttachmentTile] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.documentView = row
        addSubview(scroll)
        registerForDraggedTypes(Drop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var preferredHeight: CGFloat { tiles.isEmpty ? 0 : Self.tileHeight }

    func add(_ drop: Drop, animate: Bool = true) {
        let wasEmpty = tiles.isEmpty
        let tile = ComposerAttachmentTile(drop: drop)
        tile.onRemove = { [weak self, weak tile] in
            guard let self, let tile, let index = self.tiles.firstIndex(where: { $0 === tile }) else { return }
            self.onRemove?(index)
        }
        tiles.append(tile)
        row.addSubview(tile)
        isHidden = false
        layoutTiles(animated: false)
        if wasEmpty, animate {
            Motion.show(self, .appearing)
        }
        if animate, let layer = tile.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 0
            if !Motion.isReduced {
                let mid = NSPoint(x: tile.frame.midX - layer.position.x, y: tile.frame.midY - layer.position.y)
                layer.transform = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(mid.x, mid.y, 0), 0.95, 0.95, 1), -mid.x, -mid.y, 0)
            }
            CATransaction.commit()
            Motion.change(layer, .arrive, .opacity(1), .shape(CATransform3DIdentity))
        }
    }

    func remove(at index: Int) {
        guard tiles.indices.contains(index) else { return }
        let removed = tiles.remove(at: index)
        removed.removeFromSuperview()
        if tiles.isEmpty {
            isHidden = true
        } else {
            layoutTiles(animated: true)
        }
    }

    func clear() {
        tiles.forEach { $0.removeFromSuperview() }
        tiles = []
        isHidden = true
    }

    override func layout() {
        super.layout()
        scroll.frame = bounds
        layoutTiles(animated: false)
    }

    private func layoutTiles(animated: Bool) {
        var x: CGFloat = 0
        for tile in tiles {
            let width = tile.isPicture ? Self.pictureWidth : Self.fileWidth
            let target = NSRect(x: x, y: 0, width: width, height: Self.tileHeight)
            if animated, let layer = tile.layer, tile.frame.origin != target.origin {
                let before = layer.position
                tile.frame = target
                let after = layer.position
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.position = before
                CATransaction.commit()
                Motion.change(layer, .arrive, .position(after))
            } else {
                tile.frame = target
            }
            x += width + Self.tileGap
        }
        let totalWidth = max(x - (tiles.isEmpty ? 0 : Self.tileGap), bounds.width)
        row.frame = NSRect(x: 0, y: 0, width: totalWidth, height: Self.tileHeight)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Drop.all(sender.draggingPasteboard).contains(where: \.isFile) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDrop?(Drop.all(sender.draggingPasteboard)) ?? false
    }
}

final class ComposerAttachmentTile: QuietView {
    static let removeSide = Opal.Space.roomy

    var onRemove: (() -> Void)?
    let drop: Drop
    let isPicture: Bool
    let isVideo: Bool
    let remove: QuietButton

    private let thumbnailImage: NSImage?
    private let fileName: String
    private let detailLabel: String
    private let symbolName: String

    init(drop: Drop) {
        self.drop = drop
        let thumbnail = drop.thumbnail(side: ComposerAttachmentStrip.tileHeight * 2).flatMap(NSImage.init(data:))
        thumbnailImage = thumbnail
        isPicture = thumbnail != nil
        isVideo = drop.isVideo
        fileName = drop.name
        detailLabel = FilePresentation.subtitle(for: drop.name, byteCount: drop.byteCount)
        symbolName = FilePresentation.symbol(for: drop.name, mimeType: drop.mimeType, isVideo: drop.isVideo)
        remove = QuietButton(CatWords.remove(drop.name), style: .quiet, size: .iconTiny)
        super.init(frame: .zero)
        wantsLayer = true
        if let layer { Opal.round(layer, .control) }
        layer?.masksToBounds = true

        remove.symbol = "xmark"
        remove.iconSizeOverride = .tiny
        remove.isRound = true
        remove.setFrameSize(NSSize(width: Self.removeSide, height: Self.removeSide))
        remove.setAccessibilityLabel(CatWords.remove(drop.name))
        remove.toolTip = CatWords.remove(drop.name)
        remove.onPress = { [weak self] in self?.onRemove?() }
        addSubview(remove)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(CatWords.attached(drop.name))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        remove.frame = NSRect(
            x: bounds.width - Self.removeSide - Opal.Space.tight,
            y: Opal.Space.tight,
            width: Self.removeSide,
            height: Self.removeSide
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        if let thumbnailImage, thumbnailImage.size.width > 0, thumbnailImage.size.height > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(bounds, .control).addClip()
            let size = thumbnailImage.size
            let fill = max(bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
            let cut = NSSize(width: bounds.width / fill, height: bounds.height / fill)
            let from = NSRect(x: (size.width - cut.width) / 2, y: (size.height - cut.height) / 2, width: cut.width, height: cut.height)
            thumbnailImage.draw(in: bounds, from: from, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            if isVideo {
                FilePresentation.drawPlayBadge(in: bounds)
            }
            let edge = NSBezierPath(bounds, .control, inset: Opal.line / 2)
            edge.lineWidth = Opal.line
            MessagesInk.line.setStroke()
            edge.stroke()
            return
        }
        Opal.surface(bounds, .control, fill: Ink.hex(Opal.control), edge: MessagesInk.line)
        let pad = Opal.Space.small
        let iconRect = NSRect(x: pad, y: pad, width: Icon.strip.rawValue, height: Icon.strip.rawValue)
        Icon.strip.draw(symbolName, MessagesInk.soft, in: iconRect)
        let textWidth = max(bounds.width - pad * 2, 0)
        let nameTop = iconRect.maxY + Opal.Space.snug
        let nameWords = TypeRole.label.words(fileName, MessagesInk.text, cut: .byTruncatingMiddle)
        nameWords.draw(in: NSRect(x: pad, y: nameTop, width: textWidth, height: TypeRole.label.line))
        let detailTop = nameTop + TypeRole.label.line + Opal.Space.hair
        if !detailLabel.isEmpty {
            let detailWords = TypeRole.caption.words(detailLabel, MessagesInk.soft, cut: .byTruncatingTail)
            detailWords.draw(in: NSRect(x: pad, y: detailTop, width: textWidth, height: TypeRole.caption.line))
        }
    }
}
