import Foundation
import ShadesCore

extension AppController {
    static let reviewTitle = "Shades review:"

    var settingsFiles: SettingsFiles {
        SettingsFiles(home: home, kittenFolders: loadKittens().map(\.folder))
    }

    func readable(_ report: String?) -> String? {
        report.map {
            ChangeRequests.withoutBlocks(
                $0,
                saying: Prompts.changeCardLine,
                withdrawn: Prompts.withdrawnLine,
                needsMac: Prompts.needsMacLine,
                idea: Prompts.ideaCardLine,
                unreadable: Prompts.unreadableLine
            )
        }
    }

    func lookForRequests() {
        let due = watch.threads.filter { looks[$0.id] != RunLook($0) && !hiddenThreads.contains($0.id) && inbox.mayHoldMissingRequests($0, at: now(), lastRan: lastRan) }
        guard !due.isEmpty else { return }
        let kittens = loadKittens()
        for thread in due {
            looks[thread.id] = RunLook(thread)
            if kittens.contains(where: { KittenBoard.belongs(thread, to: $0) }) {
                fileRequests(of: thread)
            } else {
                notKittens.insert(thread.id)
            }
        }
    }

    func fileRequests(of thread: AgentThread) {
        let earlier = changeFiling[thread.id]
        changeFiling[thread.id] = Task {
            try? await Task.sleep(nanoseconds: UInt64(reportDelay * 1_000_000_000))
            await earlier?.value
            guard let ended = try? await backend.endedRuns(of: thread), let kitten = kitten(of: thread) else {
                looks[thread.id] = nil
                return
            }
            let answered = ended.flatMap(\.answers).filter { answer in
                guard let text = answer.text else { return false }
                return inbox.settle(answer.id, in: thread.id, saidNo: PressedButton(in: text) == .no, at: now(), title: title(ofThread:))
            }
            if !answered.isEmpty {
                keepInbox()
                inboxChanged()
            }
            let runs = inbox.missingRequests(in: ended, at: now())
            guard !runs.isEmpty else { return }
            _ = await launcher(of: thread)
            var asked: [Asked] = []
            var proposed: [[IdeaEntry]] = []
            for run in runs {
                asked.append(await changeRequests(in: run, of: thread, by: kitten))
                proposed.append(await ideaRequests(in: run, of: thread, by: kitten))
            }
            let coming: ComingHere?
            do {
                coming = try await comingHere(in: runs, of: thread)
            } catch {
                looks[thread.id] = nil
                return
            }
            var sendingBack: (Asked, at: Date)?
            for ((run, found), ideas) in zip(zip(runs, asked), proposed) {
                withdrawRequests(in: run.report, of: thread)
                var cards = found.cards
                let at = now()
                if inbox.sendsBack(run, of: thread.id, unreadable: !found.unreadable.isEmpty, at: at) {
                    sendingBack = (found, at)
                } else {
                    cards += found.unreadable.map(\.card)
                }
                cards.forEach { inbox.ask($0, startedBy: starter(of: thread), held: thread.turnEnded, title: title(ofThread:)) }
                ideas.forEach { _ = inbox.fileIdea($0, at: now()) }
                inbox.filedRequests(of: run, at: now())
            }
            if let coming { inbox.sentToServer.take(coming.move) }
            keepInbox()
            inboxChanged()
            if let (found, at) = sendingBack { await sendBack(found, to: thread, at: at) }
            if let coming { await bringHere(coming) }
        }
    }

    private struct Asked {
        var cards: [InboxEntry] = []
        var unreadable: [(problem: ChangeRequests.Problem, card: InboxEntry)] = []
    }

    private func sendBack(_ found: Asked, to thread: AgentThread, at sentAt: Date) async {
        inbox.appWillWrite(to: thread.id, at: sentAt)
        do {
            try await backend.deliver(threadID: thread.id, text: Prompts.sentBack(found.unreadable.map(\.problem)))
        } catch {
            inbox.appDidntWrite(to: thread.id, at: sentAt)
            inbox.didntSendBack(to: thread.id, at: sentAt)
            found.unreadable.forEach { inbox.ask($0.card, startedBy: starter(of: thread), held: thread.turnEnded, title: title(ofThread:)) }
            keepInbox()
            inboxChanged()
        }
    }

    private func withdrawRequests(in report: String?, of thread: AgentThread) {
        let withdrawn = ChangeRequests.withdrawals(in: report ?? "")
        guard !withdrawn.isEmpty else { return }
        let files = settingsFiles
        for asked in withdrawn {
            inbox.withdraw(asked, file: files.shown(listed: asked), by: thread.id, at: now(), title: title(ofThread:))
        }
    }

    func title(ofThread id: String) -> String? {
        latestThreads.first { $0.id == id }?.title
    }

    func retireStaleChanges() {
        let waiting = inbox.entries.filter { $0.change?.problem == nil && $0.change?.file.isEmpty == false }
        guard !waiting.isEmpty else { return }
        let files = settingsFiles
        let before = inbox.entries
        for entry in waiting {
            guard var change = entry.change, let staleness = files.staleness(of: change) else { continue }
            switch staleness {
            case .alreadyMade:
                inbox.remove(entry.id, because: .alreadyMade, at: now())
            case .cantBeMade(let reason):
                change.problem = reason
                inbox.cantBeMade(entry.id, because: reason, row: CatWords.changeRow(change))
            }
        }
        guard inbox.entries != before else { return }
        keepInbox()
        inboxChanged()
    }

    private func changeRequests(in run: EndedRun, of thread: AgentThread, by kitten: Kitten) async -> Asked {
        let blocks = ChangeRequests.cards(in: run.report ?? "")
        guard !blocks.isEmpty else { return Asked() }
        let files = settingsFiles
        var asked = Asked()
        for found in blocks {
            let entry = { (idPrefix: String, text: String, change: ChangeRequest?, ask: AskRequest?, choice: ChoiceRequest?) in
                InboxEntry(id: "\(idPrefix)-\(UUID().uuidString)", kind: .decision, text: text, threadID: thread.id, threadTitle: thread.title, at: self.now(), change: change, ask: ask, choice: choice, askedIn: run.id)
            }
            switch found {
            case .success(.change(var request)) where thread.machine == .server:
                request.problem = CatWords.changeIsOnTheServer
                asked.cards.append(entry("change", CatWords.changeRow(request), request, nil, nil))
            case .success(.change(let request)):
                var change = files.check(request)
                if change.problem == nil, let prompt = Prompts.reviewChange(change, by: kitten.name, now: files.current(change)) {
                    change.review = await lookInto(prompt, about: thread, named: change.file)
                }
                asked.cards.append(entry("change", CatWords.changeRow(change), change, nil, nil))
            case .success(.ask(var ask)):
                ask.review = await lookInto(Prompts.reviewAsk(ask, by: kitten.name, task: thread.title), about: thread)
                asked.cards.append(entry("change", CatWords.askRow(ask, by: kitten.name), nil, ask, nil))
            case .success(.choose(var choice)):
                choice.review = await lookInto(Prompts.reviewChoice(choice, by: kitten.name, task: thread.title), about: thread)
                asked.cards.append(entry("choice", CatWords.choiceRow(choice, by: kitten.name), nil, nil, choice))
            case .failure(let problem):
                let change = ChangeRequest(unreadable: problem)
                asked.unreadable.append((problem, entry("change", CatWords.changeRow(change), change, nil, nil)))
            case .success(.idea), .success(.withdraw), .success(.needsMac):
                break
            }
        }
        return asked
    }

    private func ideaRequests(in run: EndedRun, of thread: AgentThread, by kitten: Kitten) async -> [IdeaEntry] {
        let proposed = ChangeRequests.ideas(in: run.report ?? "")
        guard !proposed.isEmpty else { return [] }
        var entries: [IdeaEntry] = []
        var seen = Set(inbox.ideas.filter { $0.ownerKey == kitten.id && $0.threadID != thread.id }.map { IdeaRequest.fingerprint(of: $0.idea.idea) })
        let current = now()
        for var idea in proposed {
            let fp = IdeaRequest.fingerprint(of: idea.idea)
            guard !fp.isEmpty, seen.insert(fp).inserted else { continue }
            guard !inbox.isIdeaSuppressed(idea.idea, by: kitten.id, at: current) else { continue }
            idea.review = await lookInto(Prompts.reviewIdea(idea, by: kitten.name, task: thread.title), about: thread)
            entries.append(IdeaEntry(
                id: "idea-\(UUID().uuidString)",
                idea: idea,
                threadID: thread.id,
                threadTitle: thread.title,
                kittenID: kitten.id,
                at: now(),
                askedIn: run.id
            ))
        }
        return entries
    }

    func lookInto(_ prompt: String, about thread: AgentThread, named subject: String? = nil, by model: ModelChoice? = nil) async -> String? {
        guard mayRead(thread, by: kitten(of: thread)) else { return nil }
        let said = await firstOf(seconds: reviewTimeout) { [self] () -> String? in
            guard let (chosen, projectID) = try? await frontDoor(for: model) else { return nil }
            return await summarize(AgentPrompt(
                title: String("\(Self.reviewTitle) \(subject ?? thread.title)".prefix(80)),
                text: prompt,
                model: chosen,
                runtimeMode: .approvalRequired,
                projectID: projectID
            ))
        }
        return said ?? nil
    }

    func allow(_ card: ShownCard) {
        guard let entry = entry(showing: card) else { return }
        if entry.change != nil { allowChange(entry) } else if entry.ask != nil { allowAsk(card) }
    }

    func deny(_ card: ShownCard) {
        guard let entry = entry(showing: card) else { return }
        if entry.change != nil { answer(entry, .denied) } else if entry.ask != nil { answerAsk(card, .denied) }
    }

    private func allowChange(_ entry: InboxEntry) {
        guard let change = entry.change, change.problem == nil else { return }
        do {
            try settingsFiles.apply(change)
            answer(entry, .made)
            if stage.isKittensVisible { stage.showKittens(kittenStatuses) }
            retireStaleChanges()
        } catch {
            let reason = (error as? ChangeRequests.Problem)?.reason ?? error.localizedDescription
            say(CatWords.changeFailed(reason))
            answer(entry, .failed(reason))
        }
    }

    private func answer(_ entry: InboxEntry, _ outcome: Prompts.ChangeOutcome) {
        guard let change = entry.change else { return }
        inbox.remove(entry.id, because: outcome == .denied ? .denied : .allowed, at: now())
        keepInbox()
        inboxChanged()
        forwardTask = Task { await tellOrKeep(Prompts.changeAnswered(change, outcome), on: entry.id, answering: entry.requests) }
    }
}
