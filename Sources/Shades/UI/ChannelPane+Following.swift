import AppKit

extension ChannelPane {
    private static let stickyDistance: CGFloat = 40

    @discardableResult
    func reveal(_ messageID: String) -> Bool {
        guard let index = shown.firstIndex(where: { $0.messageID == messageID }) else { return false }
        while first > index { layOutPageAbove() }
        let frame = frames[index - first]
        scrollOffset = min(max(frame.midY - scroll.contentSize.height / 2, 0), bottomOffset)
        attach()
        views.lazy.compactMap { $0 as? MessageRowView }.first { $0.message.id == messageID }?.flash()
        return true
    }

    var distanceFromBottom: CGFloat {
        document.frame.height - scroll.contentView.bounds.maxY
    }

    var scrollOffset: CGFloat {
        get { scroll.contentView.bounds.minY }
        set {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: newValue))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    var visibleHeight: CGFloat { scroll.contentSize.height }

    @objc func scrolled(_ notification: Notification) {
        attach()
        pageIfNeeded()
        showJump()
    }

    func showJump() {
        let line = newLine
        let above = line.map { $0.index < first || frames.indices.contains($0.index - first) && frames[$0.index - first].maxY <= scroll.contentView.bounds.minY } ?? false
        guard let line, above, !isHidden else {
            jump?.removeFromSuperview()
            jump = nil
            return
        }
        let title = CatWords.jumpToNew(line.count)
        if jump?.accessibilityLabel() != title {
            jump?.removeFromSuperview()
            let button = QuietButton(title, style: .filled) { [weak self] in self?.jumpToNew() }
            let shadow = NSShadow()
            shadow.shadowColor = Ink.hex(Opal.black).withAlphaComponent(Opal.shadowAlpha)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            button.wantsLayer = true
            button.shadow = shadow
            addSubview(button, positioned: .above, relativeTo: scroll)
            jump = button
        }
        jump?.frame.origin = NSPoint(x: ((bounds.width - (jump?.frame.width ?? 0)) / 2).rounded(), y: ChannelHeader.height + 8)
    }

    func jumpToNew() {
        guard let line = newLine else { return }
        while first > line.index { layOutPageAbove() }
        guard frames.indices.contains(line.index - first) else { return }
        scrollOffset = min(max(frames[line.index - first].minY - Self.topPad, 0), bottomOffset)
        attach()
        showJump()
    }

    var jumpTitle: String? { jump?.accessibilityLabel() }

    var inSight: [(view: ChannelRowView, above: CGFloat)] {
        let seen = scroll.contentView.bounds
        return frames.indices.reversed()
            .filter { frames[$0].maxY > seen.minY && frames[$0].minY < seen.maxY && !(views[$0] is OlderRowView) }
            .map { (views[$0], seen.minY - frames[$0].minY) }
    }

    func keep(_ anchors: [(view: ChannelRowView, above: CGFloat)]) {
        guard let anchor = anchors.first(where: { anchor in views.contains { $0 === anchor.view } }) else { return }
        while first > 0, let index = views.firstIndex(where: { $0 === anchor.view }), frames[index].minY + anchor.above < 0 {
            layOutPageAbove()
        }
        guard let index = views.firstIndex(where: { $0 === anchor.view }) else { return }
        scrollOffset = min(max(frames[index].minY + anchor.above, 0), bottomOffset)
    }

    var followsLatest: Bool { role == .thread || selection.channelID != nil }

    var isNearBottom: Bool {
        distanceFromBottom <= Self.stickyDistance
    }

    var bottomOffset: CGFloat {
        max(document.frame.height - scroll.contentSize.height, 0)
    }

    func scrollToBottom() {
        scrollOffset = bottomOffset
    }
}
