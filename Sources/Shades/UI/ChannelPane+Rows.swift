import AppKit
import ShadesCore

enum PaneRow: Equatable {
    enum StoppedAction: Equatable {
        case none
        case tryAgain(exchangeID: String)
        case carryOn(threadID: String)
        case stopChildren(parentID: String, childIDs: [String])
    }

    case channel(ChannelRow)
    case work(RunWork, speaker: Speaker, isGoing: Bool)
    case thinking(id: String, speaker: Speaker, since: Date)
    case stopped(id: String, text: String, action: StoppedAction, isQuiet: Bool = false)
    case answeredDecision(ChannelPane.AnsweredDecisionRecord)

    var messageID: String? {
        switch self {
        case .channel(let row): return row.messageID
        case .thinking(let id, _, _), .stopped(let id, _, _, _): return id
        case .work, .answeredDecision: return nil
        }
    }

    var channelRow: ChannelRow? {
        if case .channel(let row) = self { return row }
        return nil
    }
}

extension ChannelPane {
    func paneRows(from rows: [ChannelRow], in book: ChannelBook) -> [PaneRow] {
        var result: [PaneRow] = []
        result.reserveCapacity(rows.count)
        guard role == .thread, let threadID = selection.thread else {
            for row in rows {
                if case .message(let message) = row {
                    if let failure = message.failure, message.text == nil, message.files.isEmpty {
                        if !dismissedFailures.contains(message.id) {
                            let action: PaneRow.StoppedAction = message.canTryAgain ? .tryAgain(exchangeID: message.exchangeID) : .none
                            result.append(.stopped(id: message.id, text: failure, action: action))
                        }
                    } else if message.isStillGoing, message.text == nil, message.files.isEmpty, message.failure == nil {
                        result.append(.thinking(id: message.id, speaker: message.speaker, since: message.at))
                    } else {
                        result.append(.channel(row))
                    }
                } else {
                    result.append(.channel(row))
                }
            }
            return result
        }

        let runs = book.runs[threadID] ?? []
        var runsByExchange: [String: [RunWork]] = [:]
        if !runs.isEmpty {
            result.reserveCapacity(rows.count + runs.count)
            for run in runs {
                if let exchangeID = run.exchangeID {
                    runsByExchange[exchangeID, default: []].append(run)
                }
            }
        }
        let isThreadGoing = book.threads[threadID]?.isGoing == true
        let defaultSpeaker = primarySpeaker(in: book) ?? .cat
        var replyExchanges: Set<String> = []
        var lastFailedReplyID: String?
        for row in rows {
            if case .message(let message) = row, message.kind == .reply {
                replyExchanges.insert(message.exchangeID)
                if message.failure != nil, message.text == nil, message.files.isEmpty {
                    lastFailedReplyID = message.id
                }
            }
        }
        let currentNow = now()
        let isUserStopped = book.isUserStopped(thread: threadID)
        let canCarryOnThread = book.canCarryOn(thread: threadID, at: currentNow)
        var placedThreadStoppedNotice = false
        var placedRuns: Set<String> = []

        func flushUnplacedRuns() {
            guard placedRuns.count < runs.count else { return }
            for run in runs where !placedRuns.contains(run.id) {
                let runIsGoing = run.endedAt == nil && isThreadGoing
                guard WorkStepRow.isWorthShowing(run, isGoing: runIsGoing, now: currentNow) else { continue }
                placedRuns.insert(run.id)
                result.append(.work(run, speaker: defaultSpeaker, isGoing: runIsGoing))
            }
        }

        for row in rows {
            switch row {
            case .message(let message):
                if message.kind == .reply {
                    var placedGoingRun = false
                    if let run = runsByExchange[message.exchangeID]?.first(where: { !placedRuns.contains($0.id) }) {
                        let runIsGoing = run.endedAt == nil && (isThreadGoing || message.isStillGoing)
                        if WorkStepRow.isWorthShowing(run, isGoing: runIsGoing, now: currentNow) {
                            placedRuns.insert(run.id)
                            result.append(.work(run, speaker: message.speaker, isGoing: runIsGoing))
                            placedGoingRun = runIsGoing
                        }
                    }
                    if let failure = message.failure, message.text == nil, message.files.isEmpty {
                        let isLatest = message.id == lastFailedReplyID
                        if isLatest { placedThreadStoppedNotice = true }
                        if !dismissedFailures.contains(message.id) {
                            let quiet = isLatest && isUserStopped
                            let text = quiet ? CatWords.stopped : failure
                            let action: PaneRow.StoppedAction = if isLatest, canCarryOnThread {
                                .carryOn(threadID: threadID)
                            } else if message.canTryAgain {
                                .tryAgain(exchangeID: message.exchangeID)
                            } else {
                                .none
                            }
                            result.append(.stopped(id: message.id, text: text, action: action, isQuiet: quiet))
                        }
                    } else if message.isStillGoing, message.text == nil, message.files.isEmpty, message.failure == nil {
                        if !placedGoingRun {
                            result.append(.thinking(id: message.id, speaker: message.speaker, since: message.at))
                        }
                    } else {
                        result.append(.channel(row))
                    }
                } else {
                    if let failure = message.failure, message.text == nil, message.files.isEmpty {
                        if !dismissedFailures.contains(message.id) {
                            let action: PaneRow.StoppedAction = message.canTryAgain ? .tryAgain(exchangeID: message.exchangeID) : .none
                            result.append(.stopped(id: message.id, text: failure, action: action))
                        }
                    } else {
                        result.append(.channel(row))
                    }
                    if !replyExchanges.contains(message.exchangeID),
                       let run = runsByExchange[message.exchangeID]?.first(where: { !placedRuns.contains($0.id) }) {
                        let runIsGoing = run.endedAt == nil && isThreadGoing
                        if WorkStepRow.isWorthShowing(run, isGoing: runIsGoing, now: currentNow) {
                            placedRuns.insert(run.id)
                            result.append(.work(run, speaker: defaultSpeaker, isGoing: runIsGoing))
                        }
                    }
                }
            case .approval, .question, .report:
                flushUnplacedRuns()
                result.append(.channel(row))
            default:
                result.append(.channel(row))
            }
        }
        flushUnplacedRuns()
        if !placedThreadStoppedNotice, canCarryOnThread {
            let noticeID = "thread-stopped:\(threadID):\(book.listed[threadID]?.lastRunID ?? "")"
            if !dismissedFailures.contains(noticeID) {
                let text = isUserStopped ? CatWords.stopped : CatWords.failedWithoutReport
                result.append(.stopped(id: noticeID, text: text, action: .carryOn(threadID: threadID), isQuiet: isUserStopped))
            }
        }
        if let children = book.stoppedChildren[threadID], !children.isEmpty {
            let names = children.prefix(2).map { book.title(ofThread: $0) }.filter { !$0.isEmpty }
            let lead = CatWords.stoppedChildrenNotice(children.count)
            let suffix = names.isEmpty ? "" : " " + names.joined(separator: ", ") + (children.count > 2 ? "…" : "")
            let noticeID = "stopped-children:\(threadID):\(children.joined(separator: ","))"
            result.append(.stopped(id: noticeID, text: lead + suffix, action: .stopChildren(parentID: threadID, childIDs: children), isQuiet: true))
        }
        if let records = answeredDecisions[threadID], !records.isEmpty {
            let activeDecisionIDs = Set(rows.compactMap { row -> String? in
                switch row {
                case .approval(let request): return request.id
                case .question(let question): return question.id
                case .report(let entry): return entry.id
                default: return nil
                }
            })
            answeredDecisions[threadID] = records.filter {
                !activeDecisionIDs.contains($0.answered.id) || book.waiting.sendingAnswers.contains($0.answered.id)
            }
            for record in records where !activeDecisionIDs.contains(record.answered.id) {
                result.append(.answeredDecision(record))
            }
        }
        return result
    }

    func view(
        for item: PaneRow,
        in book: ChannelBook,
        isLoneChannelRow: Bool,
        primarySpeaker: Speaker?,
        lookCache: inout [Speaker: ChannelSpeakerLook]
    ) -> ChannelRowView {
        switch item {
        case .channel(let row):
            return view(for: row, in: book, isLoneChannelRow: isLoneChannelRow, primarySpeaker: primarySpeaker, lookCache: &lookCache)
        case .work(let run, let speaker, let isGoing):
            let look = speakerLook(for: speaker, in: book, cache: &lookCache)
            let row = WorkStepRow(run: run, look: look, isGoing: isGoing, isExpanded: expandedRuns.contains(run.id), now: now())
            row.onToggle = { [weak self, weak row] in
                guard let self, let row else { return }
                if row.isExpanded {
                    self.expandedRuns.insert(run.id)
                } else {
                    self.expandedRuns.remove(run.id)
                }
                let anchors = self.inSight
                self.stack()
                if !anchors.isEmpty { self.keep(anchors) }
                self.attach()
            }
            return row
        case .thinking(let id, let speaker, let since):
            let look = speakerLook(for: speaker, in: book, cache: &lookCache)
            let placeholder = RunWork(id: id, startedAt: since, movedAt: since)
            return WorkStepRow(run: placeholder, look: look, isGoing: true, now: now())
        case .stopped(let id, let text, let action, let isQuiet):
            let tone: StoppedNoticeRow.Tone = isQuiet ? .quiet : .error
            switch action {
            case .none:
                let row = StoppedNoticeRow(id: id, text: text, canTryAgain: false, tone: tone)
                row.onDismiss = { [weak self] in self?.dismissFailure(id) }
                return row
            case .tryAgain(let exchangeID):
                let row = StoppedNoticeRow(id: id, text: text, canTryAgain: true, tone: tone)
                row.onTryAgain = { [weak self] in self?.onAction?(.tryAgain(exchangeID)) }
                row.onDismiss = { [weak self] in self?.dismissFailure(id) }
                return row
            case .carryOn(let threadID):
                let row = StoppedNoticeRow(id: id, text: text, canTryAgain: true, tone: tone, actionTitle: CatWords.carryOn)
                row.onTryAgain = { [weak self] in self?.onAction?(.carryOn(threadID)) }
                row.onDismiss = { [weak self] in self?.dismissFailure(id) }
                return row
            case .stopChildren(let parentID, let childIDs):
                let row = StoppedNoticeRow(id: id, text: text, canTryAgain: true, tone: .quiet, actionTitle: CatWords.stopChildren(childIDs.count))
                row.onTryAgain = { [weak self] in self?.onAction?(.stopThreads(childIDs)) }
                row.onDismiss = { [weak self] in self?.onAction?(.dismissStoppedChildren(parentID)) }
                if let firstChild = childIDs.first {
                    row.onOpen = { [weak self] in
                        let place: ChannelPlace = book.home(ofThread: firstChild).map(ChannelPlace.channel) ?? .activity
                        if book.knows(thread: firstChild) {
                            self?.onOpen?(firstChild, place, false, nil)
                        } else {
                            self?.onOpenThread?(firstChild)
                        }
                    }
                }
                return row
            }
        case .answeredDecision(let record):
            return card(for: record)
        }
    }

    private func speakerLook(for speaker: Speaker, in book: ChannelBook, cache: inout [Speaker: ChannelSpeakerLook]) -> ChannelSpeakerLook {
        if let cached = cache[speaker] { return cached }
        let look = ChannelSpeakerLook(speaker, in: book)
        cache[speaker] = look
        return look
    }

    func view(
        for row: ChannelRow,
        in book: ChannelBook,
        isLoneChannelRow: Bool,
        primarySpeaker: Speaker?,
        lookCache: inout [Speaker: ChannelSpeakerLook]
    ) -> ChannelRowView {
        switch row {
        case .day(let date):
            return DayRowView(date: date, now: now)
        case .parent(let post):
            let view = messageView(post.parent, in: book, primarySpeaker: primarySpeaker, lookCache: &lookCache)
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
            let view = messageView(message, in: book, primarySpeaker: primarySpeaker, lookCache: &lookCache)
            let thread = book.started[message.threadID] ?? message.threadID
            if !thread.isEmpty, book.knows(thread: thread) {
                view.onOpen = { [weak self] in self?.onOpenThread?(thread) }
            }
            offerMarkUnread(on: view, message, in: message.threadID, of: book)
            return view
        case .alsoSent(let message, let threadID, let parent):
            let view = messageView(message, in: book, primarySpeaker: primarySpeaker, lookCache: &lookCache)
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
            if book.knows(thread: thread.id) {
                let place: ChannelPlace = book.home(ofThread: thread.id).map(ChannelPlace.channel) ?? .activity
                view.onPress = { [weak self] in self?.onOpen?(thread.id, place, false, nil) }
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
        case .routed(let route):
            let kitten = route.kittenID.flatMap { book.kitten($0) }
            let action = CatWords.routeAction(route, kittenName: kitten?.name ?? route.kittenName)
            let title = route.threadID.map { book.title(ofThread: $0) }.flatMap { $0.isEmpty ? nil : $0 } ?? route.threadTitle
            let text = [action, title].compactMap { $0 }.joined(separator: " · ")
            return NoteRowView(text: text, isCentered: false)
        case .note(let text):
            return NoteRowView(text: text, isCentered: followsLatest || isLoneChannelRow)
        case .older(let isLoading):
            return OlderRowView(isLoading: isLoading) { [weak self] in self?.loadOlder() }
        }
    }

    private func messageView(
        _ message: ChannelMessage,
        in book: ChannelBook,
        primarySpeaker: Speaker?,
        lookCache: inout [Speaker: ChannelSpeakerLook]
    ) -> MessageRowView {
        let look = speakerLook(for: message.speaker, in: book, cache: &lookCache)
        let laidOut = words[message.id].flatMap { $0.message == message && $0.pulls == pulls ? $0 : nil } ?? MessageWords(message, look: look, pulls: pulls)
        laidOut.paint(for: look)
        words[message.id] = laidOut
        let view = MessageRowView(message: message, look: look, words: laidOut)
        view.isExpanded = expanded.contains(message.id)
        view.isFailureDismissed = dismissedFailures.contains(message.id)
        view.showsSpeaker = showsSpeaker(for: message, primarySpeaker: primarySpeaker)
        view.onCopy = { [weak self] in self?.onCopy?($0) }
        if message.canTryAgain { view.onTryAgain = { [weak self] in self?.onAction?(.tryAgain(message.exchangeID)) } }
        if message.failure != nil {
            view.onDismissFailure = { [weak self] in self?.dismissFailure(message.id) }
        }
        if message.reactions != nil { view.onReact = { [weak self] in self?.onAction?(.react(message.id, $0)) } }
        view.onShowPicture = { [weak self] in self?.ask(toShowPicture: $0) }
        view.onInspectPicture = { [weak self] picture, name in self?.showLightbox(picture: picture, name: name) }
        view.onInspectFile = { [weak self] file in self?.showFilePreview(.attachment(threadID: message.threadID, file: file)) }
        view.onOpenFile = { [weak self] file in self?.showFilePreview(.workspace(threadID: message.threadID, file: file)) }
        view.onShowMore = { [weak self, weak view] in
            self?.expanded.insert(message.id)
            view?.isExpanded = true
            self?.stack()
            self?.attach()
        }
        return view
    }

    func primarySpeaker(in book: ChannelBook) -> Speaker? {
        switch role {
        case .place:
            guard case .kitten(let id) = selection.channelID else { return nil }
            return .kitten(id)
        case .thread:
            guard let thread = selection.thread else { return nil }
            switch book.home(ofThread: thread) {
            case .kitten(let id): return .kitten(id)
            case .shades: return .cat
            case nil: return nil
            }
        }
    }

    func showsSpeaker(for message: ChannelMessage, in book: ChannelBook) -> Bool {
        showsSpeaker(for: message, primarySpeaker: primarySpeaker(in: book))
    }

    func showsSpeaker(for message: ChannelMessage, primarySpeaker: Speaker?) -> Bool {
        guard message.speaker != .you else { return false }
        guard let primary = primarySpeaker else { return true }
        return message.speaker != primary
    }

    func updateConversationRows(in book: ChannelBook) {
        let primary = primarySpeaker(in: book)
        var newestReply: MessageRowView?
        for view in views {
            guard let row = view as? MessageRowView else { continue }
            row.showsSpeaker = showsSpeaker(for: row.message, primarySpeaker: primary)
            if !row.isYours { newestReply = row }
        }
        let newestFinished = newestReply.flatMap { !$0.message.isStillGoing && !$0.message.isSending ? $0 : nil }
        for view in views {
            guard let row = view as? MessageRowView else { continue }
            row.isNewestFinishedReply = (row === newestFinished)
        }
    }

    func updateIntro(in book: ChannelBook) {
        guard followsLatest, first == 0, !(views.first is OlderRowView), !isLoneNote else {
            intro?.removeFromSuperview()
            intro = nil
            introFrame = .zero
            return
        }
        let title: String
        let subtitle: String?
        let look: ChannelSpeakerLook
        if case .kitten(let id) = primarySpeaker(in: book) {
            let kitten = book.statuses.first { $0.kitten.id == id }?.kitten
            title = kitten?.name ?? book.name(of: Speaker.kitten(id))
            subtitle = kitten.map { $0.covers.isEmpty ? $0.role : $0.covers }
            look = ChannelSpeakerLook(.kitten(id), in: book)
        } else {
            title = CatWords.shades
            subtitle = CatWords.shadesSubtitle
            look = ChannelSpeakerLook(.cat, in: book)
        }
        let cleanSubtitle = subtitle?.isEmpty == false ? subtitle : nil
        if let existing = intro, existing.title == title, existing.subtitle == cleanSubtitle, existing.look.jacket == look.jacket {
            return
        }
        intro?.removeFromSuperview()
        intro = ConversationIntroRow(title: title, subtitle: cleanSubtitle, look: look)
    }

    private func offerMarkUnread(on view: MessageRowView, _ message: ChannelMessage, in thread: String, of book: ChannelBook) {
        guard book.canMarkUnread(thread), !message.isSending else { return }
        view.onMarkUnread = { [weak self] in self?.onMarkUnread?(thread, message.id) }
    }
}
