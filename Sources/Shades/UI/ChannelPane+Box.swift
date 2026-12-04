import AppKit
import ShadesContext
import ShadesCore

extension ChannelPane {
    enum Box: Hashable {
        case place(ChannelPlace)
        case thread(String)
    }

    struct Draft {
        var text: String
        var attachments: [Drop] = []
        var target: MessageTarget
    }

    func shows(_ selection: ChannelSelection) -> Box? {
        switch role {
        case .place: return .place(selection.place)
        case .thread: return selection.thread.map(Box.thread)
        }
    }

    func box(of selection: ChannelSelection, in book: ChannelBook) -> Box? {
        guard role == .thread, let thread = selection.thread else { return shows(selection) }
        return .thread(book.started[thread] ?? thread)
    }

    func focusComposer() {
        guard composer.target != nil else { return }
        window?.makeKey()
        window?.makeFirstResponder(composer.textView)
    }

    func leaveThread() {
        replyingTo = nil
        composer.alsoSends = false
        composer.clearDismissedQuestions()
        composer.showQueuedMessages([])
        composer.showQuestion(nil, kittenName: "", jacket: nil)
    }

    func replying(to entry: InboxEntry?) {
        replyingTo = entry
        updateComposer(keepingDraft: true)
        arrange(force: true)
    }

    func reply(to entry: InboxEntry) {
        onOpen?(entry.threadID, .channel(book?.home(of: book?.kitten(of: entry.id)) ?? .shades), true, entry)
    }

    func swapDraft(for selection: ChannelSelection, in book: ChannelBook) -> MessageTarget? {
        if let left = box(of: self.selection, in: book) {
            drafts[left] = composer.hasDraft ? composer.target.map {
                Draft(text: composer.textView.string, attachments: composer.attachments, target: $0)
            } : nil
        }
        held = nil
        composer.showQueuedMessages([])
        let draft = box(of: selection, in: book).flatMap { drafts.removeValue(forKey: $0) }
        composer.showDraft(draft?.text ?? "", attachments: draft?.attachments ?? [])
        guard let draft else { return nil }
        if case .starting = draft.target {} else if !draft.target.isStill(in: book) { held = draft.target }
        return draft.target
    }

    func typed() {
        if held != nil, !composer.hasDraft { updateComposer() }
        if composer.needsLayout || abs(composer.height - composer.frame.height) > Opal.line {
            arrange(force: true)
        }
    }

    func updateComposer(keepingDraft: Bool = false, typedFor restored: MessageTarget? = nil) {
        if composer.onAnswerQuestion == nil {
            composer.onAnswerQuestion = { [weak self] question, answers in
                guard let self else { return }
                self.parts.picked[question.id] = nil
                self.parts.answers[question.id] = nil
                self.onAction?(.answer(question, answers))
                self.updateComposer()
                self.arrange(force: true)
            }
        }
        var target: MessageTarget?
        var also: String?
        if let book {
            switch role {
            case .place:
                target = MessageTarget.standard(for: selection.place, in: book)
            case .thread:
                if let thread = selection.thread {
                    target = MessageTarget.reply(in: thread, of: book, answered: parts.answers.mapValues(\.count))
                    if let replyingTo, replyingTo.threadID == thread, !book.talks.contains(thread) {
                        let title = book.title(ofThread: thread)
                        target = .thread(id: thread, title: title.isEmpty ? replyingTo.threadTitle : title, report: replyingTo.id)
                    }
                }
            }
        }
        if let spokenTo, spokenTo.selection == selection { target = spokenTo.target }
        if composer.hasDraft, let typedFor = restored ?? (keepingDraft ? composer.target : nil), let book, typedFor.isStill(in: book) {
            target = typedFor
        }
        if !composer.hasDraft { held = nil }
        if let held { target = held }
        var replyToName = ""
        if case .thread(let id, _, _)? = target, let home = book?.home(ofThread: id) {
            replyToName = book?.name(of: home) ?? ""
            if home != .shades {
                also = book.map { CatWords.alsoSendTo($0.name(of: home)) }
            }
        }
        var label: String?
        if case .question(let question)? = target, let part = part(of: question) { label = CatWords.answering(part.part.text) }
        if held != nil { label = CatWords.heldDraft }
        composer.isHeld = held != nil
        composer.show(target, label: label, alsoSendTo: also, mentionable: book?.mentionable ?? [], replyToName: replyToName)

        let wasWorking = composer.isWorking
        let threadWorking = (role == .thread ? selection.thread.flatMap { book?.threads[$0]?.isGoing } : nil) ?? false
        composer.isWorking = threadWorking
        if wasWorking && !threadWorking && !composer.queuedMessages.isEmpty {
            composer.flushQueuedMessages()
        }

        let pendingQuestion: AgentQuestion? = if role == .thread, replyingTo == nil, held == nil, let thread = selection.thread, let book {
            book.waiting.questions.first(where: { book.thread(holding: $0.id, else: $0.threadID) == thread && $0.form != nil })
        } else {
            nil
        }
        let showDrawer: Bool = if let question = pendingQuestion {
            if case .question(let targeted)? = target, targeted.id == question.id {
                true
            } else if composer.questionDrawer.question?.id == question.id {
                true
            } else {
                !composer.hasDraft
            }
        } else {
            false
        }
        if showDrawer, let question = pendingQuestion, let book {
            let kitten = book.kitten(of: question.id)
            let look = ChannelSpeakerLook(kitten.map { .kitten($0.id) } ?? .someoneElse, in: book)
            let existing = parts.answers[question.id] ?? []
            composer.showQuestion(question, kittenName: kitten?.name ?? look.name, jacket: look.jacket, existingAnswers: existing)
        } else {
            composer.showQuestion(nil, kittenName: "", jacket: nil)
        }
    }

    func startSpeaking() {
        spokenTo = composer.target.map { target in
            let answered = if case .question(let question) = target { parts.answers[question.id]?.count ?? 0 } else { 0 }
            return (selection, target, answered)
        }
    }

    func spoke(_ text: String) {
        let spot = spokenTo
        spokenTo = nil
        if let spot, let book, let away = box(of: spot.selection, in: book), away != box(of: selection, in: book) {
            let existing = drafts[away]
            let typed = existing?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            drafts[away] = Draft(
                text: typed.isEmpty ? text : "\(typed) \(text)",
                attachments: existing?.attachments ?? [],
                target: existing?.target ?? spot.target
            )
            NSSound.beep()
            return
        }
        let typed = composer.textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = typed.isEmpty ? text : "\(typed) \(text)"
        let samePart = if case .question(let question) = spot?.target { parts.answers[question.id]?.count ?? 0 == spot?.answered } else { true }
        guard let spot, spot.selection == selection, let book, spot.target.isReady, spot.target.isStill(in: book), samePart else {
            composer.textView.string = words
            updateComposer(keepingDraft: true)
            arrange(force: true)
            NSSound.beep()
            return
        }
        composer.textView.string = ""
        composer.onSend?(words, spot.target, composer.takeAttachments(), false)
        arrange(force: true)
    }

    func stopSpeaking() {
        spokenTo = nil
        updateComposer(keepingDraft: true)
        arrange(force: true)
    }
}
