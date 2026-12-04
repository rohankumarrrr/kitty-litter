import AppKit

extension ChannelPane {
    static let topPad = Opal.Space.small
    private static let bottomPad = Opal.Space.large
    private static let overscan: CGFloat = 600

    func refreshedStart(in rows: [ChannelRow]) -> Int {
        guard shown.indices.contains(first) else { return max(rows.count - Self.page, 0) }
        return shown[first...].prefix(Self.reuseReach).lazy.compactMap { rows.firstIndex(of: $0) }.first ?? max(rows.count - (shown.count - first), 0)
    }

    func stack() {
        let seen = scroll.contentView.bounds
        let kept = isResizing ? stackedFrames : [:]
        stackedSize = scroll.contentSize
        let width = stackedSize.width
        let clipHeight = stackedSize.height
        let heights = views.map { view in
            kept[ObjectIdentifier(view)].flatMap { $0.intersects(seen) ? nil : $0.height } ?? view.fit(width: width)
        }
        let total = heights.reduce(0, +) + Self.topPad + Self.bottomPad
        var y = isLoneNote ? max((clipHeight - total) / 2, 0) : Self.topPad
        frames = heights.map { height in
            defer { y += height }
            return NSRect(x: 0, y: y, width: width, height: height)
        }
        stackedFrames = Dictionary(uniqueKeysWithValues: zip(views.map(ObjectIdentifier.init), frames))
        for (view, frame) in zip(views, frames) where view.superview === document && view.frame != frame {
            view.frame = frame
        }
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(total, clipHeight))
    }

    func attach() {
        let near = scroll.contentView.bounds.insetBy(dx: 0, dy: -Self.overscan)
        let typing = (window?.firstResponder as? NSView).flatMap { responder in views.first { responder.isDescendant(of: $0) } }
        for (view, frame) in zip(views, frames) {
            let wanted = frame.intersects(near) || view === typing
            if wanted, view.superview !== document {
                view.frame = frame
                document.addSubview(view)
            } else if !wanted, view.superview === document {
                view.removeFromSuperview()
            }
        }
    }

    func pageIfNeeded() {
        guard !isPaging, book != nil else { return }
        isPaging = true
        while first > 0, scroll.contentView.bounds.minY < scroll.contentSize.height {
            let anchors = inSight
            layOutPageAbove(scroll.contentView.bounds.minY > 0 ? Self.pageWhileScrolling : Self.page)
            keep(anchors)
        }
        attach()
        isPaging = false
        if !isShowing, first == 0, views.first is OlderRowView, views.first?.superview === document { loadOlder() }
    }

    func loadOlder() {
        guard case .older(isLoading: false)? = shown.first, let channel = selection.channelID else { return }
        onAction?(.older(channel))
    }

    func layOutPageAbove(_ rows: Int = page) {
        guard let book else { return }
        let start = max(first - rows, 0)
        views = shown[start..<first].map { view(for: $0, in: book, among: shown) } + views
        first = start
        stack()
    }

    private var isLoneNote: Bool {
        views.count == 1 && views[0] is NoteRowView
    }
}
