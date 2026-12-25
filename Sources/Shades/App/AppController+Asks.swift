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

    func allowAsk(_ entry: InboxEntry) {
        guard entry.ask?.readFromWords == true else { return answerAsk(entry, .allowed) }
        whileAnswering(entry) { [self] in
            switch await allowable(entry.threadID) {
            case .cantTell:
                inbox.answerDidntGo(entry.id, at: now())
                keepInbox()
                return CatWords.cantAllowYet
            case .no:
                takeBack([entry])
                return CatWords.allowNeedsYourWords
            case .yes:
                guard inbox.entries.contains(where: { $0.id == entry.id && $0.ask == entry.ask }), let ask = entry.ask else { return nil }
                return await tell(entry, Prompts.askAnswered(ask, .allowed), because: .allowed)
            }
        }
    }

    func answerAsk(_ entry: InboxEntry, _ outcome: Prompts.AskOutcome) {
        guard let ask = entry.ask else { return }
        whileAnswering(entry) { [self] in await tell(entry, Prompts.askAnswered(ask, outcome), because: outcome == .denied ? .denied : .allowed) }
    }

    func answerChoice(_ id: String, option index: Int) {
        guard let entry = inbox.entries.first(where: { $0.id == id }),
              let choice = entry.choice,
              choice.options.indices.contains(index)
        else { return }
        whileAnswering(entry) { [self] in await tell(entry, Prompts.choiceAnswered(choice, option: index), because: .chosen) }
    }

    private func whileAnswering(_ entry: InboxEntry, _ send: @escaping () async -> String?) {
        guard inbox.entries.contains(where: { $0.id == entry.id }), inFlightAnswers.insert(entry.id).inserted else { return }
        inboxChanged()
        forwardTask = Task {
            let problem = await send()
            inFlightAnswers.remove(entry.id)
            inboxChanged()
            if let problem { say(problem) }
        }
    }

    private func tell(_ entry: InboxEntry, _ text: String, because exit: WaitingVisit.Exit) async -> String? {
        guard let request = entry.request else { return nil }
        let problem = await send(text, to: entry.threadID, as: request)
        guard inbox.stillAsks(entry) else { return problem.map { CatWords.problem($0, while: .agents) } }
        if problem == nil {
            inbox.remove(entry.id, because: exit, at: now())
        } else {
            inbox.answerDidntGo(entry.id, at: now())
        }
        keepInbox()
        return problem.map { CatWords.problem($0, while: .agents) }
    }

    private func send(_ text: String, to threadID: String, as id: String, unasked: Bool = false) async -> Error? {
        let lastTry = answerWrites[id].flatMap { inbox.isExpectingAppWrite(to: threadID, at: $0) ? $0 : nil }
        let writeAt = lastTry ?? now()
        inbox.appWillWrite(to: threadID, at: writeAt)
        answerWrites[id] = writeAt
        do {
            let isTheOneItTook = try await backend.answer(request: id, in: threadID, text: text, behavior: settings.followUpBehavior)
            answerWrites[id] = nil
            guard !isTheOneItTook else { return nil }
            if lastTry == nil { inbox.appDidntWrite(to: threadID, at: writeAt) }
            say(CatWords.answeredAlready, threadID: unasked ? threadID : nil, unasked: unasked)
            return nil
        } catch {
            if Self.isRefusal(error) || (lastTry == nil && !Self.mayHaveArrived(error)) {
                answerWrites[id] = nil
                inbox.appDidntWrite(to: threadID, at: writeAt)
            }
            return error
        }
    }

    func tellOrKeep(_ text: String, answering requests: [(id: String, thread: String)]) async {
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
        for answer in answers {
            guard let problem = await sendKept(answer) else { continue }
            if Self.isRefusal(problem) { refusal = problem } else { isKept = true }
        }
        let words = [refusal.map { CatWords.problem($0, while: .agents) }, isKept ? CatWords.willTellItLater : nil].compactMap { $0 }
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
                    guard let problem = await self.sendKept(answer, unasked: true), Self.isRefusal(problem) else { continue }
                    self.say(CatWords.answerTurnedDown, threadID: answer.threadID, unasked: true)
                }
                guard !self.inbox.unsentAnswers.isEmpty else {
                    self.unsentTask = nil
                    return
                }
                wait = self.unsentAnswersWait
            }
        }
    }

    private func sendKept(_ answer: UnsentAnswer, unasked: Bool = false) async -> Error? {
        guard inFlightKeptAnswers.insert(answer.id).inserted else { return nil }
        defer { inFlightKeptAnswers.remove(answer.id) }
        let problem = await send(answer.text, to: answer.threadID, as: answer.id, unasked: unasked)
        if problem.map(Self.isRefusal) ?? true {
            inbox.sentAtLast(answer)
            keepInbox()
        }
        return problem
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

    func answerIdea(_ id: String, _ outcome: Prompts.IdeaOutcome) {
        guard !inFlightIdeas.contains(id), let entry = inbox.ideas.first(where: { $0.id == id }) else { return }
        if outcome == .no {
            inbox.removeIdea(entry.id, suppressForDays: true, at: now())
            keepInbox()
            inboxChanged()
            forwardTask = Task { await tellOrKeep(Prompts.ideaAnswered(entry.idea, .no), answering: [(entry.request, entry.threadID)]) }
            return
        }
        inFlightIdeas.insert(entry.id)
        inboxChanged()
        forwardTask = Task { await tellIdea(entry, outcome) }
    }

    private func tellIdea(_ entry: IdeaEntry, _ outcome: Prompts.IdeaOutcome) async {
        let text = Prompts.ideaAnswered(entry.idea, outcome)
        let problem = await send(text, to: entry.threadID, as: entry.request)
        inFlightIdeas.remove(entry.id)
        if problem == nil { inbox.removeIdea(entry.id, suppressForDays: false, at: now()) }
        keepInbox()
        inboxChanged()
        if let problem { say(CatWords.problem(problem, while: .agents)) }
    }
}
