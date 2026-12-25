import Foundation
import ShadesCore
import ShadesT3

extension AppController {
    func readDecision(_ id: String, decision: String, report: String?, of thread: AgentThread) {
        guard let asked = inbox.entries.first(where: { $0.id == id }), let kitten = kitten(of: thread),
              let words = AllowableWords(decision: decision, report: report ?? "", among: loadKittens())
        else { return }
        Task {
            guard await allowable(thread.id) == .yes,
                  let reply = await lookInto(Prompts.readDecision(decision, by: kitten.name, task: thread.title), about: thread),
                  let ask = AskRequest(reading: reply, of: words),
                  await allowable(thread.id) == .yes, inbox.attach(ask, to: asked, askedIn: thread.lastRunID)
            else { return }
            keepInbox()
            inboxChanged()
        }
    }

    private enum Allowable {
        case yes, no, cantTell
    }

    private func allowable(_ threadID: String) async -> Allowable {
        guard let thread = latestThreads.first(where: { $0.id == threadID }), ownersSeeTheScreen(of: thread) == .yes else {
            return latestThreads.first { $0.id == threadID }.map(ownersSeeTheScreen(of:)) ?? .cantTell
        }
        switch await clearOfScreenlessKittens(thread) {
        case nil: return .cantTell
        case false?: return .no
        case true?: return ownersSeeTheScreen(of: thread)
        }
    }

    private func ownersSeeTheScreen(of thread: AgentThread) -> Allowable {
        let owners = loadKittens().filter { KittenBoard.belongs(thread, to: $0) }
        if owners.isEmpty { return .cantTell }
        return owners.allSatisfy(\.seesScreen) ? .yes : .no
    }

    func takeBackReadingsOnlyYouCanAnswer() {
        let taken = inbox.entries.filter { entry in
            guard entry.ask?.readFromWords == true, let thread = latestThreads.first(where: { $0.id == entry.threadID }) else { return false }
            return ownersSeeTheScreen(of: thread) == .no
        }
        takeBack(taken)
    }

    private func takeBack(_ readings: [InboxEntry]) {
        guard !readings.isEmpty else { return }
        for entry in readings { inbox.takeBackReading(of: entry.id) }
        keepInbox()
        inboxChanged()
    }

    func allowAsk(_ card: ShownCard) {
        guard let entry = entry(showing: card) else { return }
        guard entry.ask?.readFromWords == true else { return answerAsk(card, .allowed) }
        whileAnswering(card) { [self] in
            switch await allowable(entry.threadID) {
            case .cantTell:
                if self.entry(showing: card) != nil { inbox.answerDidntGo(entry.id, at: now()) }
                keepInbox()
                return CatWords.cantAllowYet
            case .no:
                takeBack([entry])
                return CatWords.allowNeedsYourWords
            case .yes:
                return await tell(card, because: .allowed) { $0.ask.map { Prompts.askAnswered($0, .allowed) } }
            }
        }
    }

    func answerAsk(_ card: ShownCard, _ outcome: Prompts.AskOutcome) {
        whileAnswering(card) { [self] in
            await tell(card, because: outcome == .denied ? .denied : .allowed) { $0.ask.map { Prompts.askAnswered($0, outcome) } }
        }
    }

    func answerChoice(_ card: ShownCard, option index: Int) {
        guard let choice = entry(showing: card)?.choice, choice.options.indices.contains(index) else { return }
        whileAnswering(card) { [self] in
            await tell(card, because: .chosen) { $0.choice.map { Prompts.choiceAnswered($0, option: index) } }
        }
    }

    func entry(showing card: ShownCard) -> InboxEntry? {
        inbox.entries.first { $0.id == card.id && $0.shown == card }
    }

    func idea(showing card: ShownCard) -> IdeaEntry? {
        inbox.ideas.first { $0.id == card.id && $0.shown == card }
    }

    private func whileAnswering(_ card: ShownCard, _ send: @escaping () async -> String?) {
        guard entry(showing: card) != nil, inFlightAnswers.insert(card.id).inserted else { return }
        inboxChanged()
        forwardTask = Task {
            let problem = await send()
            inFlightAnswers.remove(card.id)
            inboxChanged()
            if let problem { say(problem) }
        }
    }

    private func tell(_ card: ShownCard, because exit: WaitingVisit.Exit, _ words: (InboxEntry) -> String?) async -> String? {
        guard let entry = entry(showing: card) else { return CatWords.changedSince }
        guard let text = words(entry), let answer = CardAnswer(text, pressed: card, on: entry) else { return nil }
        let sent = await send(answer, on: entry.choice) { [weak self] in await self?.entry(showing: card) != nil }
        guard inbox.stillAsks(entry) else { return sent.words }
        switch sent {
        case .took: inbox.remove(entry.id, because: exit, at: now())
        case .stood(let button):
            stood[entry.id] = Waiting.Stood(threadID: entry.threadID, button: button)
            inbox.remove(entry.id, because: Self.exit(for: button, on: entry), at: now())
        case .changed: readAgain(entry.threadID)
        case .cantTell: break
        case .failed: inbox.answerDidntGo(entry.id, at: now())
        }
        keepInbox()
        return sent.words
    }

    private func readAgain(_ threadID: String) {
        looks[threadID] = nil
        lookForRequests()
    }

    private static func exit(for button: PressedButton?, on entry: InboxEntry) -> WaitingVisit.Exit {
        if entry.choice != nil { return .chosen }
        if button == .allow { return .allowed }
        return button == .deny ? .denied : .replied
    }

    private enum Sent {
        case took, stood(PressedButton?), changed, cantTell, failed(Error)

        var problem: Error? {
            if case .failed(let error) = self { return error }
            return nil
        }

        var words: String? {
            switch self {
            case .took, .stood: nil
            case .changed: CatWords.changedSince
            case .cantTell: CatWords.cantTellIfItWaits
            case .failed(let error): CatWords.problem(error, while: .agents)
            }
        }
    }

    private func send(_ answer: CardAnswer, on choice: ChoiceRequest? = nil, unasked: Bool = false, whileShown isShown: @escaping @Sendable () async -> Bool) async -> Sent {
        let (id, threadID) = (answer.request, answer.threadID)
        let lastTry = answerWrites[id].flatMap { inbox.isExpectingAppWrite(to: threadID, at: $0) ? $0 : nil }
        let writeAt = lastTry ?? now()
        inbox.appWillWrite(to: threadID, at: writeAt)
        answerWrites[id] = writeAt
        do {
            let refused = RefusedTries(last: inbox.triesRefused(of: id)) { [weak self] in await self?.keepRefusedTry($0, of: id) }
            let taken = try await backend.answer(answer, after: refused, behavior: settings.followUpBehavior, whileShown: isShown)
            answerWrites[id] = nil
            if taken == .yours { return .took }
            if lastTry == nil || taken == .changed { inbox.appDidntWrite(to: threadID, at: writeAt) }
            guard case .another(let note) = taken else { return taken == .changed ? .changed : .cantTell }
            let button = PressedButton(in: note, on: choice)
            say(CatWords.stood(button), threadID: unasked ? threadID : nil, unasked: unasked)
            return .stood(button)
        } catch {
            if Self.isRefusal(error) || (lastTry == nil && !Self.mayHaveArrived(error)) {
                answerWrites[id] = nil
                inbox.appDidntWrite(to: threadID, at: writeAt)
            }
            return .failed(error)
        }
    }

    private func keepRefusedTry(_ number: Int, of request: String) {
        inbox.refusedTry(number, of: request)
        keepInbox()
    }

    func tellOrKeep(_ text: String, on card: String, answering requests: [(id: String, thread: String)]) async {
        let answers = requests.map { id, thread in
            UnsentAnswer(
                id: id, threadID: thread, text: text, at: now(),
                isOnServer: latestThreads.first { $0.id == thread }.map { $0.machine == .server } ?? inbox.threadsOnServer.contains(thread)
            )
        }
        inbox.keepUnsent(answers)
        keepInbox()
        var refusal: Error?
        var isKept = false
        var isUnclear = false
        for answer in answers {
            switch await sendKept(answer) {
            case .stood(let button):
                stood[card] = Waiting.Stood(threadID: answer.threadID, button: button)
                inboxChanged()
            case .failed(let problem) where Self.isRefusal(problem): refusal = problem
            case .failed: isKept = true
            case .changed, .cantTell: isUnclear = true
            case .took, nil: break
            }
        }
        let words = [
            refusal.map { CatWords.problem($0, while: .agents) },
            isUnclear ? CatWords.cantTellIfItWaits : nil,
            isKept ? CatWords.willTellItLater : nil,
        ].compactMap { $0 }
        guard !words.isEmpty else { return }
        say(words.joined(separator: " "))
        sendUnsentAnswers(after: unsentAnswersWait)
    }

    func sendUnsentAnswers(after wait: TimeInterval = 0) {
        guard !inbox.unsentAnswers.isEmpty, unsentTask == nil else { return }
        unsentTask = Task { [weak self] in
            var wait = wait
            while true {
                if wait > 0 { do { try await Task.sleep(for: .seconds(wait)) } catch { return } }
                guard let self, !Task.isCancelled else { return }
                for answer in self.inbox.unsentAnswers {
                    switch await self.sendKept(answer, unasked: true) {
                    case .changed, .cantTell: self.say(CatWords.cantTellIfItWaits, threadID: answer.threadID, unasked: true)
                    case .failed(let problem) where Self.isRefusal(problem): self.say(CatWords.answerTurnedDown, threadID: answer.threadID, unasked: true)
                    case .failed, .took, .stood, nil: continue
                    }
                }
                guard !self.inbox.unsentAnswers.isEmpty else {
                    self.unsentTask = nil
                    return
                }
                wait = self.unsentAnswersWait
            }
        }
    }

    private func sendKept(_ answer: UnsentAnswer, unasked: Bool = false) async -> Sent? {
        guard inFlightKeptAnswers.insert(answer.id).inserted else { return nil }
        defer { inFlightKeptAnswers.remove(answer.id) }
        let sent = await send(CardAnswer(carriedOut: answer), unasked: unasked) { true }
        if sent.problem.map(Self.isRefusal) ?? true {
            inbox.sentAtLast(answer)
            keepInbox()
        }
        return sent
    }

    private static func isRefusal(_ error: Error) -> Bool {
        if case T3Error.rejected = error { return true }
        return error is ScreenStaysOnThisMac
    }

    private static func mayHaveArrived(_ error: Error) -> Bool {
        switch error {
        case T3Error.connectionLost, T3Error.timedOut: return true
        default: return (error as? ServerOutOfReach)?.mayHaveArrived ?? false
        }
    }

    func answerIdea(_ card: ShownCard, _ outcome: Prompts.IdeaOutcome) {
        guard !inFlightIdeas.contains(card.id), let entry = idea(showing: card) else { return }
        if outcome == .no {
            inbox.removeIdea(entry.id, suppressForDays: true, at: now())
            keepInbox()
            inboxChanged()
            forwardTask = Task { await tellOrKeep(Prompts.ideaAnswered(entry.idea, .no), on: entry.id, answering: [(entry.request, entry.threadID)]) }
            return
        }
        guard let answer = CardAnswer(Prompts.ideaAnswered(entry.idea, outcome), pressed: card, on: entry) else { return }
        inFlightIdeas.insert(entry.id)
        inboxChanged()
        forwardTask = Task { await tellIdea(entry, answer) }
    }

    private func tellIdea(_ entry: IdeaEntry, _ answer: CardAnswer) async {
        let card = entry.shown
        let sent = await send(answer) { [weak self] in await self?.idea(showing: card) != nil }
        inFlightIdeas.remove(entry.id)
        if idea(showing: card) != nil {
            switch sent {
            case .took: inbox.removeIdea(entry.id, suppressForDays: false, at: now())
            case .stood(let button):
                stood[entry.id] = Waiting.Stood(threadID: entry.threadID, button: button)
                inbox.removeIdea(entry.id, suppressForDays: button == .no, at: now())
            case .changed: readAgain(entry.threadID)
            case .cantTell, .failed: break
            }
        }
        keepInbox()
        inboxChanged()
        if let words = sent.words { say(words) }
    }
}
