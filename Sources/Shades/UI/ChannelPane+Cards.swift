import AppKit
import ShadesCore

final class PartAnswers {
    var answers: [ShownCard: [[String]]] = [:]
    var picked: [ShownCard: [String]] = [:]

    var counts: [String: Int] { Dictionary(answers.map { ($0.key.id, $0.value.count) }, uniquingKeysWith: { max($0, $1) }) }
}

extension ChannelPane {
    struct AnsweredDecisionRecord: Equatable {
        var answered: DecisionCardView.Answered
        var title: String
        var subtitle: String?
        var bodyText: String?
        var bodyIsCode: Bool
        var review: String?

        func asItStands(_ stood: Waiting.Stood?) -> Self {
            guard let stood else { return self }
            var record = self
            record.answered.summaryLine = CatWords.stood(stood.button, on: title)
            return record
        }
    }

    func part(of question: AgentQuestion) -> (index: Int, part: AnswerForm.Part)? {
        guard let parts = question.form?.parts else { return nil }
        let index = self.parts.answers[question.shown]?.count ?? 0
        return parts.indices.contains(index) ? (index, parts[index]) : nil
    }

    func answer(_ question: AgentQuestion, with answer: [String], recordedOnCard: Bool = false) {
        let answers = (parts.answers[question.shown] ?? []) + [answer]
        guard answers.count < question.form?.parts.count ?? 1 else {
            return send(answers, to: question, recordedOnCard: recordedOnCard)
        }
        parts.picked[question.shown] = nil
        parts.answers[question.shown] = answers
        rebuild(.question(question))
        updateComposer()
        arrange(force: true)
    }

    func send(_ answers: [[String]], to question: AgentQuestion, recordedOnCard: Bool = false) {
        parts.picked[question.shown] = nil
        parts.answers.removeValue(forKey: question.shown)
        if !recordedOnCard { recordEveryPart(answers, of: question) }
        onAction?(.answer(question, answers))
        updateComposer()
        arrange(force: true)
    }

    private func recordEveryPart(_ answers: [[String]], of question: AgentQuestion) {
        let parts = question.form?.parts ?? []
        let said: [(question: String, answer: String)] = if !parts.isEmpty {
            zip(parts, answers).map { part, answer in
                (question: part.text, answer: CatWords.answer(answer, to: part))
            }
        } else {
            answers.map { answer in
                let text = answer.joined(separator: ", ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                return (question: question.text, answer: text)
            }
        }
        let title = said.count == 1 && !said[0].question.isEmpty ? said[0].question : CatWords.yourAnswers
        let body = said.count == 1 ? "> \(said[0].answer)" : said.map { "\($0.question)\n\n> \($0.answer)" }.joined(separator: "\n\n")
        recordAnswered(
            DecisionCardView.Answered(id: question.id, summaryLine: CatWords.answered(said.map(\.answer)), pickedOptionIDs: []),
            title: title,
            subtitle: subtitle(book?.kitten(of: question.id), title: question.threadTitle),
            bodyText: body,
            bodyIsCode: false,
            review: nil
        )
    }

    private func rebuild(_ row: ChannelRow) {
        guard let book, let index = items.firstIndex(of: .channel(row)), index >= first else { return }
        var lookCache: [Speaker: ChannelSpeakerLook] = [:]
        let fresh = view(for: .channel(row), in: book, isLoneChannelRow: shown.count == 1, primarySpeaker: primarySpeaker(in: book), lookCache: &lookCache)
        views[index - first].removeFromSuperview()
        views[index - first] = fresh
        stack()
        attach()
    }

    private func recordAnswered(_ answered: DecisionCardView.Answered, title: String, subtitle: String?, bodyText: String?, bodyIsCode: Bool, review: String?) {
        guard role == .thread, let threadID = selection.thread else { return }
        var list = answeredDecisions[threadID] ?? []
        list.removeAll { $0.answered.id == answered.id }
        list.append(AnsweredDecisionRecord(
            answered: answered,
            title: title,
            subtitle: subtitle,
            bodyText: bodyText,
            bodyIsCode: bodyIsCode,
            review: review
        ))
        answeredDecisions[threadID] = list
    }

    private func subtitle(_ kitten: Kitten?, title: String, at: Date? = nil) -> String {
        let owner = kitten?.name
        let cleanTitle = kitten.map { ChannelBook.title(of: title, owner: $0) } ?? title
        let age = at.map { CatWords.age(of: $0, now: now()) }
        return [owner, cleanTitle.isEmpty ? nil : cleanTitle, age].compactMap { $0 }.joined(separator: " · ")
    }

    private func openSecondary(_ threadID: String, in book: ChannelBook) -> DecisionCardView.SecondaryAction? {
        if book.knows(thread: threadID), !(role == .thread && selection.thread == threadID) {
            let place: ChannelPlace = book.home(ofThread: threadID).map(ChannelPlace.channel) ?? .activity
            return DecisionCardView.SecondaryAction(title: CatWords.viewThread, style: .text) { [weak self] in
                self?.onOpen?(threadID, place, false, nil)
            }
        }
        return DecisionCardView.SecondaryAction(title: CatWords.openInT3, style: .text) { [weak self] in
            self?.onOpenThread?(threadID)
        }
    }

    private func wireFold(on card: DecisionCardView, title: String, subtitle: String?, bodyText: String?, bodyIsCode: Bool, review: String?, isOneOfSeveral: Bool = false) {
        let id = card.decisionID
        card.isAnsweredElsewhere = { [weak self] in self?.book?.waiting.sendingAnswers.contains(id) == true }
        if !isOneOfSeveral {
            card.onAnswered = { [weak self] answered in
                self?.recordAnswered(answered, title: title, subtitle: subtitle, bodyText: bodyText, bodyIsCode: bodyIsCode, review: review)
            }
        }
        card.onFoldChanged = { [weak self] in
            guard let self else { return }
            let anchors = self.inSight
            self.stack()
            if !anchors.isEmpty { self.keep(anchors) }
            self.attach()
            self.updateScrollToBottom()
            self.updateTranscriptRail()
        }
    }

    func card(for record: AnsweredDecisionRecord) -> DecisionCardView {
        let body: DecisionCardView.Body? = record.bodyText.map { record.bodyIsCode ? .code($0) : .markdown($0) }
        let card = DecisionCardView(
            id: record.answered.id,
            title: record.title,
            subtitle: record.subtitle,
            body: body,
            review: record.review,
            options: [],
            answered: record.answered
        )
        card.onFoldChanged = { [weak self] in
            guard let self else { return }
            let anchors = self.inSight
            self.stack()
            if !anchors.isEmpty { self.keep(anchors) }
            self.attach()
        }
        return card
    }

    func card(for request: ApprovalRequest, in book: ChannelBook) -> DecisionCardView {
        let kitten = book.kitten(of: request.id)
        let title = ApprovalCardCopy.title(for: request)
        let sub = subtitle(kitten, title: request.threadTitle, at: request.createdAt)
        var options: [DecisionCardView.Option] = [
            DecisionCardView.Option(
                id: "allow",
                title: "Allow once",
                detail: "Allow this action once.",
                confirmTitle: "Allow once",
                summaryVerb: "Allowed once",
                run: { [weak self] in self?.onAction?(.approval(request, .accept)) }
            ),
        ]
        if ApprovalPolicy.offersSessionAllow(request.kind) {
            options.append(DecisionCardView.Option(
                id: "session",
                title: "Allow for this session",
                detail: "Allow similar actions in this session.",
                confirmTitle: "Allow for this session",
                summaryVerb: "Allowed for this session",
                run: { [weak self] in self?.onAction?(.approval(request, .acceptForSession)) }
            ))
        }
        options.append(DecisionCardView.Option(
            id: "deny",
            title: "Deny",
            detail: "Decline this request.",
            confirmTitle: "Deny",
            summaryVerb: "Denied",
            run: { [weak self] in self?.onAction?(.approval(request, .decline)) }
        ))
        options.append(DecisionCardView.Option(
            id: "ignore",
            title: CatWords.ignore,
            detail: CatWords.ignoreLeavesItWaiting,
            confirmTitle: CatWords.ignore,
            summaryVerb: "Ignored",
            run: { [weak self] in self?.onAction?(.ignore(request)) }
        ))
        let secondary = [openSecondary(book.thread(holding: request.id, else: request.threadID), in: book)].compactMap { $0 }
        let card = DecisionCardView(
            id: request.id,
            title: title,
            subtitle: sub,
            body: .code(request.summary),
            footerNote: CatWords.ignoreLeavesItWaiting,
            options: options,
            secondaryActions: secondary
        )
        wireFold(on: card, title: title, subtitle: sub, bodyText: request.summary, bodyIsCode: true, review: nil)
        return card
    }

    func card(for question: AgentQuestion, in book: ChannelBook) -> DecisionCardView {
        let kitten = book.kitten(of: question.id)
        let sub = subtitle(kitten, title: question.threadTitle)
        var options: [DecisionCardView.Option] = []
        var secondary: [DecisionCardView.SecondaryAction] = []
        var title = question.text
        var picksSeveral = false
        var multiSubmitTitle = CatWords.sendPicked
        var footer = question.form == nil ? CatWords.answerInT3 : nil

        let isOneOfSeveral = (question.form?.parts.count ?? 1) > 1
        if let (index, part) = part(of: question) {
            let count = question.form?.parts.count ?? 1
            title = CatWords.part(index, of: count, part.text)
            picksSeveral = part.picksSeveral
            multiSubmitTitle = index + 1 < count ? CatWords.nextPart : CatWords.sendPicked
            if part.picksSeveral { footer = CatWords.picksSeveral }
            options = part.options.indices.filter { part.values.indices.contains($0) }.map { option in
                let value = part.values[option]
                return DecisionCardView.Option(
                    id: value,
                    title: part.options[option],
                    detail: nil,
                    confirmTitle: index + 1 < count ? CatWords.nextPart : part.options[option],
                    summaryVerb: "Answered",
                    run: { [weak self] in self?.answer(question, with: [value], recordedOnCard: !isOneOfSeveral) }
                )
            }
            if part.takesOwnWords {
                let thread = book.thread(holding: question.id, else: question.threadID)
                let place: ChannelPlace = (book.home(ofThread: thread) ?? kitten.map(ChannelID.of)).map(ChannelPlace.channel) ?? .activity
                secondary.append(DecisionCardView.SecondaryAction(title: CatWords.answerInWords, style: .outlined) { [weak self] in
                    self?.onOpen?(thread, place, true, nil)
                })
            }
        }
        if let open = openSecondary(book.thread(holding: question.id, else: question.threadID), in: book) {
            secondary.append(open)
        }
        title = title.isEmpty ? CatWords.unreadableQuestion : title
        let card = DecisionCardView(
            id: question.id,
            title: title,
            subtitle: sub,
            body: nil,
            footerNote: footer,
            options: options,
            picksSeveral: picksSeveral,
            multiSubmitTitle: multiSubmitTitle,
            secondaryActions: secondary
        )
        if picksSeveral, let (_, part) = part(of: question) {
            card.onSubmitMulti = { [weak self] pickedIDs in
                let ordered = part.values.filter(pickedIDs.contains)
                guard !ordered.isEmpty else { return }
                self?.answer(question, with: ordered, recordedOnCard: !isOneOfSeveral)
            }
        }
        wireFold(on: card, title: title, subtitle: sub, bodyText: nil, bodyIsCode: false, review: nil, isOneOfSeveral: isOneOfSeveral)
        return card
    }

    func card(for entry: InboxEntry, in book: ChannelBook) -> DecisionCardView {
        let kitten = book.kitten(of: entry.id)
        if let change = entry.change { return card(for: change, of: entry, by: kitten, in: book) }
        if let ask = entry.ask { return card(for: ask, of: entry, by: kitten, in: book) }
        if let choice = entry.choice { return card(for: choice, of: entry, by: kitten, in: book) }
        let title = entry.threadTitle
        let sub = subtitle(kitten, title: "", at: entry.at)
        var secondary: [DecisionCardView.SecondaryAction] = [
            DecisionCardView.SecondaryAction(title: entry.kind == .decision ? "Reply" : "Ask", style: .filled) { [weak self] in
                self?.reply(to: entry)
            },
        ]
        if entry.kind == .decision {
            secondary.append(DecisionCardView.SecondaryAction(title: "Done", style: .outlined) { [weak self] in
                self?.onAction?(.inbox(.done(entry.shown)))
            })
        }
        if let open = openSecondary(entry.threadID, in: book) { secondary.append(open) }
        let card = DecisionCardView(
            id: entry.id,
            title: title,
            subtitle: sub.isEmpty ? nil : sub,
            body: .markdown(CatWords.reportText(entry)),
            review: CatWords.reportAnswer(entry),
            footerNote: entry.repliedAt == nil ? nil : CatWords.inboxSent,
            options: [],
            secondaryActions: secondary
        )
        wireFold(on: card, title: title, subtitle: sub, bodyText: CatWords.reportText(entry), bodyIsCode: false, review: CatWords.reportAnswer(entry))
        return card
    }

    private func card(for change: ChangeRequest, of entry: InboxEntry, by kitten: Kitten?, in book: ChannelBook) -> DecisionCardView {
        let title = CatWords.changeTitle(change)
        let sub = subtitle(kitten, title: entry.threadTitle, at: entry.at)
        let bodyText = CatWords.changeCard(change, by: kitten?.name ?? "The kitten")
        let review = CatWords.changeReview(change)
        var options: [DecisionCardView.Option] = []
        if change.problem == nil {
            options.append(DecisionCardView.Option(
                id: "allow",
                title: "Allow",
                detail: "Apply this change to the settings file.",
                confirmTitle: "Allow",
                summaryVerb: "Allowed",
                run: { [weak self] in self?.onAction?(.inbox(.allow(entry.shown))) }
            ))
        }
        options.append(DecisionCardView.Option(
            id: "deny",
            title: "Deny",
            detail: "Decline this settings change.",
            confirmTitle: "Deny",
            summaryVerb: "Denied",
            run: { [weak self] in self?.onAction?(.inbox(.deny(entry.shown))) }
        ))
        options.append(DecisionCardView.Option(
            id: "ignore",
            title: CatWords.ignore,
            detail: "Dismiss this card without changing the file.",
            confirmTitle: CatWords.ignore,
            summaryVerb: "Ignored",
            run: { [weak self] in self?.onAction?(.inbox(.ignore(entry.shown))) }
        ))
        let secondary = [openSecondary(entry.threadID, in: book)].compactMap { $0 }
        let card = DecisionCardView(
            id: entry.id,
            title: title,
            subtitle: sub,
            body: .markdown(bodyText),
            review: review,
            options: options,
            secondaryActions: secondary
        )
        wireFold(on: card, title: title, subtitle: sub, bodyText: bodyText, bodyIsCode: false, review: review)
        return card
    }

    private func card(for ask: AskRequest, of entry: InboxEntry, by kitten: Kitten?, in book: ChannelBook) -> DecisionCardView {
        let title = ask.ask
        let sub = subtitle(kitten, title: entry.threadTitle, at: entry.at)
        let bodyText = CatWords.askCard(ask, decision: ask.readFromWords ? entry.text : nil, by: kitten?.name ?? "The kitten")
        let review = CatWords.askReview(ask)
        let options: [DecisionCardView.Option] = [
            DecisionCardView.Option(
                id: "allow",
                title: "Allow",
                detail: "Allow \(kitten?.name ?? "the kitten") to proceed.",
                confirmTitle: "Allow",
                summaryVerb: "Allowed",
                run: { [weak self] in self?.onAction?(.inbox(.allow(entry.shown))) }
            ),
            DecisionCardView.Option(
                id: "deny",
                title: "Deny",
                detail: "Decline this request.",
                confirmTitle: "Deny",
                summaryVerb: "Denied",
                run: { [weak self] in self?.onAction?(.inbox(.deny(entry.shown))) }
            ),
            DecisionCardView.Option(
                id: "ignore",
                title: CatWords.ignore,
                detail: "Dismiss this card.",
                confirmTitle: CatWords.ignore,
                summaryVerb: "Ignored",
                run: { [weak self] in self?.onAction?(.inbox(.ignore(entry.shown))) }
            ),
        ]
        var secondary: [DecisionCardView.SecondaryAction] = []
        if ask.readFromWords {
            secondary.append(DecisionCardView.SecondaryAction(title: "Reply", style: .outlined) { [weak self] in
                self?.reply(to: entry)
            })
        }
        if let open = openSecondary(entry.threadID, in: book) { secondary.append(open) }
        let card = DecisionCardView(
            id: entry.id,
            title: title,
            subtitle: sub,
            body: .markdown(bodyText),
            review: review,
            footerNote: CatWords.whereYourAnswerIs(entry),
            options: options,
            secondaryActions: secondary
        )
        wireFold(on: card, title: title, subtitle: sub, bodyText: bodyText, bodyIsCode: false, review: review)
        return card
    }

    private func card(for choice: ChoiceRequest, of entry: InboxEntry, by kitten: Kitten?, in book: ChannelBook) -> DecisionCardView {
        let title = choice.choose
        let sub = subtitle(kitten, title: entry.threadTitle, at: entry.at)
        let bodyText = CatWords.choiceCard(choice, by: kitten?.name ?? "The kitten")
        let review = CatWords.choiceReview(choice)
        let options = choice.options.enumerated().map { index, option in
            DecisionCardView.Option(
                id: String(index),
                title: option.label,
                detail: option.does,
                confirmTitle: option.label,
                summaryVerb: "Chose \(option.label)",
                keyNumber: index + 1,
                run: { [weak self] in self?.onAction?(.inbox(.choose(entry.shown, option: index))) }
            )
        }
        var secondary: [DecisionCardView.SecondaryAction] = [
            DecisionCardView.SecondaryAction(title: CatWords.replyWithOwnWords, style: .outlined) { [weak self] in
                self?.reply(to: entry)
            },
            DecisionCardView.SecondaryAction(title: CatWords.ignore, style: .text) { [weak self] in
                self?.onAction?(.inbox(.ignore(entry.shown)))
            },
        ]
        if let open = openSecondary(entry.threadID, in: book) { secondary.append(open) }
        let card = DecisionCardView(
            id: entry.id,
            title: title,
            subtitle: sub,
            body: .markdown(bodyText),
            review: review,
            footerNote: CatWords.whereYourAnswerIs(entry),
            options: options,
            secondaryActions: secondary
        )
        wireFold(on: card, title: title, subtitle: sub, bodyText: bodyText, bodyIsCode: false, review: review)
        return card
    }
}

enum ApprovalCardCopy {
    static func title(for request: ApprovalRequest) -> String {
        switch request.kind {
        case .command: "Run a command"
        case .fileChange: "Edit a file"
        case .fileRead: "Read a file"
        case .mcpElicitation, .permission: "Needs your approval"
        }
    }
}
