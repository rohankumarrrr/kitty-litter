import Foundation
import ShadesCore

extension AppController {
    private static let kittenRecheck: TimeInterval = 60

    func goesToInbox(_ thread: AgentThread) -> Bool {
        thread.lastRunID != nil && !hiddenThreads.contains(thread.id) && loadKittens().contains { $0.usesInbox && KittenBoard.belongs(thread, to: $0) }
    }

    func fileOwedReports() {
        if now().timeIntervalSince(notForInboxSince) > Self.kittenRecheck {
            notForInbox = []
            for id in notKittens { looks[id] = nil }
            notKittens = []
            notForInboxSince = now()
        }
        lookForRequests()
        let candidates = watch.threads.filter { thread in
            inbox.owes(thread) && readers[thread.id] == nil && !hiddenThreads.contains(thread.id)
                && !notForInbox.contains(thread.lastRunID ?? "") && !claudeLimit.isWaiting(thread) && (sortAgainAt[thread.id] ?? .distantPast) <= now()
        }
        guard !candidates.isEmpty else { return }
        let kittens = loadKittens()
        for thread in candidates {
            let owners = kittens.filter { KittenBoard.belongs(thread, to: $0) }
            guard !owners.isEmpty || inbox.owesYours(thread) && isYourOwn(thread) else {
                if let run = thread.lastRunID { notForInbox.insert(run) }
                if inbox.owesYours(thread), isPrivate(thread) {
                    inbox.skip(thread)
                    keepInbox()
                }
                continue
            }
            if owners.contains(where: \.usesInbox) { filing.insert(thread.id) }
            reportOn(thread, aloud: false)
        }
    }

    func file(_ report: String?, of thread: AgentThread, failed: Bool, startedAnother next: String?) async {
        let saidNothing = report?.contains(where: { !$0.isWhitespace }) != true
        if saidNothing, !failed {
            inbox.skip(thread)
            keepInbox()
            return
        }
        let hasCards = !failed && !ChangeRequests.cards(in: report ?? "").isEmpty
        let readable = readable(report)
        let sorted = await sort(readable, of: thread, failed: failed)
        await changeFiling[thread.id]?.value
        if let next, !failed, !hasCards, onlyPassedOn(sorted, report: readable, of: thread) {
            passedOn(thread, to: next)
            inbox.skip(thread)
            keepInbox()
            return
        }
        let lines = sorted.flatMap { $0.hasLines ? $0 : nil } ?? unsorted(readable)
        let owed = inbox.owes(thread)
        if inbox.file(lines, from: thread, startedBy: starter(of: thread), at: now(), id: { UUID().uuidString }) { nudgeInbox(about: [.thread(thread.id)]) }
        inbox.follow(latestThreads, at: now())
        keepInbox()
        inboxChanged()
        if owed, lines.decision == nil, !thread.turnEnded { await notifyFinished(thread, by: kitten(of: thread)) }
        if !failed, !hasCards, readable?.contains(where: { !$0.isWhitespace }) == true, let decision = sorted?.decision,
           let row = inbox.entries.last(where: { $0.threadID == thread.id && $0.kind == .decision && !$0.isStanding }) {
            readDecision(row.id, decision: decision, report: report, of: thread)
        }
    }

    func fileSaid(_ words: String?, sorted: SortedReport?, report: String?, of thread: AgentThread, by kitten: Kitten?) {
        let readable = mayRead(thread, by: kitten)
        guard readable || kitten != nil, report?.contains(where: { !$0.isWhitespace }) == true else { return }
        let bubble = readable ? words : nil
        let lines = sorted.flatMap { $0.hasLines ? $0 : nil } ?? SortedReport(note: bubble ?? opening(of: report), isOpening: true)
        guard inbox.fileSaid(lines, from: thread, at: now(), id: { UUID().uuidString }) else { return }
        keepInbox()
        inboxChanged()
    }

    func onlyPassedOn(_ sorted: SortedReport?, report: String?, of thread: AgentThread) -> Bool {
        if inbox.wasCorrected(thread.id) { return false }
        guard let sorted else {
            return dispatchers.contains(thread.id) && report.map(ReportDigest.isOneSentence) == true && report?.contains("?") == false
        }
        return sorted.passedOn && sorted.decision == nil && sorted.shipped == nil
    }

    func sort(_ report: String?, of thread: AgentThread, failed: Bool) async -> SortedReport? {
        if failed { return SortedReport(decision: opening(of: report).map(CatWords.failedRow) ?? CatWords.failedWithoutReport) }
        guard let report, report.contains(where: { !$0.isWhitespace }) else { return nil }
        return await readOff(Prompts.sortReport(report, of: thread, wakes: await wake(of: thread)), about: thread, SortedReport.init(reply:))
    }

    private func wake(of thread: AgentThread) async -> ThreadWake {
        let schedules = await backend.scheduledTasks()
        let heardFromItsMachine = thread.machine == .mac || backend.hasServerScheduledTasks
        return WorkRecord(schedules: heardFromItsMachine ? schedules : nil).wake(of: thread)
    }

    func readOff<Answer>(_ text: String, about thread: AgentThread, _ parse: (String) -> Answer?) async -> Answer? {
        guard let prompt = summaryPrompt(text, about: thread) else { return nil }
        let reply = await firstOf(seconds: Self.summaryTimeout) { [self] in await summarize(prompt) }
        if let answer = (reply ?? nil).flatMap(parse) { return answer }
        return await lookInto(text, about: thread, by: settings.summaryStandIn).flatMap(parse)
    }

    func flag(_ decision: String, of thread: AgentThread, report: String?) {
        let id = inbox.flag(decision, from: thread, startedBy: starter(of: thread), at: now(), id: UUID().uuidString)
        inbox.follow(latestThreads, at: now())
        keepInbox()
        inboxChanged()
        if ChangeRequests.cards(in: report ?? "").isEmpty { readDecision(id, decision: decision, report: report, of: thread) }
    }

    private func unsorted(_ report: String?) -> SortedReport {
        SortedReport(note: opening(of: report), isOpening: true)
    }

    private func opening(of report: String?) -> String? {
        report.map { ReportDigest.firstSentences(of: $0) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    var inboxEntries: [InboxEntry] {
        let questions = latestThreads.filter { $0.pendingQuestion != nil && goesToInbox($0) }.compactMap { thread -> InboxEntry? in
            guard let question = thread.pendingQuestion else { return nil }
            return InboxEntry(
                id: "question-\(question.id)",
                kind: .decision,
                text: CatWords.question(question),
                threadID: question.threadID,
                threadTitle: question.threadTitle,
                at: thread.updatedAt,
                questionID: question.id
            )
        }
        return Inbox.panelOrder(inbox.entries + questions)
    }

    func startInbox() {
        keepInbox()
        showNeedsYouCount()
        let news = inboxNews.filter { $0.needsYou || $0.kind == .shipped }
        if !news.isEmpty { nudgeInbox(about: news.map { .thread($0.threadID) }) }
        renderBubble()
    }

    func nudgeInbox(about missed: [Missed]) {
        guard missed.map({ mayPopUp($0) }).contains(true) else { return }
        if stage.isChannelsOpen {
            nudgeOnClose = true
        } else {
            inboxNudge = true
        }
    }

    var inboxBubbleWords: String {
        let kittens = loadKittens()
        let owners = KittenBoard.Owners(kittens)
        return CatWords.inboxBubble(inboxNews.filter { !lockdownHolds(.thread($0.threadID)) }) { entry in
            let thread = latestThreads.first { $0.id == entry.threadID }
            return (thread.flatMap(owners.of) ?? kittens.first { KittenBoard.belongs(title: entry.threadTitle, projectPath: nil, to: $0) })?.name
        }
    }

    var messagesMenuLine: String? {
        CatWords.inboxSummary(inboxNews)
    }

    private var inboxNews: [InboxEntry] {
        inboxEntries.filter { $0.saidInBubble != true }
    }

    func showNeedsYouCount() {
        stage.showNeedsYou(inboxEntries.filter(\.needsYou).count)
    }

    func inboxAction(_ action: InboxAction) {
        if let card = action.card {
            guard isShowing(card) else { return sayWhatChanged(on: card) }
            stood[card.id] = nil
            dropPhonePush(alertID: card.id)
        }
        switch action {
        case .open(let threadID):
            openThread(threadID)
        case .done(let card):
            guard !inFlightAnswers.contains(card.id) else { return }
            inbox.remove(card.id, because: .done, at: now())
            keepInbox()
            inboxChanged()
        case .ignore(let card):
            guard !inFlightAnswers.contains(card.id) else { return }
            inbox.remove(card.id, because: .ignored, at: now())
            keepInbox()
            inboxChanged()
        case .clear(let kind):
            if kind == .decision {
                let ids = Set(inbox.entries.filter { $0.kind == .decision }.map(\.id))
                if !phonePushHold.drop(where: { ids.contains($0.alert.id) }).isEmpty { schedulePhonePushFlush() }
            }
            inbox.clear(kind, at: now())
            keepInbox()
            inboxChanged()
        case .allow(let card):
            allow(card)
        case .deny(let card):
            deny(card)
        case .choose(let card, let option):
            answerChoice(card, option: option)
        case .doIdea(let card):
            answerIdea(card, .doIt)
        case .deferIdea(let card):
            answerIdea(card, .later)
        case .dismissIdea(let card):
            answerIdea(card, .no)
        }
    }

    private func isShowing(_ card: ShownCard) -> Bool {
        entry(showing: card) != nil || idea(showing: card) != nil
    }

    private func sayWhatChanged(on card: ShownCard) {
        guard inbox.entries.contains(where: { $0.id == card.id }) || inbox.ideas.contains(where: { $0.id == card.id }) else { return }
        say(CatWords.changedSince)
    }

    func reply(_ words: String, toThread threadID: String, marking report: String? = nil, echoID: String, behavior: FollowUpBehavior) {
        dropPhonePush(threadID: threadID)
        if inbox.clearAppRelay(for: threadID) { keepInbox() }
        let text = Prompts.forwarded(words: words, snapshot: nil, screenshotPath: nil, screenLeftOut: false)
        let choiceEntry = report.flatMap { id in inbox.entries.first { $0.id == id && $0.threadID == threadID && $0.choice != nil } }
        let own = inbox.entries.filter { $0.threadID == threadID && !$0.isStanding }
        let entryID = choiceEntry?.id ?? (own.first { $0.id == report } ?? own.last(where: \.needsYou) ?? own.last)?.id
        let isChoiceReply = choiceEntry != nil
        if let entryID {
            inbox.markReplied(entryID, at: now())
            keepInbox()
            inboxChanged()
        }
        forwardTask = Task {
            var heardBack = false
            var gotThere = false
            var choiceCleared = false
            var noted: String?
            @MainActor
            func clearChoiceIfNeeded() {
                guard isChoiceReply, !choiceCleared, let entryID else { return }
                choiceCleared = true
                inbox.remove(entryID, because: .replied, at: now())
                keepInbox()
                inboxChanged()
            }
            do {
                for try await event in backend.forward(threadID: threadID, text: text, attachments: [], behavior: behavior) {
                    if case .started = event {
                        gotThere = true
                        noted = noteSentToServer(words, in: threadID, withScreen: false)
                        clearChoiceIfNeeded()
                        if messagesHome(ofThread: threadID) == nil {
                            channels.delivered(echoID)
                        } else {
                            channels.confirmSent(in: threadID)
                        }
                        continue
                    }
                    clearChoiceIfNeeded()
                    heardBack = true
                }
            } catch {
                if heardBack || choiceCleared { return }
                didntSendToServer(noted)
                let problem = CatWords.problem(error, while: .agents)
                if !gotThere {
                    if let entryID {
                        inbox.markReplied(entryID, at: nil)
                        keepInbox()
                        inboxChanged()
                    }
                    channels.failed(echoID, because: problem)
                }
                say(problem)
            }
        }
    }

    func noteCorrection(in threadID: String) {
        inbox.noteCorrection(in: threadID)
        keepInbox()
    }

    func forgetCorrection(in threadID: String) {
        inbox.forgetCorrection(in: threadID)
        keepInbox()
    }

    func keepInbox() {
        inbox.rememberMachines(of: latestThreads)
        do {
            try saveInbox(inbox)
            inboxSaveFailed = false
        } catch {
            inboxSaveFailed = true
        }
    }

    func inboxChanged() {
        channels.refresh()
        phoneHub?.scheduleSnapshotSync()
        notifyNeedsYou()
        renderBubble()
    }
}
