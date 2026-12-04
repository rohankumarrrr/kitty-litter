import AppKit

extension ChannelPane {
    static let topPad = Opal.Space.small
    private static let bottomPad = Opal.Space.large
    private static let overscan: CGFloat = 600

    func refreshedStart(in rows: [PaneRow]) -> Int {
        guard items.indices.contains(first) else { return max(rows.count - Self.page, 0) }
        return items[first...].prefix(Self.reuseReach).lazy.compactMap { rows.firstIndex(of: $0) }.first ?? max(rows.count - (items.count - first), 0)
    }

    func stack() {
        let seen = scroll.contentView.bounds
        let kept = isResizing ? stackedFrames : [:]
        stackedSize = scroll.contentSize
        let width = stackedSize.width
        let clipHeight = stackedSize.height
        let topPad = followsLatest ? Opal.Space.row : Self.topPad
        let bottomPad = followsLatest ? Opal.Space.row : Self.bottomPad
        let introHeight = intro?.fit(width: width) ?? 0
        let heights = views.map { view in
            kept[ObjectIdentifier(view)].flatMap { $0.intersects(seen) ? nil : $0.height } ?? view.fit(width: width)
        }
        let introRoom = introHeight > 0 ? introHeight + Opal.Space.small : 0
        let rawTotal = introRoom + heights.reduce(0, +) + topPad + bottomPad
        var y = isLoneNote && intro == nil ? max((clipHeight - rawTotal) / 2, 0) : topPad
        if let intro, introHeight > 0 {
            introFrame = NSRect(x: 0, y: y, width: width, height: introHeight)
            if intro.superview === document, intro.frame != introFrame { intro.frame = introFrame }
            y = introFrame.maxY + Opal.Space.small
        } else {
            introFrame = .zero
        }
        frames = heights.map { height in
            defer { y += height }
            return NSRect(x: 0, y: y, width: width, height: height)
        }
        stackedFrames = Dictionary(uniqueKeysWithValues: zip(views.map(ObjectIdentifier.init), frames))
        for (view, frame) in zip(views, frames) where view.superview === document && view.frame != frame {
            view.frame = frame
        }
        if let anchorID = sentAnchorMessageID,
           followsLatest,
           rawTotal > clipHeight,
           let index = views.firstIndex(where: { ($0 as? MessageRowView)?.message.id == anchorID }),
           frames.indices.contains(index) {
            let belowAnchor = rawTotal - frames[index].minY
            let needed = max(clipHeight - belowAnchor - Self.peekAboveSend, 0)
            tailRoom = needed
            if needed <= 0 { sentAnchorMessageID = nil }
        } else {
            tailRoom = 0
            if rawTotal <= clipHeight { sentAnchorMessageID = nil }
        }
        rawContentHeight = rawTotal
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(rawTotal + tailRoom, clipHeight))
    }

    func attach() {
        let near = scroll.contentView.bounds.insetBy(dx: 0, dy: -Self.overscan)
        if let intro {
            let wanted = introFrame.intersects(near)
            if wanted, intro.superview !== document {
                intro.frame = introFrame
                document.addSubview(intro)
            } else if !wanted, intro.superview === document {
                intro.removeFromSuperview()
            }
        }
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
        guard case .channel(.older(isLoading: false))? = items.first, let channel = selection.channelID else { return }
        onAction?(.older(channel))
    }

    func layOutPageAbove(_ rows: Int = page) {
        guard let book else { return }
        let start = max(first - rows, 0)
        views = items[start..<first].map { view(for: $0, in: book, among: items) } + views
        first = start
        updateConversationRows(in: book)
        updateIntro(in: book)
        stack()
    }

    var isLoneNote: Bool {
        views.count == 1 && views[0] is NoteRowView
    }
}
