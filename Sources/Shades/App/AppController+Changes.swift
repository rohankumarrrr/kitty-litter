import Foundation
import ShadesCore

extension AppController {
    static let reviewTitle = "Shades review:"

    var settingsFiles: SettingsFiles {
        SettingsFiles(home: home, kittenFolders: loadKittens().map(\.folder))
    }

    func readable(_ report: String?) -> String? {
        report.map { ChangeRequests.withoutBlocks($0, saying: Prompts.changeCardLine, withdrawn: Prompts.withdrawnLine, needsMac: Prompts.needsMacLine) }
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
            let runs = inbox.missingRequests(in: ended, at: now())
            guard !runs.isEmpty else { return }
            _ = await launcher(of: thread)
            var asked: [[InboxEntry]] = []
            for run in runs { asked.append(await changeRequests(in: run.report, of: thread, by: kitten)) }
            var said: [Exchange] = []
            if thread.machine == .server, runs.contains(where: { ChangeRequests.needsMac(in: $0.report) }) {
                guard let read = await backend.exchanges(threadID: thread.id) else {
                    looks[thread.id] = nil
                    return
                }
                said = read
            }
            var coming: (move: SentToServer.Move, kitten: Kitten)?
            for (run, cards) in zip(runs, asked) {
                withdrawRequests(in: run.report, of: thread)
                cards.forEach { inbox.ask($0, startedBy: starter(of: thread), held: thread.turnEnded, title: title(ofThread:)) }
                inbox.filedRequests(of: run, at: now())
                if let found = moveHere(of: run, in: thread, said: said) {
                    inbox.bringHere(found.move, at: now())
                    coming = found
                }
            }
            keepInbox()
            inboxChanged()
            if let coming { await bringHere(coming.move, coming.kitten) }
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

    private func changeRequests(in report: String?, of thread: AgentThread, by kitten: Kitten) async -> [InboxEntry] {
        let asked = ChangeRequests.cards(in: report ?? "")
        guard !asked.isEmpty else { return [] }
        let files = settingsFiles
        var entries: [InboxEntry] = []
        for found in asked {
            let entry = { (text: String, change: ChangeRequest?, ask: AskRequest?) in
                InboxEntry(id: "change-\(UUID().uuidString)", kind: .decision, text: text, threadID: thread.id, threadTitle: thread.title, at: self.now(), change: change, ask: ask)
            }
            switch found {
            case .success(.change(var request)) where thread.machine == .server:
                request.problem = CatWords.changeIsOnTheServer
                entries.append(entry(CatWords.changeRow(request), request, nil))
            case .success(.change(let request)):
                var change = files.check(request)
                if change.problem == nil {
                    change.review = await lookInto(Prompts.reviewChange(change, by: kitten.name, now: files.current(change)), about: change.file)
                }
                entries.append(entry(CatWords.changeRow(change), change, nil))
            case .success(.ask(var ask)):
                ask.review = await lookInto(Prompts.reviewAsk(ask, by: kitten.name, task: thread.title), about: thread.title)
                entries.append(entry(CatWords.askRow(ask, by: kitten.name), nil, ask))
            case .failure(let problem):
                var change = ChangeRequest(file: "", replace: nil, with: "", why: nil)
                change.problem = problem.reason
                entries.append(entry(CatWords.changeRow(change), change, nil))
            case .success(.withdraw), .success(.needsMac):
                break
            }
        }
        return entries
    }

    func lookInto(_ prompt: String, about subject: String, by model: ModelChoice? = nil) async -> String? {
        let model = model ?? settings.quickModel
        let said = await firstOf(seconds: reviewTimeout) { [self] () -> String? in
            guard let projectID = try? await routerProjectID(for: model) else { return nil }
            return await summarize(AgentPrompt(
                title: String("\(Self.reviewTitle) \(subject)".prefix(80)),
                text: prompt,
                model: model,
                runtimeMode: .approvalRequired,
                projectID: projectID
            ))
        }
        return said ?? nil
    }

    func allow(_ id: String) {
        guard let entry = inbox.entries.first(where: { $0.id == id }) else { return }
        if entry.change != nil { allowChange(entry) } else if entry.ask != nil { allowAsk(entry) }
    }

    func deny(_ id: String) {
        guard let entry = inbox.entries.first(where: { $0.id == id }) else { return }
        if entry.change != nil { answer(entry, .denied) } else if entry.ask != nil { answerAsk(entry, .denied) }
    }

    private func allowChange(_ entry: InboxEntry) {
        guard let change = entry.change, change.problem == nil else { return }
        do {
            try settingsFiles.apply(change)
            answer(entry, .made)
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
        let text = Prompts.changeAnswered(change, outcome)
        forwardTask = Task {
            for thread in [entry.threadID] + change.alsoAskedIn {
                do {
                    inbox.appWillWrite(to: thread, at: now())
                    for try await _ in backend.forward(threadID: thread, text: text, attachments: [], behavior: .queue) {}
                } catch {
                    say(CatWords.problem(error, while: .agents))
                }
            }
        }
    }
}
