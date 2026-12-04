import AppKit

extension ChannelPane {
    func listFocused(_ focused: Bool) {
        if focused, current.map({ row in !views.contains { $0 === row } }) ?? true {
            let seen = scroll.contentView.bounds
            let showing = views.indices.filter { views[$0].takesFocus && frames[$0].intersects(seen) }
            current = (followsLatest ? showing.last : showing.first).map { views[$0] }
        }
        current?.isFocused = focused
        if focused, let current { reveal(current) }
    }

    func step(_ step: Int) {
        guard var index = current.flatMap({ row in views.firstIndex { $0 === row } }) else { return listFocused(true) }
        repeat {
            index += step
            if index < 0, first > 0 {
                let before = views.count
                layOutPageAbove()
                index += views.count - before
            }
        } while views.indices.contains(index) && !views[index].takesFocus
        guard views.indices.contains(index) else { return }
        if step < 0, followsLatest, document.frame.height > visibleHeight {
            isFollowing = false
            sentAnchorMessageID = nil
        }
        current = views[index]
        reveal(views[index])
    }

    func reveal(_ row: ChannelRowView) {
        guard let index = views.firstIndex(where: { $0 === row }) else { return }
        let frame = frames[index]
        let seen = scroll.contentView.bounds
        if frame.minY < seen.minY || frame.height > seen.height {
            scrollOffset = max(frame.minY - Self.topPad, 0)
        } else if frame.maxY > seen.maxY {
            scrollOffset = min(frame.maxY + Self.topPad - seen.height, bottomOffset)
        }
        attach()
        updateScrollToBottom()
        updateTranscriptRail()
    }

    func keepCurrent() {
        if let row = current, views.contains(where: { $0 === row }) { return }
        current = nil
        if window?.firstResponder === list { listFocused(true) }
    }

    var currentRow: ChannelRowView? { current }
}
