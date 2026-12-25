import Foundation
import ShadesContext
import ShadesCore

enum MessagesAction: Equatable {
    case send(String, to: MessageTarget, shownIn: ChannelID?, alsoSent: Bool = false, files: [Drop] = [], alternate: Bool = false)
    case startTopic(String, with: Kitten, id: String, files: [Drop] = [])
    case approval(ApprovalRequest, ApprovalDecision)
    case ignore(ApprovalRequest)
    case answer(AgentQuestion, [[String]])
    case inbox(InboxAction)
    case seen(ChannelSelection, keepingUnread: Set<String> = [])
    case markUnread(String, from: String)
    case markThreadUnread(String)
    case markRead([String])
    case togglePin(String)
    case tryAgain(String)
    case doNotDisturb
    case lockdown(Kitten)
    case lockdownNewThread
    case lockdownOff
    case older(ChannelID)
    case notifications(ChannelID, ChannelNotifications)
    case react(String, Reaction)
    case find(String)
    case showPicture(URL)
    case openWorkspaceFile(threadID: String, file: WorkspaceFileRef)
    case setRoutineEnabled(id: String, enabled: Bool, machine: Machine)
    case runRoutineNow(id: String, machine: Machine)
    case refreshRoutines
    case stopThread(String)
    case stopThreads([String])
    case dismissStoppedChildren(String)
    case carryOn(String)
    case carryOnAll([String])
}

extension AppController {
    func channelsPressed(selecting selection: ChannelSelection? = nil) {
        inboxNudge = false
        catchingUp = false
        if selection == .activity { nudgeOnClose = false }
        stage.showChannels(channels.open(threads: latestThreads), selecting: selection)
        updateClaudeUsageDisplay()
        refreshClaudeUsageIfNeeded()
        if stage.isUsagePageOpen, !isUsageOpen { usagePageOpened() }
        renderBubble()
    }

    func messagesHome(ofThread id: String) -> ChannelID? {
        guard let thread = latestThreads.first(where: { $0.id == id }) else { return messagesThreads[id] != nil ? .shades : nil }
        if isWithShades(thread) { return thread.isLiveTest ? nil : .shades }
        if let kitten = KittenBoard.owner(of: thread, among: loadKittens()) { return .of(kitten) }
        return isCatsWork(thread) || messagesThreads[id] != nil ? .shades : nil
    }

    func opensInMessages(_ threadID: String) -> Bool {
        settings.openInMessages && messagesHome(ofThread: threadID) != nil
    }

    func showInMessages(_ threadID: String) {
        dropPhonePush(threadID: threadID)
        guard settings.openInMessages, let home = messagesHome(ofThread: threadID) else { return openThread(threadID) }
        if notices.first?.threadID == threadID, notices.first?.questionID == nil { notices.removeFirst() }
        if line?.threadID == threadID { line = nil }
        channelsPressed(selecting: .thread(threadID, in: .channel(home)))
    }

    func messagesHotkeyPressed() {
        if stage.isChannelsInFront {
            stage.hideChannels()
        } else {
            channelsPressed()
        }
    }

    func isWithShades(_ thread: AgentThread) -> Bool {
        inRouterFolder(thread.projectPath) && !thread.title.hasPrefix(Self.reviewTitle)
    }

    func inRouterFolder(_ path: String?) -> Bool {
        guard let path else { return false }
        if let known = inRouterFolderByPath[path] { return known }
        if knownRouterFolder == nil { knownRouterFolder = routerFolder().map(FolderPath.standard) }
        guard let folder = knownRouterFolder else { return false }
        let inside = FolderPath.standard(path) == folder
        inRouterFolderByPath[path] = inside
        return inside
    }

    func isCatsWork(_ thread: AgentThread) -> Bool {
        Self.isCatsWork(thread, kept: catsWork)
    }

    static func isCatsWork(_ thread: AgentThread, kept: [String: Date]) -> Bool {
        kept[thread.id] != nil || (thread.projectPath == nil && thread.title.hasPrefix(fixTitle))
    }

    func channelsClosed() {
        stopClaudeUsageFreshnessTick()
        usagePageClosed()
        if phone?.isHolding != true { channels.close() }
        messagesClosings += 1
        if listeningBox == .messages { cancelListening() }
        if awaySeen {
            awaySeen = false
            away = []
        }
        guard nudgeOnClose else { return }
        nudgeOnClose = false
        guard messagesMenuLine != nil else { return }
        inboxNudge = true
        renderBubble()
    }

    func willTerminate() {
        phoneHub?.stop(sendingSleep: true)
        phoneHubForgetting?.stop()
        stage.flushDrafts()
        flushInbox()
        workspaceFileOpener.cleanup()
    }

    var waiting: Waiting {
        let owners = KittenBoard.Owners(loadKittens())
        var waiting = Waiting(approvals: approvals.pending, reports: inbox.entries, ideas: inbox.ideas, sendingIdeas: inFlightIdeas, sendingAnswers: inFlightAnswers, away: away, doNotDisturb: settings.doNotDisturb, lockdown: settings.lockdown)
        waiting.notifications = settings.channelNotifications
        waiting.phone = settings.phone
        waiting.followUpBehavior = settings.followUpBehavior
        waiting.settled = inbox.settledRequests.filter { $0.value.ignoredWords == nil }.mapValues(\.threadID)
        let open = Set(inbox.entries.map(\.id) + inbox.ideas.map(\.id))
        waiting.stood = stood.filter { !open.contains($0.key) }
        waiting.shadesWork = watch.rows(at: now()).filter { !hiddenThreads.contains($0.id) && owners.of($0) == nil }
        for thread in latestThreads where (!thread.pendingApprovals.isEmpty || thread.pendingQuestion != nil) && !hiddenThreads.contains(thread.id) {
            let owner = owners.of(thread)?.id
            for request in thread.pendingApprovals {
                waiting.owners[request.id] = owner
                waiting.listed[request.id] = thread.id
                if approvals.hasAnswer(to: request.id) { waiting.settled[request.id] = thread.id }
            }
            if let question = thread.pendingQuestion, answeredQuestions.contains(question.id) {
                waiting.settled[question.id] = thread.id
            } else if let question = thread.pendingQuestion {
                waiting.questions.append(question)
                waiting.owners[question.id] = owner
                waiting.listed[question.id] = thread.id
            }
        }
        return waiting
    }

    func macSaw(_ selection: ChannelSelection, keepingUnread kept: Set<String>) {
        guard NeverInFront.isKept || isAtMac() else { return }
        messagesAction(.seen(selection, keepingUnread: kept))
    }

    func messagesAction(_ action: MessagesAction, fromPhone: Bool = false) {
        switch action {
        case .send(let words, let target, let channel, let alsoSent, let files, let alternate):
            send(words, to: target, shownIn: channel, alsoSent: alsoSent, files: files, fromPhone: fromPhone, alternate: alternate)
        case .startTopic(let words, let kitten, let id, let files):
            send(words, to: .newThread(kitten), shownIn: .of(kitten), echoID: id, files: files)
        case .approval(let request, let decision):
            answer(request, decision)
        case .ignore(let request):
            ignore(request)
        case .answer(let question, let answers):
            answer(question, with: answers)
        case .inbox(let action):
            inboxAction(action)
        case .doNotDisturb:
            doNotDisturbPressed()
        case .lockdown(let kitten):
            lockdownPicked(kitten)
        case .lockdownNewThread:
            lockdownNewThread()
        case .lockdownOff:
            lockdownOff()
        case .seen(let selection, let kept):
            if selection.place == .activity, !away.isEmpty { awaySeen = true }
            channels.lookingAt = selection
            dropPhonePushesSeen(in: selection, keepingUnread: kept)
            markRead(channels.threads(in: selection).filter { !kept.contains($0.id) })
        case .markRead(let threads):
            for id in threads { dropPhonePush(threadID: id) }
            markRead(threads.compactMap(channels.listed))
        case .markUnread(let thread, let message):
            inbox.markUnread(thread, from: message, of: channels.messages(in: thread).map(\.id))
            keepInbox()
            channels.refresh()
        case .markThreadUnread(let thread):
            let ids = channels.messages(in: thread).map(\.id)
            if let last = ids.last {
                inbox.markUnread(thread, from: last, of: ids)
            } else {
                inbox.markThreadUnread(thread)
            }
            keepInbox()
            channels.refresh()
        case .togglePin(let thread):
            inbox.togglePin(thread, at: now())
            keepInbox()
            channels.refresh()
        case .tryAgain(let id):
            if let sent = channels.toTryAgain(id), let words = sent.message.text, let target = sent.target {
                send(words, to: target, shownIn: sent.channel, alsoSent: sent.alsoSent, echoID: id)
            } else if let route = inbox.shadesRoutes.first(where: { $0.id == id && $0.canRetry }) {
                send(route.asked, to: .router, shownIn: .shades, echoID: id)
            }
        case .older(let channel):
            channels.older(in: channel)
        case .notifications(let channel, let notifications):
            setNotifications(notifications, for: channel)
        case .react(let message, let reaction):
            inbox.react(reaction, to: message, at: now())
            keepInbox()
            channels.refresh()
        case .find(let words):
            channels.find(words)
        case .showPicture(let url):
            channels.pictures.show(url)
        case .openWorkspaceFile(let threadID, let file):
            openWorkspaceFile(file, in: threadID)
        case .setRoutineEnabled(let id, let enabled, let machine):
            setRoutineEnabled(id: id, enabled: enabled, machine: machine)
        case .runRoutineNow(let id, let machine):
            runRoutineNow(id: id, machine: machine)
        case .refreshRoutines:
            invalidateWorkRecordSchedules()
            channels.refreshSchedules()
        case .stopThread(let id):
            stopThread(id)
        case .stopThreads(let ids):
            stopThreads(ids)
        case .dismissStoppedChildren(let parentID):
            dismissStoppedChildren(for: parentID)
        case .carryOn(let id):
            carryOnThread(id)
        case .carryOnAll(let ids):
            carryOnAllThreads(ids)
        }
    }

    private func setRoutineEnabled(id: String, enabled: Bool, machine: Machine) {
        guard !id.isEmpty else { return }
        Task { [weak self, backend] in
            do {
                let updated = try await backend.setScheduledTaskEnabled(id: id, enabled: enabled, on: machine)
                self?.applyMutatedScheduledTask(updated)
            } catch {
                self?.say(CatWords.problem(error, while: .agents), fades: true)
                self?.invalidateWorkRecordSchedules()
                self?.channels.refreshSchedules()
            }
        }
    }

    private func runRoutineNow(id: String, machine: Machine) {
        guard !id.isEmpty else { return }
        Task { [weak self, backend] in
            do {
                let updated = try await backend.runScheduledTaskNow(id: id, on: machine)
                self?.applyMutatedScheduledTask(updated)
            } catch {
                self?.say(CatWords.problem(error, while: .agents), fades: true)
                self?.invalidateWorkRecordSchedules()
                self?.channels.refreshSchedules()
            }
        }
    }

    private func openWorkspaceFile(_ file: WorkspaceFileRef, in threadID: String) {
        guard !threadID.isEmpty, let validated = WorkspaceFile.validate(file.path) else {
            say(CatWords.couldntOpenFile, fades: true)
            return
        }
        Task { [weak self, backend, opener = workspaceFileOpener, openFile = openWorkspaceFile] in
            guard let fetched = await backend.workspaceFile(threadID: threadID, path: validated.path),
                  let tempURL = await Task.detached(operation: { opener.write(fetched) }).value,
                  await openFile(tempURL, fetched.ref.kind)
            else {
                self?.say(CatWords.couldntOpenFile, fades: true)
                return
            }
        }
    }

    func openExternalAttachment(name: String, data: Data, mimeType: String?) {
        guard !data.isEmpty else {
            say(CatWords.couldntOpenFile, fades: true)
            return
        }
        Task { [weak self, opener = workspaceFileOpener, openFile = openAttachmentFile] in
            guard let tempURL = await Task.detached(operation: { opener.writeAttachment(name: name, data: data, mimeType: mimeType) }).value,
                  await openFile(tempURL, name, mimeType)
            else {
                self?.say(CatWords.couldntOpenFile, fades: true)
                return
            }
        }
    }

    private func markRead(_ threads: [AgentThread]) {
        let lastSaid = { [channels] in channels.messages(in: $0).last { !$0.isStillGoing && !$0.isSending }?.id }
        guard inbox.markRead(threads, upTo: lastSaid) else { return }
        keepInbox()
        channels.refresh()
    }

    func keepAlsoSent(_ heard: [String: ChannelBook.HeardAlsoSent]) {
        let new = heard.keys.filter { inbox.alsoSent[$0] == nil }
        guard !new.isEmpty else { return }
        for id in new { inbox.alsoSent[id] = now() }
        keepInbox()
    }

    func send(_ words: String, to target: MessageTarget, shownIn channel: ChannelID?, alsoSent: Bool = false, echoID: String = "sent-\(UUID().uuidString)", files: [Drop] = [], fromPhone: Bool = false, alternate: Bool = false) {
        guard !files.isEmpty else { return send(words, to: target, shownIn: channel, alsoSent: alsoSent, echoID: echoID, snapshot: nil, alternate: alternate) }
        let words = words.isEmpty ? CatWords.summarize : words
        let parts = stride(from: 0, to: files.count, by: Drop.mostAtOnce).map { Array(files[$0...].prefix(Drop.mostAtOnce)) }
        guard parts.count > 1, case .thread = target else {
            return attach(parts[0], to: words, for: target, shownIn: channel, alsoSent: alsoSent, echoID: echoID, fromPhone: fromPhone, alternate: alternate)
        }
        Task {
            var stopped: String?
            for (index, part) in parts.enumerated() {
                let said = index == 0 ? words : CatWords.moreFiles(part.count)
                let partID = index == 0 ? echoID : "\(echoID)-\(index + 1)"
                if let stopped {
                    showSent(said, echoID: partID, files: part.map(Self.shown), to: target, in: channel)
                    channels.failed(partID, because: stopped)
                    continue
                }
                let landing = await withCheckedContinuation { next in
                    attach(part, to: said, for: target, shownIn: channel, alsoSent: alsoSent, echoID: partID, fromPhone: fromPhone, alternate: alternate) { next.resume(returning: $0) }
                }
                if case .stopped(let why) = landing { stopped = why }
            }
        }
    }

    private static func shown(_ file: Drop) -> ChannelFile {
        ChannelFile(name: file.name, thumbnail: file.thumbnail(), isVideo: file.isVideo, mimeType: file.mimeType, byteCount: file.byteCount)
    }

    private func attach(
        _ files: [Drop],
        to words: String,
        for target: MessageTarget,
        shownIn channel: ChannelID?,
        alsoSent: Bool,
        echoID: String,
        fromPhone: Bool,
        alternate: Bool,
        landed: ((Landing) -> Void)? = nil
    ) {
        let shown = files.map(Self.shown)
        let reading = Task.detached { Drop.snapshot(of: files) }
        let before = attachTask
        attachTask = Task {
            await before?.value
            let snapshot = await reading.value
            guard let snapshot else {
                if case .router = target {
                    recordShadesRoute(ShadesRoute(id: echoID, asked: words, at: now(), kind: .failed, note: CatWords.cantReadThat, hasFiles: true, filesFromPhone: fromPhone))
                }
                showSent(words, echoID: echoID, files: shown, to: target, in: channel)
                channels.failed(echoID, because: CatWords.cantReadThat)
                landed?(.stopped(CatWords.cantReadThat))
                return
            }
            send(words, to: target, shownIn: channel, alsoSent: alsoSent, echoID: echoID, snapshot: snapshot, files: shown, fromPhone: fromPhone, alternate: alternate, landed: landed)
        }
    }

    private func showSent(_ words: String, echoID: String, files: [ChannelFile], to target: MessageTarget, in channel: ChannelID?) {
        guard let channel else { return }
        var threadID = ""
        if case .thread(let id, _, _) = target { threadID = id }
        let message = ChannelMessage(exchangeID: echoID, kind: .ask, speaker: .you, text: words, at: now(), threadID: threadID, threadTitle: "", files: files)
        channels.sent(message, in: channel, startsThread: { if case .newThread = target { true } else { false } }(), isReply: !threadID.isEmpty)
    }

    private func recordShadesRoute(_ route: ShadesRoute, refresh: Bool = true) {
        inbox.recordRoute(route)
        keepInbox()
        if refresh { channels.refresh() }
    }

    private func updateShadesRoute(_ id: String, refresh: Bool = true, _ change: (inout ShadesRoute) -> Void) {
        inbox.updateRoute(id, at: now(), change)
        keepInbox()
        if refresh { channels.refresh() }
    }

    private func send(_ words: String, to target: MessageTarget, shownIn channel: ChannelID?, alsoSent: Bool, echoID: String, snapshot: ScreenSnapshot?, files: [ChannelFile] = [], fromPhone: Bool = false, alternate: Bool = false, landed: ((Landing) -> Void)? = nil) {
        func echo(threadID: String = "", title: String = "", startsThread: Bool = false, isReply: Bool = false) {
            guard let channel else { return }
            let message = ChannelMessage(exchangeID: echoID, kind: .ask, speaker: .you, text: words, at: now(), threadID: threadID, threadTitle: title, files: files, isSending: true)
            channels.sent(message, in: channel, startsThread: startsThread, alsoSent: alsoSent && !threadID.isEmpty, isReply: isReply, target: target)
        }
        switch target {
        case .router where settings.lockdown != nil:
            let sentAt = now()
            recordShadesRoute(ShadesRoute(id: echoID, asked: words, at: sentAt, kind: .routing, hasFiles: snapshot != nil ? true : nil, filesFromPhone: snapshot != nil ? fromPhone : nil), refresh: channel == nil)
            echo()
            sendLockedDown(words, echoID: echoID, file: snapshot)
        case .router:
            let sentAt = now()
            recordShadesRoute(ShadesRoute(id: echoID, asked: words, at: sentAt, kind: .routing, hasFiles: snapshot != nil ? true : nil, filesFromPhone: snapshot != nil ? fromPhone : nil), refresh: channel == nil)
            echo()
            let previous = messagesTurn
            let asked = questionsAsked
            messagesTurn = Task {
                await previous?.value
                await route(words, sentAt: sentAt, asked: asked, echoID: echoID, file: snapshot)
            }
        case .newThread(let kitten):
            echo(startsThread: true)
            let title = String(words.prefix { !$0.isNewline }.prefix(60))
            give(words, to: kitten, snapshot: snapshot, youPicked: true, onStarted: { [weak self] landing in
                self?.channels.started(echoID, in: landing.thread, title: title)
            }, refused: { [weak self] in
                self?.channels.failed(echoID, because: CatWords.cantTakeFiles(kitten.name))
            })
        case .thread(let id, let title, let report):
            let behavior = alternate ? settings.followUpBehavior.other : settings.followUpBehavior
            guard let snapshot else {
                echo(threadID: id, title: title, isReply: true)
                return reply(words, toThread: id, marking: report, echoID: echoID, behavior: behavior)
            }
            dropPhonePush(threadID: id)
            if inbox.clearAppRelay(for: id) { keepInbox() }
            echo(threadID: id, title: title, isReply: true)
            guard let thread = latestThreads.first(where: { $0.id == id }) ?? channels.listed(id) else {
                channels.failed(echoID, because: CatWords.cantTakeFiles(title))
                landed?(.stopped(CatWords.cantTakeFiles(title)))
                return
            }
            let choiceEntry = report.flatMap { reportID in inbox.entries.first { $0.id == reportID && $0.threadID == id && $0.choice != nil } }
            let own = inbox.entries.filter { $0.threadID == id && !$0.isStanding }
            let entryID = choiceEntry?.id ?? (own.first { $0.id == report } ?? own.last(where: \.needsYou) ?? own.last)?.id
            let isChoiceReply = choiceEntry != nil
            if let entryID {
                inbox.markReplied(entryID, at: now())
                keepInbox()
                inboxChanged()
            }
            forward(words, to: thread, snapshot: snapshot, youPicked: true, behavior: behavior) { [weak self] in
                if let self, let entryID {
                    self.inbox.markReplied(entryID, at: nil)
                    self.keepInbox()
                    self.inboxChanged()
                }
                self?.channels.failed(echoID, because: CatWords.cantTakeFiles(title))
            } unheard: { [weak self] problem in
                if let self, let entryID {
                    self.inbox.markReplied(entryID, at: nil)
                    self.keepInbox()
                    self.inboxChanged()
                }
                self?.channels.failed(echoID, because: problem)
            } landed: { [weak self] landing in
                landed?(landing)
                guard let self, let entryID else { return }
                switch landing {
                case .reached, .reachedWithoutFile:
                    if isChoiceReply {
                        self.inbox.remove(entryID, because: .replied, at: self.now())
                        self.keepInbox()
                        self.inboxChanged()
                    }
                case .stopped:
                    self.inbox.markReplied(entryID, at: nil)
                    self.keepInbox()
                    self.inboxChanged()
                }
            }
        case .starting:
            break
        case .question(let question):
            guard snapshot == nil else { return channels.failed(echoID, because: CatWords.answersTakeNoFiles) }
            answer(question, with: [[words]])
        }
    }

    private func route(_ words: String, sentAt: Date, asked: Int, echoID: String, file: ScreenSnapshot? = nil) async {
        var talk: String?
        func passedOn(_ what: String) {
            catSays(what, thread: talk)
        }
        func notSent(_ why: String) {
            channels.failed(echoID, because: why)
            updateShadesRoute(echoID) {
                $0.kind = .failed
                $0.note = why
            }
            if !channels.isOpen { catSays(why) }
        }
        func started(_ thread: String, in home: ChannelID) {
            messagesThreads[thread] = messagesThreads[thread] ?? sentAt
            channels.sent(ChannelMessage(exchangeID: "started-\(echoID)", kind: .ask, speaker: .you, text: words, at: sentAt, threadID: thread, threadTitle: ""), in: home)
        }
        await waitForThreadList()
        clearExpiredClaudeLimit()
        let current = file == nil ? messagesQuick.thread(at: now()) : nil
        let owners = loadKittens()
        let boardOwners = KittenBoard.Owners(owners)
        let sessions = rosterThreads(excluding: current) { [messagesThreads] thread in
            messagesThreads[thread.id] != nil || boardOwners.of(thread) != nil
        }
        let briefs = await briefs(for: sessions)
        let kittens = owners.filter { !$0.planned }
        let model: ModelChoice
        let projectID: String
        do {
            (model, projectID) = try await frontDoor()
        } catch {
            notSent(CatWords.problem(error, while: .agents))
            return
        }
        let following = file == nil ? messagesQuick.thread(for: model, at: now()) : nil
        func prompt(for model: ModelChoice, projectID: String) -> AgentPrompt {
            AgentPrompt(
                title: String(words.prefix { !$0.isNewline }.prefix(60)),
                text: Prompts.quick(question: words, snapshot: file, sessions: briefs, kittens: kittens, notSetUp: owners.filter(\.planned), offClaude: !model.isClaude),
                attachments: attachments(for: file),
                model: model,
                runtimeMode: frontDoorMode(for: model),
                projectID: projectID
            )
        }
        var usedModel = model
        let firstPrompt = prompt(for: model, projectID: projectID)
        var outcome: RouterTurnOutcome = .failed
        if let following { outcome = await routerTurn(backend.followUp(threadID: following, firstPrompt), model: model, echoID: echoID) }
        var isFresh = false
        if case .failed = outcome {
            isFresh = true
            if file == nil { messagesQuick.reset() }
            outcome = await routerTurn(backend.start(firstPrompt), model: model, joins: file == nil, echoID: echoID)
        }
        if case let .usageLimited(message, resetAt, failedThread) = outcome, model.isClaude {
            noteClaudeUsageLimit(resetAt: resetAt, message: message)
            if let (fallback, fallbackProject) = try? await frontDoor(), fallback != model {
                if failedThread != following { discardFailedFallbackThread(failedThread) }
                isFresh = true
                if file == nil { messagesQuick.reset() }
                usedModel = fallback
                outcome = await routerTurn(backend.start(prompt(for: fallback, projectID: fallbackProject)), model: fallback, joins: file == nil, echoID: echoID)
            }
        }
        if case let .usageLimited(message, _, _) = outcome {
            return notSent(usedModel.isClaude ? (claudeLimit.resetAt.map(CatWords.claudeIsOut) ?? message) : message)
        }
        guard case let .finished(reading, threadID) = outcome else {
            notSent(CatWords.noReply)
            return
        }
        talk = threadID
        updateShadesRoute(echoID, refresh: false) { $0.talkThreadID = threadID }
        let publishesImmediately: Bool = {
            switch reading.outcome {
            case .answer(let text, _) where !text.isEmpty || reading.corrections.isEmpty:
                return true
            case .rewrite:
                return true
            default:
                return false
            }
        }()
        channels.started(echoID, in: threadID, alsoSent: true, refresh: !publishesImmediately)
        let corrected = reading.corrections.compactMap { kittens.indices.contains($0 - 1) ? kittens[$0 - 1] : nil }
        if corrected.count < reading.corrections.count { catSays(CatWords.lostTheCorrection) }
        var copies = corrected
        var copiesLand: ((Landing) -> Void)?
        defer { copies.forEach { give(words, to: $0, snapshot: nil, as: .correctionCopy, onStarted: copiesLand) } }
        let close = closeTalk(threadID, archives: isFresh)
        var handedOn = false
        let fallbackTitle = String(words.prefix { !$0.isNewline }.prefix(60))
        func lands(
            _ said: String,
            startingIn home: ChannelID? = nil,
            routeKind: ShadesRoute.Kind,
            kitten: Kitten? = nil,
            kittenName: String? = nil,
            title: String? = nil,
            showOnPhone: Bool = false
        ) -> (Landing) -> Void {
            handedOn = true
            var landed = false
            return { [weak self] landing in
                guard let self, !landed else { return }
                landed = true
                switch landing {
                case .reached(let destination):
                    if let home { started(destination, in: home) }
                    if home == .shades { self.catsWork[destination] = self.catsWork[destination] ?? sentAt }
                    if showOnPhone { self.onPhone[destination] = self.onPhone[destination] ?? sentAt }
                    self.updateShadesRoute(echoID) {
                        $0.kind = routeKind
                        $0.kittenID = kitten?.id
                        $0.kittenName = kittenName ?? kitten?.name
                        $0.threadID = destination
                        $0.threadTitle = title ?? fallbackTitle
                        $0.fileLeftOut = false
                        $0.note = nil
                    }
                    passedOn(said)
                case .reachedWithoutFile(let destination):
                    self.updateShadesRoute(echoID) {
                        $0.kind = routeKind
                        $0.kittenID = kitten?.id
                        $0.kittenName = kittenName ?? kitten?.name
                        $0.threadID = destination
                        $0.threadTitle = title ?? fallbackTitle
                        $0.fileLeftOut = true
                        $0.note = nil
                    }
                    passedOn(CatWords.passedOnWithoutFile)
                case .stopped(let why):
                    self.updateShadesRoute(echoID) {
                        $0.kind = .failed
                        $0.note = why
                    }
                    if self.channels.isOpen { passedOn(why) }
                }
                close(landing)
            }
        }
        switch reading.outcome {
        case .answer(let text, _) where !text.isEmpty || reading.corrections.isEmpty, .rewrite(let text):
            let cleaned = Prompts.withoutBlocks(named: "screen|sessions|kittens", in: text)
            let answer = cleaned.isEmpty ? CatWords.noReply : cleaned
            updateShadesRoute(echoID, refresh: !channels.isOpen) {
                $0.kind = .answered
                $0.answer = answer
                $0.note = nil
            }
            catSays(answer, thread: talk)
            Task { [backend] in try? await backend.settle(threadID: threadID) }
            return
        case .answer:
            if reading.wentNowhere {
                updateShadesRoute(echoID) {
                    $0.kind = .failed
                    $0.note = CatWords.lostTheSession
                }
                catSays(CatWords.lostTheSession)
            } else if corrected.count == 1 {
                give(words, to: corrected[0], snapshot: nil, as: .correction, asked: asked, onStarted: lands(CatWords.passedOnCorrection, startingIn: .of(corrected[0]), routeKind: .correction, kitten: corrected[0], title: fallbackTitle))
                copies = []
            } else if !corrected.isEmpty {
                copiesLand = lands(CatWords.passedOnCorrection, routeKind: .correction, kitten: corrected[0], kittenName: corrected.map(\.name).joined(separator: ", "), title: fallbackTitle)
            }
        case .handoff(let task):
            handOff(task: task, question: words, snapshot: file, asked: asked, onStarted: lands(CatWords.handedOff(task), startingIn: .shades, routeKind: .handoff, title: task, showOnPhone: file == nil))
        case .route(let session):
            guard sessions.indices.contains(session - 1) else {
                updateShadesRoute(echoID) {
                    $0.kind = .failed
                    $0.note = CatWords.lostTheSession
                }
                catSays(CatWords.lostTheSession)
                break
            }
            let thread = sessions[session - 1]
            let owner = boardOwners.of(thread)
            if owner == nil { messagesThreads[thread.id] = messagesThreads[thread.id] ?? sentAt }
            let home = corrected.first { KittenBoard.isInFolder(thread.projectPath, of: $0) }
            let behavior = settings.followUpBehavior
            let waits = behavior == .queue && thread.status.isActive
            let said = waits ? CatWords.passedOnToBusySession : CatWords.passedOnToSession
            let routeKind: ShadesRoute.Kind = home != nil ? .correction : (waits ? .busySession : .session)
            let threadTitle = owner.map { ChannelBook.title(of: thread.title, owner: $0) } ?? thread.title
            forward(words, to: thread, snapshot: file, correction: home != nil, behavior: behavior, asked: asked, unheard: { [weak self] why in
                self?.channels.failed(echoID, because: why)
                self?.updateShadesRoute(echoID) {
                    $0.kind = .failed
                    $0.note = why
                }
            }, landed: lands(said, routeKind: routeKind, kitten: owner, title: threadTitle))
            copies.removeAll { $0 == home }
        case .kitten(let number):
            guard kittens.indices.contains(number - 1) else {
                updateShadesRoute(echoID) {
                    $0.kind = .failed
                    $0.note = CatWords.lostTheSession
                }
                catSays(CatWords.lostTheSession)
                break
            }
            let kitten = kittens[number - 1]
            let routeKind: ShadesRoute.Kind = corrected.contains(kitten) ? .correction : .kitten
            give(words, to: kitten, snapshot: file, as: corrected.contains(kitten) ? .correction : .work, asked: asked, onStarted: lands(CatWords.passedOnToKitten, startingIn: .of(kitten), routeKind: routeKind, kitten: kitten, title: fallbackTitle))
            copies.removeAll { $0 == kitten }
        }
        if isFresh, handedOn, file == nil { messagesQuick.reset() }
        if !handedOn {
            updateShadesRoute(echoID) {
                if $0.kind == .routing {
                    $0.kind = .failed
                    $0.note = CatWords.noReply
                }
            }
            close(.stopped(CatWords.noReply))
        }
    }

    private func sendLockedDown(_ words: String, echoID: String, file: ScreenSnapshot?) {
        let sentAt = now()
        let fallbackTitle = String(words.prefix { !$0.isNewline }.prefix(60))
        sendLockedDown(words, snapshot: file, youPicked: true) { [weak self] sent in
            guard let self else { return }
            guard let id = sent.landing.thread else {
                guard case .stopped(let why) = sent.landing else { return }
                self.channels.failed(echoID, because: why)
                return self.updateShadesRoute(echoID) {
                    $0.kind = .failed
                    $0.note = why
                }
            }
            self.channels.delivered(echoID)
            let kitten = sent.kitten
            if sent.startsThread, let kitten {
                self.messagesThreads[id] = self.messagesThreads[id] ?? sentAt
                self.channels.sent(ChannelMessage(exchangeID: "started-\(echoID)", kind: .ask, speaker: .you, text: words, at: sentAt, threadID: id, threadTitle: ""), in: .of(kitten))
            }
            let listed = self.latestThreads.first { $0.id == id }
            let threadTitle = listed.map { thread in kitten.map { ChannelBook.title(of: thread.title, owner: $0) } ?? thread.title } ?? fallbackTitle
            self.updateShadesRoute(echoID) {
                $0.kind = .lockdown
                $0.kittenID = kitten?.id
                $0.kittenName = kitten?.name
                $0.threadID = id
                $0.threadTitle = threadTitle
                $0.note = nil
            }
            self.catSays(sent.startsThread ? CatWords.passedOnToKitten : CatWords.passedOnToSession)
        }
    }

    private enum RouterTurnOutcome {
        case finished(ReplyHoldback.Reading, threadID: String)
        case usageLimited(message: String, resetAt: Date?, threadID: String?)
        case failed
    }

    private func routerTurn(_ stream: AsyncThrowingStream<AgentReplyEvent, Error>, model: ModelChoice, joins: Bool = true, echoID: String) async -> RouterTurnOutcome {
        var holdback = ReplyHoldback()
        var fullText: String?
        var thread: String?
        var raised: Set<String> = []
        do {
            for try await event in stream {
                switch event {
                case .started(let threadID):
                    thread = threadID
                    if joins { messagesQuick.use(threadID, on: model, at: now()) }
                    watch.markQuick(threadID)
                    channels.delivered(echoID)
                case .text(let delta):
                    _ = holdback.add(delta)
                case .needsApproval(let request):
                    raised.insert(request.id)
                    addApproval(request)
                case .finished(let text):
                    runEnded(asking: raised)
                    fullText = text
                case .usageLimited(let message, let resetAt):
                    runEnded(asking: raised)
                    return .usageLimited(message: message, resetAt: resetAt, threadID: thread)
                case .failed:
                    runEnded(asking: raised)
                    return .failed
                }
            }
        } catch {
            if fullText == nil { return .failed }
        }
        guard let thread else { return .failed }
        return .finished(holdback.read(fullText: fullText), threadID: thread)
    }

    private func catSays(_ text: String, thread: String? = nil) {
        guard channels.isOpen else { return post(caption: CatWords.shades, text: text, threadID: nil) }
        let message = ChannelMessage(exchangeID: "cat-\(UUID().uuidString)", kind: .reply, speaker: .cat, text: text, at: now(), threadID: thread ?? "", threadTitle: "")
        channels.sent(message, in: .shades, alsoSent: thread != nil)
    }

    func answer(_ question: AgentQuestion, with answers: [[String]]) {
        guard !answeredQuestions.contains(question.id), let asked = latestThreads.lazy.compactMap(\.pendingQuestion).first(where: { $0.id == question.id }) else { return }
        guard asked.shown == question.shown else { return say(CatWords.changedSince) }
        dropPhonePush(alertID: question.id)
        answeredQuestions.insert(question.id)
        channels.refresh()
        Task { [backend] in
            do {
                try await backend.answer(question, with: answers)
            } catch {
                answeredQuestions.remove(question.id)
                channels.refresh()
                say(error is QuestionChanged ? CatWords.changedSince : CatWords.approvalFailed)
            }
        }
    }
}
