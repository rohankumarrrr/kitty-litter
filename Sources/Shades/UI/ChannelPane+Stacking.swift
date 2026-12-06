import AppKit

extension ChannelPane {
    static let topPad = Opal.Space.small
    private static let bottomPad = Opal.Space.large
    private static let overscan: CGFloat = 480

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
        if isResizing {
            stackedFrames = Dictionary(uniqueKeysWithValues: zip(views.map(ObjectIdentifier.init), frames))
        }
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
        let visible = scroll.contentView.bounds
        lastAttachedOffset = visible.minY
        let near = visible.insetBy(dx: 0, dy: -Self.overscan)
        if let intro {
            let wanted = introFrame.intersects(near)
            if wanted, intro.superview !== document {
                intro.frame = introFrame
                document.addSubview(intro)
            } else if !wanted, intro.superview === document {
                intro.removeFromSuperview()
            }
        }
        let count = min(views.count, frames.count)
        let targetRange = visibleRowRange(in: near, count: count)
        let responder = window?.firstResponder as? NSView
        let typing: ChannelRowView?
        if let responder, responder.isDescendant(of: document) {
            typing = (attachedTyping.flatMap { responder.isDescendant(of: $0) ? $0 : nil })
                ?? views[targetRange].first { responder.isDescendant(of: $0) }
                ?? views.first { responder.isDescendant(of: $0) }
        } else {
            typing = nil
        }

        if attachedRange.isEmpty {
            for index in 0..<count {
                let view = views[index]
                let wanted = targetRange.contains(index) || view === typing
                if wanted, view.superview !== document {
                    view.frame = frames[index]
                    document.addSubview(view)
                } else if !wanted, view.superview === document {
                    view.removeFromSuperview()
                }
            }
        } else {
            let oldLow = max(0, min(attachedRange.lowerBound, count))
            let oldHigh = max(oldLow, min(attachedRange.upperBound, count))
            if oldLow < targetRange.lowerBound {
                for index in oldLow..<min(oldHigh, targetRange.lowerBound) {
                    let view = views[index]
                    if view !== typing, view.superview === document { view.removeFromSuperview() }
                }
            }
            if targetRange.upperBound < oldHigh {
                for index in max(oldLow, targetRange.upperBound)..<oldHigh {
                    let view = views[index]
                    if view !== typing, view.superview === document { view.removeFromSuperview() }
                }
            }
            if let oldTyping = attachedTyping, oldTyping !== typing, oldTyping.superview === document,
               let idx = views.firstIndex(where: { $0 === oldTyping }), !targetRange.contains(idx) {
                oldTyping.removeFromSuperview()
            }
            for index in targetRange {
                let view = views[index]
                if view.superview !== document {
                    view.frame = frames[index]
                    document.addSubview(view)
                }
            }
            if let typing, typing.superview !== document, let idx = views.firstIndex(where: { $0 === typing }) {
                typing.frame = frames[idx]
                document.addSubview(typing)
            }
        }
        attachedRange = targetRange
        attachedTyping = typing
    }

    func visibleRowRange(in near: NSRect, count: Int) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxY <= near.minY {
                low = mid + 1
            } else {
                high = mid
            }
        }
        let start = low
        low = start
        high = count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].minY < near.maxY {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return start..<low
    }

    func pageIfNeeded() {
        guard !isPaging, book != nil else { return }
        isPaging = true
        var paged = false
        while first > 0, scroll.contentView.bounds.minY < scroll.contentSize.height {
            paged = true
            let anchors = inSight
            layOutPageAbove(isShowing || scroll.contentView.bounds.minY > 0 ? Self.pageWhileScrolling : Self.page)
            keep(anchors)
        }
        if paged { attach() }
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
        guard start < first else { return }
        let isLoneChannelRow = shown.count == 1
        let primary = primarySpeaker(in: book)
        var lookCache: [Speaker: ChannelSpeakerLook] = [:]
        let prepended = items[start..<first].map {
            view(for: $0, in: book, isLoneChannelRow: isLoneChannelRow, primarySpeaker: primary, lookCache: &lookCache)
        }
        let hadReply = views.reversed().contains { ($0 as? MessageRowView)?.isYours == false }
        let hadIntro = intro != nil
        let hadLoneNote = isLoneNote
        first = start
        views = prepended + views
        if start == 0 {
            updateIntro(in: book)
        }
        if !hadReply {
            updateConversationRows(in: book)
        }
        let canShiftIncrementally = !isResizing
            && !hadIntro
            && intro == nil
            && !hadLoneNote
            && sentAnchorMessageID == nil
            && stackedSize == scroll.contentSize
            && frames.count == views.count - prepended.count
            && !frames.isEmpty
        guard canShiftIncrementally else {
            attachedRange = 0..<0
            if hadReply { updateConversationRows(in: book) }
            stack()
            return
        }
        let width = stackedSize.width
        let topPad = followsLatest ? Opal.Space.row : Self.topPad
        var newFrames: [NSRect] = []
        newFrames.reserveCapacity(prepended.count)
        var y = topPad
        for view in prepended {
            let height = view.fit(width: width)
            newFrames.append(NSRect(x: 0, y: y, width: width, height: height))
            y += height
        }
        let addedHeight = y - topPad
        for index in frames.indices {
            frames[index].origin.y += addedHeight
        }
        for subview in document.subviews where subview !== intro {
            subview.frame.origin.y += addedHeight
        }
        frames = newFrames + frames
        if !attachedRange.isEmpty {
            let delta = prepended.count
            attachedRange = (attachedRange.lowerBound + delta)..<(attachedRange.upperBound + delta)
        }
        rawContentHeight += addedHeight
        document.frame = NSRect(x: 0, y: 0, width: width, height: max(rawContentHeight + tailRoom, stackedSize.height))
    }

    var isLoneNote: Bool {
        views.count == 1 && views[0] is NoteRowView
    }
}
