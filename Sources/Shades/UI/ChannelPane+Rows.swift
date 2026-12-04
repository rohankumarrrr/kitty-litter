import AppKit
import ShadesCore

extension ChannelPane {
    func view(for row: ChannelRow, in book: ChannelBook, among rows: [ChannelRow]) -> ChannelRowView {
        switch row {
        case .day(let date):
            return DayRowView(date: date, now: now)
        case .parent(let post):
            let view = messageView(post.parent, in: book)
            view.replyBar = ReplyBar(post, in: book)
            view.onPress = { [weak self] in self?.onOpen?(post.threadID, nil, false, nil) }
            if MessageTarget.reply(in: post.threadID, of: book) != nil {
                view.onReply = { [weak self] in self?.onOpen?(post.threadID, nil, true, nil) }
            }
            if book.knows(thread: post.threadID) { view.onOpen = { [weak self] in self?.onOpenThread?(post.threadID) } }
            if post.isUnread { view.onMarkRead = { [weak self] in self?.onMarkRead?([post.threadID]) } }
            offerMarkUnread(on: view, post.parent, in: post.threadID, of: book)
            return view
        case .message(let message):
            let view = messageView(message, in: book)
            let thread = book.started[message.threadID] ?? message.threadID
            if !thread.isEmpty, book.knows(thread: thread) {
                view.onOpen = { [weak self] in self?.onOpenThread?(thread) }
            }
            offerMarkUnread(on: view, message, in: message.threadID, of: book)
            return view
        case .alsoSent(let message, let threadID, let parent):
            let view = messageView(message, in: book)
            view.context = CatWords.repliedToThread(parent)
            view.onPress = { [weak self] in self?.onOpen?(threadID, nil, false, nil) }
            offerMarkUnread(on: view, message, in: threadID, of: book)
            return view
        case .digest(let digest):
            let view = ThreadDigestRowView(digest: digest, in: book, now: now)
            view.onPress = { [weak self] in self?.onOpen?(digest.threadID, nil, false, nil) }
            if digest.isUnread {
                view.onMarkRead = { [weak self] in self?.onMarkRead?([digest.threadID]) }
            } else if book.canMarkUnread(digest.threadID) {
                let latest = digest.latest ?? digest.parent
                view.onMarkUnread = { [weak self] in self?.onMarkUnread?(digest.threadID, latest.id) }
            }
            return view
        case .replies(let count):
            return RepliesRowView(count: count)
        case .new(let count):
            return NewRowView(count: count)
        case .heading(let status):
            return HeadingRowView(status: status)
        case .issue(let thread, let waiting):
            let view = IssueRowView(thread: thread, waitingOn: waiting, now: now)
            if let home = book.threads[thread.id]?.home {
                view.onPress = { [weak self] in self?.onOpen?(thread.id, .channel(home), false, nil) }
            } else {
                view.onPress = { [weak self] in self?.onOpenThread?(thread.id) }
            }
            return view
        case .section(let title, let kind):
            return SectionRowView(title: title, onClear: kind.map { kind in { [weak self] in self?.onAction?(.inbox(.clear(kind))) } })
        case .approval(let request):
            return card(for: request, in: book)
        case .question(let question):
            return card(for: question, in: book)
        case .report(let entry):
            return card(for: entry, in: book)
        case .note(let text):
            return NoteRowView(text: text, isCentered: followsLatest || rows.count == 1)
        case .older(let isLoading):
            return OlderRowView(isLoading: isLoading) { [weak self] in self?.loadOlder() }
        }
    }

    private func messageView(_ message: ChannelMessage, in book: ChannelBook) -> MessageRowView {
        let look = ChannelSpeakerLook(message.speaker, in: book)
        let laidOut = words[message.id].flatMap { $0.message == message && $0.pulls == pulls ? $0 : nil } ?? MessageWords(message, look: look, pulls: pulls)
        laidOut.paint(for: look)
        words[message.id] = laidOut
        let view = MessageRowView(message: message, look: look, words: laidOut)
        view.isExpanded = expanded.contains(message.id)
        view.onCopy = { [weak self] in self?.onCopy?($0) }
        if message.canTryAgain { view.onTryAgain = { [weak self] in self?.onAction?(.tryAgain(message.exchangeID)) } }
        if message.reactions != nil { view.onReact = { [weak self] in self?.onAction?(.react(message.id, $0)) } }
        view.onShowPicture = { [weak self] in self?.ask(toShowPicture: $0) }
        view.onShowMore = { [weak self, weak view] in
            self?.expanded.insert(message.id)
            view?.isExpanded = true
            self?.stack()
            self?.attach()
        }
        return view
    }

    private func offerMarkUnread(on view: MessageRowView, _ message: ChannelMessage, in thread: String, of book: ChannelBook) {
        guard book.canMarkUnread(thread), !message.isSending else { return }
        view.onMarkUnread = { [weak self] in self?.onMarkUnread?(thread, message.id) }
    }
}
