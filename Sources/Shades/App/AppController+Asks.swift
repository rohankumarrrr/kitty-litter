import Foundation
import ShadesCore

extension AppController {
    func readDecision(_ id: String, decision: String, report: String?, of thread: AgentThread) {
        guard let asked = inbox.entries.first(where: { $0.id == id }), let kitten = kitten(of: thread),
              let words = AllowableWords(decision: decision, report: report ?? "", among: loadKittens())
        else { return }
        Task {
            guard await allowable(thread.id) == .yes,
                  let reply = await lookInto(Prompts.readDecision(decision, by: kitten.name, task: thread.title), about: thread),
                  let ask = AskRequest(reading: reply, of: words),
                  await allowable(thread.id) == .yes, inbox.attach(ask, to: asked)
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
        let isClear = await isClearOfScreenlessKittens(thread)
        return isClear ? ownersSeeTheScreen(of: thread) : .no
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
        forwardTask = Task {
            switch await allowable(entry.threadID) {
            case .cantTell:
                say(CatWords.cantAllowYet)
            case .no:
                takeBack([entry])
                say(CatWords.allowNeedsYourWords)
            case .yes:
                guard inbox.entries.contains(entry), let ask = entry.ask else { return }
                takeAnswered(entry, .allowed)
                await tell(entry.threadID, ask, .allowed)
            }
        }
    }

    func answerAsk(_ entry: InboxEntry, _ outcome: Prompts.AskOutcome) {
        guard let ask = entry.ask else { return }
        takeAnswered(entry, outcome)
        forwardTask = Task { await tell(entry.threadID, ask, outcome) }
    }

    func answerChoice(_ id: String, option index: Int) {
        guard let entry = inbox.entries.first(where: { $0.id == id }),
              let choice = entry.choice,
              choice.options.indices.contains(index)
        else { return }
        forwardTask = Task { await tellChoice(entry, choice, option: index) }
    }

    private func tellChoice(_ entry: InboxEntry, _ choice: ChoiceRequest, option index: Int) async {
        var accepted = false
        @MainActor
        func finishAccepted() {
            guard !accepted else { return }
            accepted = true
            inbox.remove(entry.id, because: .chosen, at: now())
            keepInbox()
            inboxChanged()
        }
        let writeAt = now()
        do {
            inbox.appWillWrite(to: entry.threadID, at: writeAt)
            for try await _ in backend.forward(threadID: entry.threadID, text: Prompts.choiceAnswered(choice, option: index), attachments: [], behavior: settings.followUpBehavior) {
                finishAccepted()
            }
            finishAccepted()
        } catch {
            if accepted { return }
            inbox.appDidntWrite(to: entry.threadID, at: writeAt)
            say(CatWords.problem(error, while: .agents))
        }
    }

    func answerIdea(_ id: String, _ outcome: Prompts.IdeaOutcome) {
        guard !inFlightIdeas.contains(id), let entry = inbox.ideas.first(where: { $0.id == id }) else { return }
        if outcome == .no {
            inbox.removeIdea(entry.id, suppressForDays: true, at: now())
            keepInbox()
            inboxChanged()
            forwardTask = Task {
                let writeAt = now()
                inbox.appWillWrite(to: entry.threadID, at: writeAt)
                do {
                    for try await _ in backend.forward(threadID: entry.threadID, text: Prompts.ideaAnswered(entry.idea, .no), attachments: [], behavior: settings.followUpBehavior) {}
                } catch {
                    inbox.appDidntWrite(to: entry.threadID, at: writeAt)
                }
            }
            return
        }
        inFlightIdeas.insert(entry.id)
        inboxChanged()
        forwardTask = Task { await tellIdea(entry, outcome) }
    }

    private func tellIdea(_ entry: IdeaEntry, _ outcome: Prompts.IdeaOutcome) async {
        var accepted = false
        @MainActor
        func finishAccepted() {
            guard !accepted else { return }
            accepted = true
            inFlightIdeas.remove(entry.id)
            inbox.removeIdea(entry.id, suppressForDays: false, at: now())
            keepInbox()
            inboxChanged()
        }
        let writeAt = now()
        do {
            inbox.appWillWrite(to: entry.threadID, at: writeAt)
            for try await _ in backend.forward(threadID: entry.threadID, text: Prompts.ideaAnswered(entry.idea, outcome), attachments: [], behavior: settings.followUpBehavior) {
                finishAccepted()
            }
            finishAccepted()
        } catch {
            if accepted { return }
            inFlightIdeas.remove(entry.id)
            inbox.appDidntWrite(to: entry.threadID, at: writeAt)
            inboxChanged()
            say(CatWords.problem(error, while: .agents))
        }
    }

    private func takeAnswered(_ entry: InboxEntry, _ outcome: Prompts.AskOutcome) {
        inbox.remove(entry.id, because: outcome == .denied ? .denied : .allowed, at: now())
        keepInbox()
        inboxChanged()
    }

    private func tell(_ threadID: String, _ ask: AskRequest, _ outcome: Prompts.AskOutcome) async {
        do {
            inbox.appWillWrite(to: threadID, at: now())
            for try await _ in backend.forward(threadID: threadID, text: Prompts.askAnswered(ask, outcome), attachments: [], behavior: settings.followUpBehavior) {}
        } catch {
            say(CatWords.problem(error, while: .agents))
        }
    }
}
