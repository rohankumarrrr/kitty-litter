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
        var isHeld = false
        var questionPart: Int?

        var isEmpty: Bool { attachments.isEmpty && !text.contains { !$0.isWhitespace } }
    }

    struct AnsweringPart: Equatable {
        var questionID: String
        var part: Int
        var isInDrawer: Bool
    }

    struct SpokenBox {
        let selection: ChannelSelection
        let target: MessageTarget
        let answering: AnsweringPart?
        var leftWith: DictationDraft?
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
        if let book, let currentBox = box(of: selection, in: book), let question = composer.questionDrawer.question {
            let targetingQuestion: Bool = if case .question = composer.target { true } else { false }
            if composer.questionDrawer.currentPartTakesWords || targetingQuestion {
                draftState.leavingQuestion = (currentBox, question.id, composer.questionDrawer.partIndex)
            }
        }
        flushDraft()
        replyingTo = nil
        composer.alsoSends = false
        composer.clearDismissedQuestions()
        if let book { parkQueue(of: box(of: selection, in: book)) }
        composer.showQuestion(nil, kittenName: "", jacket: nil)
    }

    private func parkQueue(of box: Box?) {
        guard let box, !composer.queuedMessages.isEmpty else { return }
        parkedQueues[box] = composer.queuedMessages
        composer.showQueuedMessages([])
    }

    func showParkedQueue() {
        guard let thread = selection.thread, let book, isWorking(on: thread, in: book),
              let box = box(of: selection, in: book), let parked = parkedQueues.removeValue(forKey: box)
        else { return }
        composer.showQueuedMessages(parked)
    }

    func sendParkedQueues(in book: ChannelBook) {
        for case (.thread(let id), let parked) in parkedQueues where book.knows(thread: id) && !isWorking(on: id, in: book) {
            parkedQueues[.thread(id)] = nil
            let message = ComposerQueueView.joined(parked)
            let target = MessageTarget.thread(id: id, title: book.title(ofThread: id))
            onAction?(.send(message.text, to: target, shownIn: book.home(ofThread: id) ?? .shades, alsoSent: message.alsoSent, files: message.attachments))
        }
    }

    private func isWorking(on thread: String, in book: ChannelBook) -> Bool {
        book.canStop(thread: thread) || book.threads[thread]?.isGoing == true
    }

    func replying(to entry: InboxEntry?) {
        replyingTo = entry
        updateComposer(keepingDraft: true)
        arrange(force: true)
    }

    func reply(to entry: InboxEntry) {
        let place: ChannelPlace = (book?.home(ofThread: entry.threadID) ?? book?.kitten(of: entry.id).map(ChannelID.of)).map(ChannelPlace.channel) ?? .activity
        onOpen?(entry.threadID, place, true, entry)
    }

    private final class DraftState {
        var store: DraftStore?
        var leavingQuestion: (box: Box, questionID: String, part: Int)?
        var heldQuestionPart: Int?
    }

    private static let draftStates = NSMapTable<ChannelPane, DraftState>.weakToStrongObjects()

    private var draftState: DraftState {
        if let existing = Self.draftStates.object(forKey: self) { return existing }
        let created = DraftState()
        Self.draftStates.setObject(created, forKey: self)
        return created
    }

    var draftStore: DraftStore? {
        get { Self.draftStates.object(forKey: self)?.store }
        set {
            if let newValue {
                draftState.store = newValue
                composer.onDraftChanged = { [weak self] text, _ in
                    self?.draftChanged(text)
                }
            } else {
                Self.draftStates.object(forKey: self)?.store = nil
                composer.onDraftChanged = nil
            }
        }
    }

    func draftChanged(_ text: String) {
        guard !isShowing, let book, let currentBox = box(of: selection, in: book), let target = composer.target else { return }
        if composer.questionDrawer.question != nil {
            draftState.leavingQuestion = nil
        }
        persistDraft(text: text, target: target, for: currentBox, flush: false)
    }

    func flushDraft() {
        guard let draftStore else { return }
        if let book, let currentBox = box(of: selection, in: book), let target = composer.target {
            persistDraft(text: composer.textView.string, target: target, for: currentBox, flush: true)
        } else {
            draftStore.flush()
        }
    }

    func syncMigratedDrafts(_ started: [String: String]) {
        guard !started.isEmpty else { return }
        for (topic, thread) in started {
            let box = Box.thread(thread)
            if let moved = drafts.removeValue(forKey: .thread(topic)), drafts[box] == nil {
                drafts[box] = moved
            }
            if selection.thread == topic, composer.hasDraft, let target = composer.target {
                let text = composer.textView.string
                if drafts[box] == nil {
                    drafts[box] = Draft(text: text, attachments: composer.attachments, target: target)
                }
                if let draftStore, text.contains(where: { !$0.isWhitespace }) {
                    if case .starting = target {
                        draftStore.set(SavedDraft(text: text, updatedAt: now()), for: box, flush: true)
                    } else {
                        persistDraft(text: text, target: target, for: box, flush: true)
                    }
                }
                continue
            }
            guard let draftStore, let draft = drafts[box] else { continue }
            if case .starting = draft.target {
                draftStore.set(SavedDraft(text: draft.text, updatedAt: now()), for: box, flush: true)
            } else {
                persistDraft(text: draft.text, target: draft.target, for: box, flush: true, questionPart: draft.questionPart)
            }
        }
    }

    private func activeQuestionContext(for box: Box, target: MessageTarget) -> (id: String, part: Int)? {
        let isCurrent = book.flatMap { self.box(of: selection, in: $0) } == box
        if isCurrent, let held {
            if case .question(let question) = held {
                return (question.id, draftState.heldQuestionPart ?? 0)
            }
            return nil
        }
        if isCurrent, let question = composer.questionDrawer.question {
            let targetingQuestion: Bool = if case .question = target { true } else { false }
            if composer.questionDrawer.currentPartTakesWords || targetingQuestion {
                return (question.id, composer.questionDrawer.partIndex)
            }
        }
        if let leaving = draftState.leavingQuestion, leaving.box == box {
            return (leaving.questionID, leaving.part)
        }
        if case .question(let question) = target {
            return (question.id, parts.answers[question.shown]?.count ?? 0)
        }
        return nil
    }

    private func persistDraft(text: String, target: MessageTarget, for box: Box, flush: Bool, questionPart: Int? = nil) {
        guard let draftStore else { return }
        if case .starting = target {
            if flush { draftStore.flush() }
            return
        }
        draftStore.set(savedDraft(text: text, target: target, for: box, questionPart: questionPart), for: box, flush: flush)
    }

    private func savedDraft(text: String, target: MessageTarget, for box: Box, questionPart: Int? = nil) -> SavedDraft? {
        guard text.contains(where: { !$0.isWhitespace }) else { return nil }
        if case .starting = target { return nil }
        if let questionPart, case .question(let question) = target {
            return SavedDraft(text: text, updatedAt: now(), questionID: question.id, questionPart: questionPart)
        }
        if let active = activeQuestionContext(for: box, target: target) {
            return SavedDraft(text: text, updatedAt: now(), questionID: active.id, questionPart: active.part)
        }
        switch target {
        case .router, .newThread:
            return SavedDraft(text: text, updatedAt: now())
        case .thread(_, _, let report):
            return SavedDraft(text: text, updatedAt: now(), reportID: report)
        case .question(let question):
            return SavedDraft(text: text, updatedAt: now(), questionID: question.id, questionPart: parts.answers[question.shown]?.count ?? 0)
        case .starting:
            return nil
        }
    }

    private func questionPartMatches(_ question: AgentQuestion, savedPart: Int?, in book: ChannelBook) -> Bool {
        guard book.waiting.questions.contains(where: { $0.id == question.id }) else { return false }
        let livePart = parts.answers[question.shown]?.count ?? 0
        guard (savedPart ?? 0) == livePart else { return false }
        if let form = question.form {
            return form.parts.indices.contains(livePart) && form.parts[livePart].takesOwnWords
        }
        return true
    }

    private func loadDraft(for box: Box, in book: ChannelBook) -> Draft? {
        if var memory = drafts.removeValue(forKey: box) {
            if case .question(let question) = memory.target,
               !questionPartMatches(question, savedPart: memory.questionPart, in: book) {
                memory.isHeld = true
            }
            return memory
        }
        guard let saved = draftStore?.draft(for: box) else { return nil }
        return restoredDraft(for: saved, box: box, in: book)
    }

    private func restoredDraft(for saved: SavedDraft, box: Box, in book: ChannelBook) -> Draft? {
        switch box {
        case .place(let place):
            guard let target = MessageTarget.standard(for: place, in: book) else { return nil }
            return Draft(text: saved.text, attachments: [], target: target)
        case .thread(let id):
            guard !book.talks.contains(id), book.home(ofThread: id) != .shades || book.catsWork.contains(id) || book.threads[id] != nil else { return nil }
            if case .kitten(let owner)? = book.home(ofThread: id),
               book.statuses.first(where: { $0.id == owner })?.state == .notSetUp {
                return nil
            }
            if let questionID = saved.questionID {
                if let live = book.waiting.questions.first(where: { $0.id == questionID && book.thread(holding: $0.id, else: $0.threadID) == id }) {
                    let matches = questionPartMatches(live, savedPart: saved.questionPart, in: book)
                    return Draft(text: saved.text, attachments: [], target: .question(live), isHeld: !matches, questionPart: saved.questionPart)
                }
                let hasThread = book.knows(thread: id) || book.waiting.questions.contains { book.thread(holding: $0.id, else: $0.threadID) == id }
                guard hasThread else { return nil }
                let stale = AgentQuestion(id: questionID, threadID: id, threadTitle: book.title(ofThread: id), text: "")
                return Draft(text: saved.text, attachments: [], target: .question(stale), isHeld: true, questionPart: saved.questionPart)
            }
            if let thread = book.threads[id], thread.isStarting { return nil }
            guard book.knows(thread: id) else { return nil }
            return Draft(text: saved.text, attachments: [], target: .thread(id: id, title: book.title(ofThread: id), report: saved.reportID))
        }
    }

    func swapDraft(for selection: ChannelSelection, in book: ChannelBook) -> MessageTarget? {
        if let left = box(of: self.selection, in: book) {
            if isSpoken(to: left, in: book) { spokenTo?.leftWith = composer.dictationSoFar }
            if let target = composer.target {
                let active = activeQuestionContext(for: left, target: target)
                let memoryTarget: MessageTarget = if let active,
                   let live = book.waiting.questions.first(where: { $0.id == active.id }) {
                    .question(live)
                } else {
                    target
                }
                let text = composer.typedText
                let hasDraft = text.contains { !$0.isWhitespace } || !composer.attachments.isEmpty
                let inMemory: Draft? = hasDraft ? Draft(
                    text: text,
                    attachments: composer.attachments,
                    target: memoryTarget,
                    isHeld: held != nil,
                    questionPart: active?.part
                ) : nil
                drafts[left] = inMemory
                persistDraft(text: text, target: target, for: left, flush: true, questionPart: active?.part)
            } else {
                drafts[left] = nil
                draftStore?.flush()
            }
        }
        draftState.leavingQuestion = nil
        draftState.heldQuestionPart = nil
        held = nil
        parkQueue(of: box(of: self.selection, in: book))
        let arriving = box(of: selection, in: book)
        let draft = arriving.flatMap { loadDraft(for: $0, in: book) }
        let said = arriving.flatMap { isSpoken(to: $0, in: book) ? spokenTo?.leftWith : nil }
        composer.showDraft(draft?.text ?? "", attachments: draft?.attachments ?? [], for: draft?.target, hearing: said)
        guard let draft else { return nil }
        if draft.isHeld {
            held = draft.target
            draftState.heldQuestionPart = draft.questionPart
        } else if case .starting = draft.target {
        } else if !draft.target.isStill(in: book) {
            held = draft.target
            draftState.heldQuestionPart = draft.questionPart
        }
        return draft.target
    }

    func typed() {
        if held != nil, !composer.hasDraft { updateComposer() }
        if composer.needsLayout || abs(composer.height - composer.frame.height) > Opal.line {
            arrange(force: true)
        }
    }

    func updateComposer(keepingDraft: Bool = false, typedFor restored: MessageTarget? = nil) {
        let hadTarget = composer.target != nil
        let wasStarting: Bool = if case .starting = composer.target { true } else { false }
        if composer.onAnswerQuestion == nil {
            composer.onAnswerQuestion = { [weak self] question, answers in
                guard let self else { return }
                self.parts.picked[question.shown] = nil
                self.parts.answers[question.shown] = nil
                self.onAction?(.answer(question, answers))
                self.updateComposer()
                self.arrange(force: true)
            }
        }
        var target: MessageTarget?
        if let book {
            switch role {
            case .place:
                target = MessageTarget.standard(for: selection.place, in: book)
            case .thread:
                if let thread = selection.thread {
                    target = MessageTarget.reply(in: thread, of: book, answered: parts.counts)
                    if let replyingTo, replyingTo.threadID == thread, !book.talks.contains(thread) {
                        let title = book.title(ofThread: thread)
                        target = .thread(id: thread, title: title.isEmpty ? replyingTo.threadTitle : title, report: replyingTo.id)
                    }
                }
            }
        }
        var effectiveRestored = restored
        if !hadTarget, !composer.hasDraft, target != nil, let book, let currentBox = box(of: selection, in: book),
           let loaded = loadDraft(for: currentBox, in: book) {
            composer.showDraft(loaded.text, attachments: loaded.attachments, for: loaded.target)
            if loaded.isHeld {
                held = loaded.target
                draftState.heldQuestionPart = loaded.questionPart
            } else if case .starting = loaded.target {
            } else if !loaded.target.isStill(in: book) {
                held = loaded.target
                draftState.heldQuestionPart = loaded.questionPart
            }
            effectiveRestored = loaded.target
        }
        if let spokenTo, spokenTo.selection == selection { target = spokenTo.target }
        if composer.hasDraft, let typedFor = effectiveRestored ?? (keepingDraft ? composer.target : nil), let book, typedFor.isStill(in: book) {
            if case .thread(let targetThread, _, let report?) = target,
               case .thread(let draftThread, _, _) = typedFor,
               targetThread == draftThread,
               replyingTo?.id == report {
            } else {
                target = typedFor
            }
        }
        if !composer.hasDraft {
            held = nil
            draftState.heldQuestionPart = nil
        }
        if let held { target = held }
        var replyToName = ""
        if case .thread(let id, _, _)? = target, let home = book?.home(ofThread: id) {
            replyToName = book?.name(of: home) ?? ""
        }
        var label: String?
        if case .question(let question)? = target, let part = part(of: question) { label = CatWords.answering(part.part.text) }
        if held != nil { label = CatWords.heldDraft }
        composer.isHeld = held != nil
        composer.show(target, label: label, alsoSendTo: nil, mentionable: book?.mentionable ?? [], replyToName: replyToName)
        if wasStarting, let newTarget = composer.target, let book, let currentBox = box(of: selection, in: book) {
            if case .starting = newTarget {} else if composer.textView.string.contains(where: { !$0.isWhitespace }) {
                persistDraft(text: composer.textView.string, target: newTarget, for: currentBox, flush: true)
            }
        }

        let wasWorking = composer.isWorking
        let threadStoppable = (role == .thread ? selection.thread.flatMap { book?.canStop(thread: $0) } : nil) ?? false
        let threadWorking = threadStoppable || ((role == .thread ? selection.thread.flatMap { book?.threads[$0]?.isGoing } : nil) ?? false)
        composer.onStopWorking = threadStoppable ? { [weak self] in
            guard let self, self.role == .thread, let id = self.selection.thread else { return }
            self.onAction?(.stopThread(id))
        } : nil
        composer.followUpBehavior = book?.waiting.followUpBehavior ?? .steer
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
            let existing = parts.answers[question.shown] ?? []
            composer.showQuestion(question, kittenName: kitten?.name ?? look.name, jacket: look.jacket, existingAnswers: existing)
        } else {
            composer.showQuestion(nil, kittenName: "", jacket: nil)
        }
    }

    private var answering: AnsweringPart? {
        let targeted: AgentQuestion? = if case .question(let question)? = composer.target { question } else { nil }
        let drawer = composer.questionDrawer
        if let question = drawer.question, drawer.currentPartTakesWords || targeted != nil {
            return AnsweringPart(questionID: question.id, part: drawer.partIndex, isInDrawer: true)
        }
        guard let question = targeted else { return nil }
        return AnsweringPart(questionID: question.id, part: parts.answers[question.shown]?.count ?? 0, isInDrawer: false)
    }

    func startSpeaking() {
        spokenTo = composer.target.map { SpokenBox(selection: selection, target: $0, answering: answering) }
    }

    private func isSpoken(to box: Box, in book: ChannelBook) -> Bool {
        spokenTo.flatMap { self.box(of: $0.selection, in: book) } == box
    }

    func streamDictation(_ text: String) {
        guard let spot = spokenTo, spot.selection == selection else { return }
        composer.streamDictation(text)
    }

    private func finishedElsewhere(_ text: String, for spot: SpokenBox) -> Bool {
        guard let book, let away = box(of: spot.selection, in: book), away != box(of: selection, in: book) else { return false }
        composer.clearDictationState()
        var draft = drafts[away] ?? Draft(text: "", target: spot.target, questionPart: spot.answering?.part)
        draft.text = (spot.leftWith ?? DictationDraft(typed: draft.text)).finished(with: text)
        drafts[away] = draft.isEmpty ? nil : draft
        persistDraft(text: draft.text, target: draft.target, for: away, flush: true, questionPart: draft.questionPart)
        NSSound.beep()
        return true
    }

    func finishDictation(_ text: String) {
        let spot = spokenTo
        spokenTo = nil
        if let spot, finishedElsewhere(text, for: spot) { return }
        composer.finishDictation(finalText: text)
        updateComposer(keepingDraft: true)
        arrange(force: true)
    }

    func spoke(_ text: String) {
        let spot = spokenTo
        spokenTo = nil
        if let spot, finishedElsewhere(text, for: spot) { return }
        let alternate = composer.sendsTheOtherWay
        let words = composer.takeDictation(adding: text)
        let samePart = spot?.answering == nil || spot?.answering == answering
        if samePart, spot?.selection == selection, spot?.answering?.isInDrawer == true, composer.answerDrawer(with: words) {
            updateComposer()
            arrange(force: true)
            return
        }
        guard let spot, spot.selection == selection, let book, spot.target.isReady, spot.target.isStill(in: book), samePart,
              spot.answering?.isInDrawer != true, !words.isEmpty || !composer.attachments.isEmpty
        else {
            composer.textView.string = words
            updateComposer(keepingDraft: true)
            if let book, let currentBox = box(of: selection, in: book), let target = composer.target {
                persistDraft(text: words, target: target, for: currentBox, flush: true)
            }
            arrange(force: true)
            NSSound.beep()
            return
        }
        composer.textView.string = ""
        composer.deliver(words, with: composer.takeAttachments(), to: spot.target, alternate: alternate)
        arrange(force: true)
    }

    func stopSpeaking() {
        spokenTo = nil
        composer.cancelDictation()
        updateComposer(keepingDraft: true)
        arrange(force: true)
    }
}
