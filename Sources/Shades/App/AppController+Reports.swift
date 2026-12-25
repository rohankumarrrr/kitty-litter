import Foundation
import ShadesCore

extension AppController {
    static let summaryTimeout: TimeInterval = 25
    private static let sortAgainAfter: TimeInterval = 600
    private static let summaryTitle = "Shades summary:"

    private enum Reading {
        case stillGoing, dealtWith, later
    }

    func reportOn(_ thread: AgentThread, aloud: Bool = true) {
        let earlier = reading[thread.id]
        readers[thread.id, default: 0] += 1
        let task = Task {
            try? await Task.sleep(nanoseconds: UInt64(reportDelay * 1_000_000_000))
            await earlier?.value
            let carriedOn = await carriesOn(after: thread)
            let current = latestThreads.first { $0.id == thread.id } ?? thread
            let outcome: Reading = carriedOn ? .later : current.isOver ? await read(current, aloud: aloud) : .stillGoing
            filing.remove(thread.id)
            readers[thread.id] = readers[thread.id].flatMap { $0 > 1 ? $0 - 1 : nil }
            if outcome == .dealtWith, isOwed(current) {
                inbox.skip(current)
                keepInbox()
            }
            let hasMovedOn = latestThreads.first { $0.id == thread.id }.map(RunLook.init) != RunLook(carriedOn ? thread : current)
            if outcome != .later || hasMovedOn { fileOwedReports() }
            raiseWhatNobodyTookUp()
        }
        reading[thread.id] = task
        reportTask = task
    }

    private func read(_ current: AgentThread, aloud: Bool) async -> Reading {
        if inbox.wasStoppedByYou(current) { return .dealtWith }
        let toInbox = filing.contains(current.id)
        let kitten = kitten(of: current)
        let failed = current.status == .failed
        let done = !current.turnEnded
        let owed = isOwed(current)
        var isYours = kitten == nil && owed
        let wasRead = toInbox ? nil : readRuns[current.id].flatMap { $0.run == current.lastRunID ? $0.done : nil }
        if !owed, wasRead == true || wasRead == false && !done { return .dealtWith }
        let firstRead = owed || wasRead == nil && (kitten == nil || current.lastRunID == nil)

        let latest: String?
        var earlier: [EndedRun] = []
        do {
            async let ended = owed ? backend.endedRuns(of: current) : []
            latest = try await backend.report(threadID: current.id, run: toInbox ? current.lastRunID : nil)
            earlier = inbox.unreadRuns(in: try await ended, before: current, at: now(), since: isYours ? inbox.yourThreadsSince : nil)
        } catch {
            if aloud, !toInbox, done { await say(nil, of: current, by: kitten, sorted: nil) }
            return kitten == nil && !isYours ? .dealtWith : .later
        }
        var readsAgain = false
        if isYours {
            let said = await backend.exchanges(threadID: current.id)
            readsAgain = said == nil
            let words = said.flatMap(yourLastWords)
            isYours = words != nil
            let start = max(words ?? .distantFuture, inbox.yourThreadsSince ?? .distantFuture)
            earlier.removeAll { ($0.endedAt ?? .distantPast) <= start }
        }
        if ([latest] + earlier.map(\.report)).contains(where: ChangeRequests.needsMac(in:)) {
            await changeFiling[current.id]?.value
            if kitten != nil, looks[current.id] == nil { return .later }
            earlier.removeAll { inbox.sentToServer.cameHere(run: $0.id) }
            if let run = current.lastRunID, inbox.sentToServer.cameHere(run: run) {
                _ = await passOn(earlier, unlessHeardBy: nil, of: current)
                return .dealtWith
            }
        }
        if !toInbox, let run = current.lastRunID { readRuns[current.id] = (run, done) }

        let reportsTo = await audience(of: current)
        let heardBy = kitten == nil ? .you : reportsTo
        let (together, missed) = await passOn(earlier, unlessHeardBy: failed || reportsTo != heardBy ? nil : heardBy, of: current)
        readsAgain = readsAgain || missed
        let report = together.isEmpty ? latest : (together.compactMap(\.report) + [latest].compactMap { $0 }).joined(separator: "\n\n")
        let answered = kitten != nil && firstRead && inbox.isAskingYou(current.id) ? await wasOpenedByItsLauncher(current) : false
        if firstRead, await handOver(report, of: current, to: heardBy, firstRun: together.first?.id) {
            if answered { await askAgainOrStop(report, of: current) }
            return .dealtWith
        }
        if !firstRead, heardBy != .you { return .dealtWith }
        if inbox.passedUp[current.id] != nil {
            inbox.passUp(current.id, nil)
            keepInbox()
        }

        let links = report.map(ReportDigest.linkedThreadIDs(in:))?.filter { $0 != current.id && !inbox.sentToServer.cameHere(current.id, from: $0) } ?? []
        let link = links.count == 1 ? links[0] : nil
        if toInbox {
            await file(report, of: current, failed: failed, startedAnother: link)
            return .dealtWith
        }
        let hasCards = !failed && !ChangeRequests.cards(in: report ?? "").isEmpty
        let readable = readable(report)
        let sorts = !failed && firstRead && (kitten != nil || isYours && reportsTo == .you) && mayRead(current, by: kitten) && readable?.contains { !$0.isWhitespace } == true
        let sorted = sorts ? await sort(readable, of: current, failed: false) : nil
        if !failed, firstRead, !hasCards, dispatchers.contains(current.id), let link, onlyPassedOn(sorted, report: readable, of: current) {
            passedOn(current, to: link)
            return .dealtWith
        }
        if let decision = sorted?.decision {
            flag(decision, of: current, report: report)
        } else if answered, sorted != nil {
            stopAsking(current)
        }
        if !done, let run = current.lastRunID, let sorted, sorted.hasLines { sortedAtTurnEnd[current.id] = (run, sorted) }
        if aloud, done {
            let said = await say(readable, of: current, by: kitten, sorted: sorted)
            let atTurnEnd = sortedAtTurnEnd.removeValue(forKey: current.id).flatMap { $0.run == current.lastRunID ? $0.sorted : nil }
            if !failed, !current.isLiveTest { fileSaid(said, sorted: sorted ?? atTurnEnd, report: readable, of: current, by: kitten) }
        }
        guard readsAgain || sorts && sorted == nil, current.lastRunID != nil else { return .dealtWith }
        sortAgainAt[current.id] = now().addingTimeInterval(Self.sortAgainAfter)
        return .later
    }

    @discardableResult
    private func say(_ report: String?, of thread: AgentThread, by kitten: Kitten?, sorted: SortedReport?) async -> String? {
        let failed = thread.status == .failed
        var said: String?
        if mayPopUp(.thread(thread.id)) {
            let words = await words(for: report, of: thread, failed: failed, sorted: sorted)
            said = words
            post(
                caption: failed ? CatWords.failedCaption(thread) : CatWords.finishedCaption(thread, kitten: kitten),
                text: words,
                threadID: thread.id,
                unasked: true
            )
        }
        if !failed, sorted?.decision == nil { await notifyFinished(thread, by: kitten) }
        return said
    }

    private func passOn(_ earlier: [EndedRun], unlessHeardBy listener: ReportAudience?, of thread: AgentThread) async -> (together: [EndedRun], missed: Bool) {
        var together: [EndedRun] = []
        let owner = kitten(of: thread)
        for run in earlier where run.report != nil {
            let ran = thread.asOf(run)
            let heardBy = await audience(of: ran)
            if heardBy == listener {
                together.append(run)
            } else if await !handOver(run.report, of: ran, to: heardBy, firstRun: nil) {
                var sorted: SortedReport?
                if mayRead(ran, by: owner), let report = readable(run.report), report.contains(where: { !$0.isWhitespace }) {
                    sorted = await sort(report, of: ran, failed: false)
                    if sorted == nil, owner == nil { return (together, true) }
                    sorted = sorted ?? SortedReport(decision: ReportDigest.firstSentences(of: report))
                }
                if let decision = sorted?.decision { flag(decision, of: ran, report: run.report) }
            }
            if together.isEmpty {
                inbox.skip(ran)
                keepInbox()
            }
        }
        return (together, false)
    }

    private func handOver(_ report: String?, of thread: AgentThread, to heardBy: ReportAudience, firstRun: String?) async -> Bool {
        let listener: String
        switch heardBy {
        case .you: return false
        case .nobody: return true
        case .launcher(let id), .asker(let id): listener = id
        }
        guard kitten(of: thread) != nil else { return true }
        guard let toldAt = await tell(listener, about: thread, report: report) else { return false }
        guard !thread.isDelegated, let run = thread.lastRunID, await launcher(of: thread) == listener else { return true }
        let waiting = inbox.passedUp[thread.id].flatMap { $0.launcher == listener && heardBy == .launcher(listener) ? $0.firstRun : nil }
        inbox.passUp(thread.id, PassedUp(firstRun: waiting ?? firstRun ?? run, launcher: listener, at: toldAt))
        keepInbox()
        return true
    }

    private func wasOpenedByItsLauncher(_ thread: AgentThread) async -> Bool {
        guard let launcher = await launcher(of: thread), let said = await backend.exchanges(threadID: thread.id) else { return false }
        return said.first { $0.opensRun == thread.lastRunID }?.asker == .agent(threadID: launcher)
    }

    private func askAgainOrStop(_ report: String?, of thread: AgentThread) async {
        guard let sorted = await sort(readable(report), of: thread, failed: false) else { return }
        if let decision = sorted.decision { return flag(decision, of: thread, report: report) }
        stopAsking(thread)
    }

    private func stopAsking(_ thread: AgentThread) {
        inbox.stoppedAsking(thread.id, at: now())
        keepInbox()
        inboxChanged()
    }

    func kitten(of thread: AgentThread) -> Kitten? {
        loadKittens().first { KittenBoard.belongs(thread, to: $0) }
    }

    func kittenColor(ofThread id: String) -> UInt32? {
        latestThreads.first { $0.id == id }.flatMap(kitten(of:)).flatMap(ChannelSpeakerLook.color(of:))
    }

    enum ReportAudience: Equatable {
        case you, nobody
        case launcher(String)
        case asker(String)
    }

    func audience(of thread: AgentThread) async -> ReportAudience {
        guard kitten(of: thread) != nil || isYourOwn(thread), !isForYou(thread.id) else { return .you }
        let said = await backend.exchanges(threadID: thread.id) ?? []
        guard let run = thread.lastRunID, let opener = said.first(where: { $0.opensRun == run }) else {
            return await owner(of: thread, said: said)
        }
        if opener.isTheKittyLittersOwnNote {
            guard let from = opener.passesOnReportOf else { return .you }
            if await writer(from, to: thread) != .itsOwnWorker {
                switch await firstContact(between: thread.id, and: from, ours: said) {
                case .ours?: break
                case .theirs?: return .nobody
                case nil: return .you
                }
            }
            let heardBy = await owner(of: thread, said: said)
            return heardBy == .launcher(from) ? .nobody : heardBy
        }
        switch opener.asker {
        case .you, .schedule:
            return .you
        case .agent(let sender?) where sender != thread.id:
            switch await writer(sender, to: thread) {
            case .itsOwnWorker:
                return await owner(of: thread, said: said)
            case .untraced:
                return .you
            case .another:
                switch await firstContact(between: thread.id, and: sender, ours: said) {
                case .ours?: return await owner(of: thread, said: said)
                case nil: return .you
                case .theirs?:
                    guard !isForYou(sender), await isClearOfScreenlessKittens(threadID: sender) else { return .you }
                    return .asker(sender)
                }
            }
        default:
            return await owner(of: thread, said: said)
        }
    }

    private func owner(of thread: AgentThread, said: [Exchange]) async -> ReportAudience {
        if inbox.isAskingYou(thread.id) || said.contains(where: { $0.asker == .you && !$0.isTheKittyLittersOwnNote }) { return .you }
        return await ownLauncher(of: thread).map(ReportAudience.launcher) ?? .you
    }

    private enum Contact {
        case ours, theirs
    }

    private func firstContact(between us: String, and them: String, ours: [Exchange]) async -> Contact? {
        guard let theirs = await backend.exchanges(threadID: them) else { return nil }
        let from = { (sender: String, said: [Exchange]) in
            said.first { $0.asker == .agent(threadID: sender) || $0.passesOnReportOf == sender }?.askedAt ?? .distantFuture
        }
        return from(us, theirs) < from(them, ours) ? .ours : .theirs
    }

    private enum Writer {
        case itsOwnWorker, another, untraced
    }

    private func writer(_ sender: String, to thread: AgentThread) async -> Writer {
        var next = sender
        var seen: Set<String> = []
        while seen.insert(next).inserted {
            switch await starter(ofThread: next) {
            case .thread(thread.id)?: return .itsOwnWorker
            case .thread(let launcher)?: next = launcher
            case .person?: return .another
            case .unknown?, .unread?, nil: return next == sender ? .untraced : .another
            }
        }
        return .another
    }

    private func starter(ofThread id: String) async -> ThreadOrigin.Starter? {
        if let known = launchers[id] { return .thread(known) }
        let starter = await backend.origin(of: id)?.startedBy
        if case .thread(let launcher)? = starter { launchers[id] = launcher }
        return starter
    }

    private func ownLauncher(of thread: AgentThread) async -> String? {
        await launcher(of: thread).flatMap { isForYou($0) ? nil : $0 }
    }

    func isForYou(_ threadID: String) -> Bool {
        dispatchers.contains(threadID) || inbox.wasStartedForYou(threadID)
    }

    func launcher(of thread: AgentThread) async -> String? {
        guard thread.startedByAgent else { return nil }
        if let known = launchers[thread.id] { return known }
        guard case .thread(let launcher)? = await backend.origin(of: thread.id)?.startedBy else { return nil }
        launchers[thread.id] = launcher
        return launcher
    }

    func starter(of thread: AgentThread) -> WaitingVisit.Starter {
        guard thread.startedByAgent else { return .you }
        if dispatchers.contains(thread.id) || inbox.wasStartedForYou(thread.id) { return .passedOn }
        return launchers[thread.id] == nil ? .unknown : .agent
    }

    private func tell(_ listener: String, about thread: AgentThread, report: String?) async -> Date? {
        if thread.isDelegated { return now() }
        let existing = latestThreads.first { $0.id == listener }
        var listenerSaid: [Exchange]?
        if let started = thread.lastRunStartedAt, let said = await backend.exchanges(threadID: listener) {
            listenerSaid = said
            if let heard = said.last(where: { $0.asker == .agent(threadID: thread.id) && $0.askedAt >= started }) {
                return heard.askedAt
            }
        }
        guard relayLimit.allows(thread.id, listener, at: now()) else { return nil }
        let alreadyHadYourWords: Bool
        if existing.map(hasYourWords) == true {
            alreadyHadYourWords = true
        } else if existing?.lastWordsFromYouAt != nil {
            let said = if let listenerSaid { listenerSaid } else { await backend.exchanges(threadID: listener) ?? [] }
            alreadyHadYourWords = said.contains { $0.asker == .you && !$0.isTheKittyLittersOwnNote }
        } else {
            alreadyHadYourWords = false
        }
        let toldAt = now()
        inbox.appWillWrite(to: listener, at: toldAt)
        do {
            try await backend.deliver(threadID: listener, text: Prompts.launchedReport(readable(report), of: thread))
            let finishedAt = now()
            if !alreadyHadYourWords {
                inbox.noteAppRelay(to: listener, started: toldAt, ended: finishedAt)
                keepInbox()
            }
            relayLimit.record(thread.id, listener, at: finishedAt)
            return toldAt
        } catch {
            inbox.appDidntWrite(to: listener, at: toldAt)
            return nil
        }
    }

    func passedOn(_ thread: AgentThread, to next: String) {
        dispatchers.insert(next)
        inbox.startedForYou(next, at: now())
        keepInbox()
        moveScreenWarnings(from: thread.id, to: next)
        if let since = messagesThreads[thread.id] { messagesThreads[next] = min(since, messagesThreads[next] ?? since) }
        if let since = catsWork[thread.id] { catsWork[next] = min(since, catsWork[next] ?? since) }
        hiddenThreads.insert(thread.id)
        watch.markQuick(thread.id)
        Task { [backend] in try? await backend.settle(threadID: thread.id) }
        stage.showStatus(watch.summary, needsYou: watch.needsYouCount > 0)
        let title = latestThreads.first { $0.id == next }?.title
        say(CatWords.passedOn(to: title), threadID: next, fades: true, unasked: true)
    }

    func announce(_ question: AgentQuestion) {
        if let thread = latestThreads.first(where: { $0.pendingQuestion?.id == question.id }), goesToInbox(thread) {
            nudgeInbox(about: [.question(question.id)])
            renderBubble()
            return
        }
        post(
            caption: CatWords.questionCaption(question),
            text: CatWords.question(question),
            threadID: question.threadID,
            questionID: question.id,
            unasked: true
        )
    }

    private func words(for report: String?, of thread: AgentThread, failed: Bool, sorted: SortedReport?) async -> String {
        guard let report, report.contains(where: { !$0.isWhitespace }) else {
            return failed ? CatWords.failedWithoutReport : CatWords.finishedWithoutReport
        }
        if ReportDigest.isShort(report) { return report.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let sorted, sorted.hasLines { return [sorted.shipped, sorted.note, sorted.decision].compactMap { $0 }.joined(separator: " ") }

        guard let prompt = summaryPrompt(Prompts.summary(of: report, title: thread.title, failed: failed), about: thread) else { return ReportDigest.firstSentences(of: report) }
        let summary = await firstOf(seconds: Self.summaryTimeout) { [self] in await summarize(prompt) }
        return (summary ?? nil) ?? ReportDigest.firstSentences(of: report)
    }

    func summaryPrompt(_ text: String, about thread: AgentThread) -> AgentPrompt? {
        guard mayRead(thread, by: kitten(of: thread)) else { return nil }
        return AgentPrompt(
            title: String("\(Self.summaryTitle) \(thread.title)".prefix(80)),
            text: text,
            model: settings.summaryModel,
            runtimeMode: .approvalRequired
        )
    }

    func tidyLeftoverSummaries(_ threads: [AgentThread]) {
        let leftover = { (thread: AgentThread) in
            thread.title.hasPrefix(Self.summaryTitle) && thread.projectPath == nil
                || thread.title.hasPrefix(Self.reviewTitle) && self.inRouterFolder(thread.projectPath)
        }
        for thread in threads where leftover(thread) {
            if hiddenThreads.insert(thread.id).inserted {
                watch.markQuick(thread.id)
                leftoverSummaries.insert(thread.id)
            }
            guard leftoverSummaries.contains(thread.id) else { continue }
            for request in thread.pendingApprovals {
                Task { [backend] in try? await backend.respond(to: request, with: .decline) }
            }
            if !thread.status.isActive, thread.status != .idle {
                leftoverSummaries.remove(thread.id)
                Task { [backend] in try? await backend.archive(threadID: thread.id) }
            }
        }
    }

    func summarize(_ prompt: AgentPrompt) async -> String? {
        var threadID: String?
        var text: String?
        do {
            for try await event in backend.start(prompt) {
                switch event {
                case .started(let id):
                    threadID = id
                    watch.markQuick(id)
                    hiddenThreads.insert(id)
                case .needsApproval(let request):
                    try? await backend.respond(to: request, with: .decline)
                case .finished(let fullText):
                    text = fullText
                case .text, .failed, .usageLimited:
                    break
                }
            }
        } catch {
            text = nil
        }
        if let threadID {
            Task { [backend] in try? await backend.archive(threadID: threadID) }
        }
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    func post(caption: String, text: String, threadID: String?, questionID: String? = nil, first: Bool = false, unasked: Bool = false) {
        if unasked, !mayPopUp(missed(question: questionID, thread: threadID, text: text)) { return }
        lineCounter += 1
        notices.insert(Notice(id: lineCounter, caption: caption, text: text, threadID: threadID, questionID: questionID), at: first ? 0 : notices.count)
        renderBubble()
    }

    func dropAnsweredQuestions(_ threads: [AgentThread]) {
        let open = Set(threads.compactMap { $0.pendingQuestion?.id })
        let before = notices.count
        notices.removeAll { notice in notice.questionID.map { !open.contains($0) } ?? false }
        if notices.count != before { renderBubble() }
    }
}
