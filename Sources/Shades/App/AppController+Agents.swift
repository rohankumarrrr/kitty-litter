import Foundation
import ShadesCore

extension AppController {
    func connect() async {
        do {
            try await backend.connect()
            refreshClaudeUsageIfNeeded()
        } catch {
            stage.showStatus(CatWords.cantReachT3, needsYou: false)
            say(CatWords.problem(error, while: .agents), unasked: true)
        }
    }

    private static let updatesTimed = 10

    var quickestUpdate: Duration? {
        updateTimes.count < Self.updatesTimed ? nil : updateTimes.min()
    }

    func threadsChanged(_ threads: [AgentThread]) {
        let started = SuspendingClock.now
        defer { updateTimes = Array((updateTimes + [SuspendingClock.now - started]).suffix(Self.updatesTimed)) }
        tidyLeftoverSummaries(threads)
        hideTestThreads(threads)
        let previousQuestions = latestThreads.compactMap(\.pendingQuestion)
        let threads = claudeLimit.followMoves(in: threads)
        latestThreads = threads
        if !threadListArrived, health?.contains(HealthCheck.cantReachT3) == true {
            healthTask = Task { await runHealthCheck() }
        }
        if !threadListArrived {
            Task { [weak self, warmDelay] in
                try? await Task.sleep(for: warmDelay)
                guard let self else { return }
                self.channels.warm(threads: self.latestThreads)
            }
        }
        threadListArrived = true
        if inbox.clearMovedStopped(in: threads) { keepInbox() }
        applyPendingPhoneHubReads(in: threads)
        pruneStoppedChildrenNotices(with: threads)
        updateClaudeLimit(from: threads)
        refreshClaudeUsageIfNeeded()
        for thread in threads where isWithShades(thread) { watch.markQuick(thread.id) }
        let asked = Set(threads.compactMap(\.pendingQuestion?.id))
        answeredQuestions.formIntersection(asked)
        let events = watch.update(threads)
        let hadApprovals = !approvals.isEmpty
        let previousApprovals = approvals.pending
        approvals.sync(with: threads.filter { !hiddenThreads.contains($0.id) })
        if approvals.pending != previousApprovals {
            approvalsChanged(hadApprovals: hadApprovals)
        } else {
            if threads.compactMap(\.pendingQuestion) != previousQuestions {
                channels.refresh()
                renderBubble()
            }
            notifyNeedsYou()
        }
        dropAnsweredQuestions(threads)

        stage.catAgentsBusy(watch.isBusy)
        stage.showStatus(watch.summary, needsYou: watch.needsYouCount > 0)
        refreshStatus()
        if stage.isKittensVisible { stage.showKittens(kittenStatuses) }
        channels.threadsChanged(threads)
        if phoneHub != nil, phoneHubRepositories.isEmpty, !threads.isEmpty {
            refreshPhoneHubRepositories()
        }
        phoneHub?.scheduleSnapshotSync()
        updateVocabulary(threads)

        for event in events {
            switch event {
            case .finished(let thread):
                if inbox.wasStoppedByYou(thread) { continue }
                stage.catCelebrate()
                if !goesToInbox(thread) { reportOn(thread) }
            case .turnEnded(let thread):
                if inbox.wasStoppedByYou(thread) { continue }
                if !goesToInbox(thread) { reportOn(thread) }
            case .failed(let thread):
                if inbox.wasStoppedByYou(thread) { continue }
                dropScreenWarning(for: thread.id, run: thread.lastRunID)
                if !goesToInbox(thread) { reportOn(thread) }
            case .hasQuestion(let question):
                announce(question)
            }
        }
        dropScreenWarnings(forFailuresIn: threads)
        if inbox.follow(threads, at: now()) {
            keepInbox()
            inboxChanged()
        }
        reconcilePhonePushes(with: threads)
        fileOwedReports()
        raiseWhatNobodyTookUp()
        retireStaleChanges()
        takeBackReadingsOnlyYouCanAnswer()
    }

    private func hideTestThreads(_ threads: [AgentThread]) {
        guard hidesTestThreads else { return }
        for thread in threads where thread.isLiveTest {
            hiddenThreads.insert(thread.id)
            watch.markQuick(thread.id)
        }
    }

    var kittenStatuses: [KittenStatus] {
        KittenBoard.statuses(kittens: loadKittens(), threads: latestThreads.filter { !isWithShades($0) })
    }

    func kittensPressed() {
        if stage.isKittensVisible {
            stage.hideKittens()
        } else {
            stage.showKittens(kittenStatuses)
        }
    }

    func kittenPressed(_ status: KittenStatus) {
        guard let threadID = status.threadID else { return channelsPressed(selecting: .channel(.of(status.kitten))) }
        showInMessages(threadID)
    }

    func updateVocabulary(_ threads: [AgentThread]) {
        let words = Array(Set(settings.vocabulary + projectNames + threads.compactMap(\.projectTitle))).sorted()
        guard words != vocabulary else { return }
        vocabulary = words
        voice.setVocabulary(words)
    }

    func addApproval(_ request: ApprovalRequest) {
        let hadApprovals = !approvals.isEmpty
        approvals.add(request)
        approvalsChanged(hadApprovals: hadApprovals)
    }

    func approvalsChanged(hadApprovals: Bool) {
        channels.refresh()
        notifyNeedsYou()
        let comes = approvals.pending.map { mayPopUp(.approval($0.id)) }.contains(true)
        let hadApprovals = hadApprovals && (hadAskable || askable.isEmpty)
        hadAskable = !askable.isEmpty
        if approvals.isEmpty {
            approvalsOnShow = false
            approvalsHidden = false
            if catIsAway {
                catIsAway = false
                catFollowsReply()
            }
        } else if !hadApprovals, !comes {
            approvalsOnShow = true
            approvalsHidden = true
        } else if !hadApprovals {
            approvalsOnShow = false
            approvalsHidden = false
            catIsAway = true
            stage.catComeToYou { [weak self] in
                self?.approvalsOnShow = true
                self?.renderBubble()
            }
        }
        renderBubble()
    }

    func answer(_ request: ApprovalRequest, _ decision: ApprovalDecision) {
        guard let asked = approvals.pending.first(where: { $0.id == request.id }) else { return }
        guard asked.shown == request.shown else { return say(CatWords.changedSince) }
        dropPhonePush(alertID: request.id)
        let hadApprovals = !approvals.isEmpty
        approvals.answer(request.id)
        approvalsChanged(hadApprovals: hadApprovals)
        Task { [backend] in
            do {
                try await backend.respond(to: request, with: decision)
            } catch {
                let changed = error as? ApprovalChanged
                let hadApprovals = !approvals.isEmpty
                approvals.restore(changed?.now ?? request)
                approvalsChanged(hadApprovals: hadApprovals)
                say(changed == nil ? CatWords.approvalFailed : CatWords.changedSince)
            }
        }
    }

    func ignore(_ request: ApprovalRequest) {
        guard let asked = approvals.pending.first(where: { $0.id == request.id }), asked.shown == request.shown else { return }
        dropPhonePush(alertID: request.id)
        let hadApprovals = !approvals.isEmpty
        approvals.answer(request.id)
        approvalsChanged(hadApprovals: hadApprovals)
    }

    func runEnded(asking ids: Set<String>) {
        let hadApprovals = !approvals.isEmpty
        if approvals.runEnded(asking: ids) { approvalsChanged(hadApprovals: hadApprovals) }
    }
}
