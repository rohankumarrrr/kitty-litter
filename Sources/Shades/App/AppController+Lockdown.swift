import Foundation
import ShadesCore

struct LockdownLanding {
    var landing: Landing
    var kitten: Kitten?
    var startsThread = false
}

extension AppController {
    var lockedDownKitten: Kitten? {
        guard let id = settings.lockdown?.kitten else { return nil }
        return loadKittens().first { $0.id == id && !$0.planned }
    }

    var isHolding: Bool { settings.doNotDisturb || settings.lockdown != nil }

    func lockdownPicked(_ kitten: Kitten) {
        guard settings.lockdown?.kitten != kitten.id else { return lockdownOff() }
        var updated = settings
        updated.lockdown = Lockdown(kitten: kitten.id)
        apply(updated)
    }

    func lockdownOff() {
        var updated = settings
        updated.lockdown = nil
        apply(updated)
    }

    func lockdownNewThread() {
        guard settings.lockdown?.thread != nil else { return }
        var updated = settings
        updated.lockdown?.thread = nil
        apply(updated)
    }

    func lockdownChanged() {
        if settings.lockdown != nil {
            putAway()
            dropDisallowedPhonePushes()
            catchingUp = false
        } else {
            catchingUp = !settings.doNotDisturb && !awayNow.isEmpty
            checkClaudeUsageNotification()
        }
        channels.refresh()
        renderBubble()
        healthTask = Task { await runHealthCheck() }
    }

    var askable: [ApprovalRequest] {
        approvals.pending.filter { !lockdownHolds(.approval($0.id)) }
    }

    func lockdownHolds(_ missed: Missed) -> Bool {
        guard let lockdown = settings.lockdown else { return false }
        guard let id = listedThread(of: missed) else { return true }
        if id == lockdown.thread { return false }
        guard let kitten = lockedDownKitten, let thread = latestThreads.first(where: { $0.id == id }) else { return true }
        return KittenBoard.owner(of: thread, among: loadKittens()) != kitten
    }

    func sendLockedDown(
        _ words: String,
        snapshot: ScreenSnapshot?,
        youPicked: Bool = false,
        asked: Int? = nil,
        landed: ((LockdownLanding) -> Void)? = nil
    ) {
        let asked = asked ?? questionsAsked
        let previous = lockdownTurn
        lockdownTurn = Task {
            await previous?.value
            guard let kitten = lockedDownKitten else {
                landed?(LockdownLanding(landing: .stopped(CatWords.didntStart)))
                return say(settings.lockdown == .holdingEverything ? CatWords.lockdownUnreadable : CatWords.lockdownKittenGone)
            }
            await waitForThreadList()
            if let id = settings.lockdown?.thread, let thread = pinnedThread(id, of: kitten) {
                forward(words, to: thread, snapshot: snapshot, youPicked: youPicked, behavior: settings.followUpBehavior, asked: asked, landed: { landing in
                    landed?(LockdownLanding(landing: landing, kitten: kitten))
                })
                return
            }
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                var finished = false
                func finish() {
                    guard !finished else { return }
                    finished = true
                    done.resume()
                }
                give(words, to: kitten, snapshot: snapshot, youPicked: youPicked, asked: asked, onStarted: { landing in
                    if let id = landing.thread { self.keepLockdownThread(id, of: kitten) }
                    landed?(LockdownLanding(landing: landing, kitten: kitten, startsThread: true))
                    finish()
                })
            }
        }
    }

    private func pinnedThread(_ id: String, of kitten: Kitten) -> AgentThread? {
        if let listed = latestThreads.first(where: { $0.id == id }) { return listed }
        guard lockdownStarted == id || !threadListArrived else { return nil }
        return AgentThread(id: id, title: kitten.name, projectTitle: kitten.name, status: .running, model: frontierModel(waitsForClaude: kittens(behind: kitten).contains(where: \.waitsForClaude)).model, updatedAt: now(), projectPath: kitten.workspace)
    }

    func keepLockdownThread(_ id: String, of kitten: Kitten) {
        guard settings.lockdown?.kitten == kitten.id else { return }
        lockdownStarted = id
        var updated = settings
        updated.lockdown?.thread = id
        apply(updated)
    }
}
