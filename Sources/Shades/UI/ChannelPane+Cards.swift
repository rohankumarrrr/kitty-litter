import AppKit
import ShadesCore

final class PartAnswers {
    var answers: [String: [[String]]] = [:]
    var picked: [String: [String]] = [:]
}

extension ChannelPane {
    func part(of question: AgentQuestion) -> (index: Int, part: AnswerForm.Part)? {
        guard let parts = question.form?.parts else { return nil }
        let index = self.parts.answers[question.id]?.count ?? 0
        return parts.indices.contains(index) ? (index, parts[index]) : nil
    }

    func answer(_ question: AgentQuestion, with answer: [String]) {
        parts.picked[question.id] = nil
        let answers = (parts.answers[question.id] ?? []) + [answer]
        if answers.count >= question.form?.parts.count ?? 1 {
            parts.answers[question.id] = nil
            onAction?(.answer(question, answers))
        } else {
            parts.answers[question.id] = answers
            rebuild(.question(question))
        }
        updateComposer()
        arrange(force: true)
    }

    private func toggle(_ value: String, of question: AgentQuestion) {
        var picked = parts.picked[question.id] ?? []
        if let at = picked.firstIndex(of: value) { picked.remove(at: at) } else { picked.append(value) }
        parts.picked[question.id] = picked
        rebuild(.question(question))
    }

    private func rebuild(_ row: ChannelRow) {
        guard let book, let index = items.firstIndex(of: .channel(row)), index >= first else { return }
        let fresh = view(for: .channel(row), in: book, among: items)
        views[index - first].removeFromSuperview()
        views[index - first] = fresh
        stack()
        attach()
    }

    private func look(_ kitten: Kitten?, in book: ChannelBook) -> ChannelSpeakerLook {
        ChannelSpeakerLook(kitten.map { .kitten($0.id) } ?? .someoneElse, in: book)
    }

    private func heading(_ kitten: Kitten?, title: String) -> String {
        kitten.map { "\($0.name) · \(ChannelBook.title(of: title, owner: $0))" } ?? title
    }

    func card(for request: ApprovalRequest, in book: ChannelBook) -> CardRowView {
        let kitten = book.kitten(of: request.id)
        var buttons = [
            CardRowView.Button(title: "Deny") { [weak self] in self?.onAction?(.approval(request, .decline)) },
            CardRowView.Button(title: "Allow") { [weak self] in self?.onAction?(.approval(request, .accept)) },
        ]
        if ApprovalPolicy.offersSessionAllow(request.kind) {
            buttons.append(CardRowView.Button(title: "Allow for this session") { [weak self] in self?.onAction?(.approval(request, .acceptForSession)) })
        }
        buttons.append(CardRowView.Button(title: CatWords.ignore) { [weak self] in self?.onAction?(.ignore(request)) })
        buttons.append(openButton(book.thread(holding: request.id, else: request.threadID), in: book))
        return CardRowView(look: look(kitten, in: book), heading: heading(kitten, title: request.threadTitle), at: request.createdAt, text: request.summary, footer: CatWords.ignoreLeavesItWaiting, buttons: buttons)
    }

    func card(for question: AgentQuestion, in book: ChannelBook) -> CardRowView {
        let kitten = book.kitten(of: question.id)
        var buttons: [CardRowView.Button] = []
        var text = question.text
        var footer = question.form == nil ? CatWords.answerInT3 : nil
        if let (index, part) = part(of: question) {
            let count = question.form?.parts.count ?? 1
            text = CatWords.part(index, of: count, part.text)
            let picked = parts.picked[question.id] ?? []
            buttons = part.options.indices.filter { part.values.indices.contains($0) }.map { option in
                let value = part.values[option]
                guard part.picksSeveral else {
                    return CardRowView.Button(title: part.options[option]) { [weak self] in self?.answer(question, with: [value]) }
                }
                return CardRowView.Button(title: part.options[option], isPicked: picked.contains(value)) { [weak self] in self?.toggle(value, of: question) }
            }
            if part.picksSeveral, !buttons.isEmpty {
                buttons.append(CardRowView.Button(title: index + 1 < count ? CatWords.nextPart : CatWords.sendPicked, isArmed: !picked.isEmpty) { [weak self] in
                    guard let self, let picked = self.parts.picked[question.id], !picked.isEmpty else { return }
                    self.answer(question, with: part.values.filter(picked.contains))
                })
                footer = CatWords.picksSeveral
            }
            if part.takesOwnWords {
                let thread = book.thread(holding: question.id, else: question.threadID)
                let place: ChannelPlace = (book.home(ofThread: thread) ?? kitten.map(ChannelID.of)).map(ChannelPlace.channel) ?? .activity
                buttons.append(CardRowView.Button(title: CatWords.answerInWords) { [weak self] in
                    self?.onOpen?(thread, place, true, nil)
                })
            }
        }
        buttons.append(openButton(book.thread(holding: question.id, else: question.threadID), in: book))
        text = text.isEmpty ? CatWords.unreadableQuestion : text
        return CardRowView(look: look(kitten, in: book), heading: heading(kitten, title: question.threadTitle), at: nil, text: text, footer: footer, buttons: buttons)
    }

    func card(for entry: InboxEntry, in book: ChannelBook) -> CardRowView {
        let kitten = book.kitten(of: entry.id)
        if let change = entry.change { return card(for: change, of: entry, by: kitten, in: book) }
        if let ask = entry.ask { return card(for: ask, of: entry, by: kitten, in: book) }
        let reply = CardRowView.Button(title: entry.kind == .decision ? "Reply" : "Ask") { [weak self] in self?.reply(to: entry) }
        var buttons = [reply]
        if entry.kind == .decision {
            buttons.append(CardRowView.Button(title: "Done") { [weak self] in self?.onAction?(.inbox(.done(id: entry.id))) })
        }
        buttons.append(openButton(entry.threadID, in: book))
        return CardRowView(
            look: look(kitten, in: book),
            heading: heading(kitten, title: entry.threadTitle),
            at: entry.at,
            text: entry.text,
            answer: entry.answer,
            footer: entry.repliedAt == nil ? nil : CatWords.inboxSent,
            buttons: buttons
        )
    }

    private func card(for change: ChangeRequest, of entry: InboxEntry, by kitten: Kitten?, in book: ChannelBook) -> CardRowView {
        var buttons = [CardRowView.Button(title: "Deny") { [weak self] in self?.onAction?(.inbox(.deny(id: entry.id))) }]
        if change.problem == nil {
            buttons.append(CardRowView.Button(title: "Allow") { [weak self] in self?.onAction?(.inbox(.allow(id: entry.id))) })
        }
        buttons.append(ignoreButton(entry))
        buttons.append(openButton(entry.threadID, in: book))
        return CardRowView(
            look: look(kitten, in: book),
            heading: heading(kitten, title: entry.threadTitle),
            at: entry.at,
            text: CatWords.changeCard(change, by: kitten?.name ?? "The kitten"),
            answer: CatWords.changeReview(change),
            buttons: buttons
        )
    }

    private func card(for ask: AskRequest, of entry: InboxEntry, by kitten: Kitten?, in book: ChannelBook) -> CardRowView {
        var buttons = [
            CardRowView.Button(title: "Deny") { [weak self] in self?.onAction?(.inbox(.deny(id: entry.id))) },
            CardRowView.Button(title: "Allow") { [weak self] in self?.onAction?(.inbox(.allow(id: entry.id))) },
        ]
        if ask.readFromWords { buttons.append(CardRowView.Button(title: "Reply") { [weak self] in self?.reply(to: entry) }) }
        buttons.append(ignoreButton(entry))
        buttons.append(openButton(entry.threadID, in: book))
        return CardRowView(
            look: look(kitten, in: book),
            heading: heading(kitten, title: entry.threadTitle),
            at: entry.at,
            text: CatWords.askCard(ask, decision: ask.readFromWords ? entry.text : nil, by: kitten?.name ?? "The kitten"),
            answer: CatWords.askReview(ask),
            footer: entry.repliedAt == nil ? nil : CatWords.inboxSent,
            buttons: buttons
        )
    }

    private func ignoreButton(_ entry: InboxEntry) -> CardRowView.Button {
        CardRowView.Button(title: CatWords.ignore) { [weak self] in self?.onAction?(.inbox(.ignore(id: entry.id))) }
    }

    private func openButton(_ threadID: String, in book: ChannelBook) -> CardRowView.Button {
        guard book.knows(thread: threadID), !(role == .thread && selection.thread == threadID) else {
            return CardRowView.Button(title: CatWords.openInT3, isWayOut: true) { [weak self] in self?.onOpenThread?(threadID) }
        }
        let place: ChannelPlace = book.home(ofThread: threadID).map(ChannelPlace.channel) ?? .activity
        return CardRowView.Button(title: CatWords.viewThread, isWayOut: true) { [weak self] in self?.onOpen?(threadID, place, false, nil) }
    }
}
