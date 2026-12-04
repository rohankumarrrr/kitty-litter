import Foundation
import ShadesCore

struct NeedsYouAlert: Equatable {
    enum Kind: Equatable {
        case approval, question, decision, finished
    }

    var id: String
    var kind: Kind
    var who: String?
    var threadID: String

    init(id: String, kind: Kind, who: String?, threadID: String) {
        self.id = id
        self.kind = kind
        self.who = who
        self.threadID = threadID
    }

    init(_ pushed: PhonePushAlert) {
        self.id = pushed.id
        self.kind = switch pushed.kind {
        case .approval: .approval
        case .question: .question
        case .decision: .decision
        case .finished: .finished
        }
        self.who = pushed.who
        self.threadID = pushed.threadID
    }

    var missed: Missed {
        switch kind {
        case .approval: .approval(id)
        case .question: .question(id)
        case .decision, .finished: .thread(threadID)
        }
    }

    func phonePush(key: String? = nil, opening: String) -> PhonePushAlert {
        let kind: PhonePushAlert.Kind = switch self.kind {
        case .approval: .approval
        case .question: .question
        case .decision: .decision
        case .finished: .finished
        }
        return PhonePushAlert(id: id, key: key ?? id, kind: kind, who: who, threadID: threadID, opening: opening)
    }
}

extension AppController {
    func notifyNeedsYou() {
        showNeedsYouCount()
        let waiting = waiting
        let items: [(kind: NeedsYouAlert.Kind, id: String, threadID: String, title: String, at: Date?)] =
            waiting.approvals.map { (.approval, $0.id, waiting.listed[$0.id] ?? $0.threadID, $0.threadTitle, $0.createdAt) }
            + waiting.questions.map { (.question, $0.id, waiting.listed[$0.id] ?? $0.threadID, $0.threadTitle, $0.askedAt) }
            + waiting.reports.filter(\.needsYou).map { (.decision, $0.id, $0.threadID, $0.threadTitle, $0.at) }
        let current = items.filter { item in
            !AgentThread.isLiveTest(title: item.title) && latestThreads.first { $0.id == item.threadID }?.isLiveTest != true
        }
        let ids = Set(current.map(\.id))
        let gone = showing.subtracting(ids)
        if !gone.isEmpty { withdrawNotifications(gone.sorted()) }
        showing.formIntersection(ids)
        if threadListArrived {
            let dropped = phonePushHold.drop { $0.alert.kind != .finished && !ids.contains($0.alert.id) }
            if !dropped.isEmpty { schedulePhonePushFlush() }
        }
        let fresh = current.filter { ($0.at ?? launchedAt) >= launchedAt && !notified.contains($0.id) }
        guard !fresh.isEmpty else { return }
        let kittens = loadKittens()
        for item in fresh {
            notified.insert(item.id)
            let thread = latestThreads.first { $0.id == item.threadID }
            let owner = waiting.owners[item.id] ?? thread.flatMap { KittenBoard.owner(of: $0, among: kittens) }?.id
            if tell(NeedsYouAlert(id: item.id, kind: item.kind, who: kittens.first { $0.id == owner }?.name, threadID: item.threadID)) {
                showing.insert(item.id)
            }
        }
    }

    func notifyFinished(_ thread: AgentThread, by kitten: Kitten?) async {
        guard settings.notifyFinished != .off, !thread.isLiveTest else { return }
        let stamp = thread.lastRunID
            ?? thread.lastRunEndedAt.map { String($0.timeIntervalSinceReferenceDate) }
            ?? String(now().timeIntervalSinceReferenceDate)
        let key = "finished:\(thread.id):\(stamp)"
        let alert = NeedsYouAlert(id: thread.id, kind: .finished, who: kitten?.name, threadID: thread.id)
        switch settings.notifyFinished {
        case .off:
            return
        case .whenAway:
            guard await askedByYou(thread) else { return }
            if mayPopUp(alert.missed, on: .phone) {
                queuePhonePush(alert, key: key, onlyWhenAway: true)
            }
        case .on:
            tell(alert, key: key)
        }
    }

    func askedByYou(_ thread: AgentThread) async -> Bool {
        if let said = await backend.exchanges(threadID: thread.id), !said.isEmpty {
            let opener = thread.lastRunID.flatMap { run in said.first { $0.opensRun == run } } ?? said.last
            if let opener {
                if opener.asker == .schedule { return false }
                if opener.passesOnReportOf != nil { return false }
                if opener.asker == .you {
                    if !opener.isTheKittyLittersOwnNote { return true }
                    return isForYou(thread.id)
                        || said.contains { $0.asker == .you && !$0.isTheKittyLittersOwnNote }
                        || (!thread.startedByAgent && !thread.isDelegated)
                }
                return isForYou(thread.id)
            }
        }
        return isForYou(thread.id) || (!thread.startedByAgent && !thread.isDelegated)
    }

    @discardableResult
    private func tell(_ alert: NeedsYouAlert, key: String? = nil) -> Bool {
        let onMac = mayPopUp(alert.missed)
        let toPhone = mayPopUp(alert.missed, on: .phone)
        if onMac { notify(alert) }
        if toPhone { queuePhonePush(alert, key: key) }
        return onMac
    }

    private func queuePhonePush(_ alert: NeedsYouAlert, key: String? = nil, onlyWhenAway: Bool = false) {
        guard phone != nil, settings.phone else { return }
        let home = messagesHome(ofThread: alert.threadID).flatMap { $0 == .shades && onPhone[alert.threadID] == nil ? nil : $0 }
        let opens = home.map { ChannelSelection.thread(alert.threadID, in: .channel($0)) } ?? .activity
        let push = alert.phonePush(key: key, opening: PhonePlace.key(opens))
        if let immediate = phonePushHold.enqueue(push, atMac: isAtMac(), onlyWhenAway: onlyWhenAway, delay: phonePushDelay, at: now()) {
            dispatchPhonePush(immediate)
        }
        schedulePhonePushFlush()
    }

    private func dispatchPhonePush(_ alert: PhonePushAlert) {
        phone?.pushes.push(NeedsYouAlert(alert), opening: alert.opening, now: now())
    }

    func schedulePhonePushFlush() {
        phonePushTask?.cancel()
        phonePushTask = nil
        guard let sendAt = phonePushHold.nextSendAt else { return }
        let wait = max(sendAt.timeIntervalSince(now()), 0)
        phonePushTask = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard let self, !Task.isCancelled else { return }
            self.flushPhonePushes()
        }
    }

    func flushPhonePushes() {
        dropDisallowedPhonePushes()
        let due = phonePushHold.flush(at: now(), atMac: isAtMac())
        for alert in due { dispatchPhonePush(alert) }
        schedulePhonePushFlush()
    }

    func macLeft() {
        dropDisallowedPhonePushes()
        let due = phonePushHold.macLeft(at: now())
        for alert in due { dispatchPhonePush(alert) }
        schedulePhonePushFlush()
    }

    func macWoke() {
        flushPhonePushes()
    }

    func reconcilePhonePushes(with threads: [AgentThread]) {
        guard !phonePushHold.waiting.isEmpty else { return }
        let currentWaiting = waiting
        let approvalIDs = Set(currentWaiting.approvals.map(\.id))
        let questionIDs = Set(currentWaiting.questions.map(\.id))
        let decisionIDs = Set(currentWaiting.reports.filter(\.needsYou).map(\.id))
        let byID = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
        phonePushHold.reconcile { item in
            guard phoneAllowsWaiting(item) else { return false }
            if let thread = byID[item.alert.threadID] {
                if let visited = thread.lastVisitedAt, visited >= item.queuedAt { return false }
                if let replied = thread.lastWordsFromYouAt, replied >= item.queuedAt { return false }
                if item.alert.kind == .finished, thread.wasSeenInT3 { return false }
            }
            switch item.alert.kind {
            case .approval: return approvalIDs.contains(item.alert.id)
            case .question: return questionIDs.contains(item.alert.id)
            case .decision: return decisionIDs.contains(item.alert.id)
            case .finished: return true
            }
        }
        flushPhonePushes()
    }

    private func phoneAllowsWaiting(_ item: PhonePushHold.Waiting) -> Bool {
        guard phone != nil, settings.phone else { return false }
        let missed = NeedsYouAlert(item.alert).missed
        guard channelAllows(missed, on: .phone), !settings.doNotDisturb, !lockdownHolds(missed) else { return false }
        if item.alert.kind == .finished {
            if settings.notifyFinished == .off { return false }
            if settings.notifyFinished == .whenAway, !item.onlyWhenAway { return false }
        }
        return true
    }

    func dropDisallowedPhonePushes() {
        guard !phonePushHold.waiting.isEmpty else { return }
        let dropped = phonePushHold.drop { !phoneAllowsWaiting($0) }
        guard !dropped.isEmpty else { return }
        for item in dropped {
            let missed = NeedsYouAlert(item.alert).missed
            if settings.doNotDisturb || lockdownHolds(missed), channelAllows(missed, on: .phone) {
                keepMissedForLater(missed)
            }
        }
        schedulePhonePushFlush()
    }

    func clearWaitingPhonePushes() {
        if !phonePushHold.dropAll().isEmpty { schedulePhonePushFlush() }
    }

    func dropPhonePush(alertID: String) {
        if phonePushHold.drop(alertID: alertID) { schedulePhonePushFlush() }
    }

    func dropPhonePush(threadID: String) {
        if phonePushHold.drop(threadID: threadID) { schedulePhonePushFlush() }
    }

    func dropPhonePushesSeen(in selection: ChannelSelection, keepingUnread kept: Set<String>) {
        guard !phonePushHold.waiting.isEmpty else { return }
        let visible = Set(channels.threads(in: selection).map(\.id))
        let dropped = phonePushHold.drop { item in
            let threadID = item.alert.threadID
            guard !kept.contains(threadID) else { return false }
            if selection.thread == threadID { return true }
            if visible.contains(threadID) { return true }
            if selection.place == .activity, item.alert.kind != .finished { return true }
            return false
        }
        if !dropped.isEmpty { schedulePhonePushFlush() }
    }
}
