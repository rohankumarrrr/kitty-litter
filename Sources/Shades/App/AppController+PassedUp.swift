import Foundation
import ShadesCore

struct Judged: Equatable {
    var passed: PassedUp
    var launcher: RunLook?
    var isLate: Bool
}

extension AppController {
    static let lateAfter: TimeInterval = 600

    func raiseWhatNobodyTookUp() {
        guard threadListArrived else { return }
        for (id, passed) in inbox.passedUp where !judging.contains(id) {
            guard let thread = latestThreads.first(where: { $0.id == id }), (thread.settledAt ?? .distantPast) <= passed.at else {
                dropPassedUp(id, passed)
                continue
            }
            let launcher = latestThreads.first { $0.id == passed.launcher }
            let state = Judged(passed: passed, launcher: launcher.map(RunLook.init), isLate: isLate(passed))
            guard judged[id] != state, isAtRest(thread), launcher.map(isAtRest) ?? state.isLate else { continue }
            judged[id] = state
            judging.insert(id)
            Task {
                await raise(passed, by: thread, isLate: state.isLate)
                judging.remove(id)
            }
        }
    }

    func isStuck(_ passed: PassedUp, by thread: AgentThread) -> Bool {
        thread.isOver && isLate(passed) && latestThreads.first { $0.id == passed.launcher }?.isOver != false
    }

    private func isLate(_ passed: PassedUp) -> Bool {
        now().timeIntervalSince(passed.at) > Self.lateAfter
    }

    private func isAtRest(_ thread: AgentThread) -> Bool {
        thread.isOver && readers[thread.id] == nil && !isOwed(thread)
    }

    private func dropPassedUp(_ id: String, _ passed: PassedUp) {
        guard inbox.passedUp[id] == passed else { return }
        inbox.passUp(id, nil)
        judged[id] = nil
        keepInbox()
    }

    private func raise(_ passed: PassedUp, by thread: AgentThread, isLate: Bool) async {
        guard mayRead(thread, by: kitten(of: thread)) else { return dropPassedUp(thread.id, passed) }
        let said = await backend.exchanges(threadID: passed.launcher)
        let heard = said.flatMap { passed.heard(in: $0, from: thread.id) }
        guard heard?.reply != nil || heard?.failure != nil || isLate, let ended = try? await backend.endedRuns(of: thread) else { return }
        let report = ended.drop { $0.id != passed.firstRun }.compactMap(\.report).joined(separator: "\n\n")
        guard !report.isEmpty else { return dropPassedUp(thread.id, passed) }
        guard let sorted = await sort(readable(report), of: thread, failed: false) else { return }
        guard let decision = sorted.decision else { return dropPassedUp(thread.id, passed) }
        if let reply = heard?.reply, await isInHand(decision, of: thread, passed: passed, reply: reply) { return dropPassedUp(thread.id, passed) }
        guard inbox.passedUp[thread.id] == passed else { return }
        dropPassedUp(thread.id, passed)
        if let heard, said?.last?.id == heard.id { inbox.passUp(passed.launcher, nil) }
        flag(decision, of: thread, report: report)
    }

    private func isInHand(_ decision: String, of thread: AgentThread, passed: PassedUp, reply: String) async -> Bool {
        let launcher = latestThreads.first { $0.id == passed.launcher }
        let owner = launcher.flatMap(kitten(of:))
        let asksYouHere = owner != nil || launcher.map(isYourOwn) == true
        if asksYouHere, inbox.askedYou(passed.launcher, since: passed.at) { return true }
        guard let launcher, mayRead(launcher, by: owner) else { return false }
        let prompt = Prompts.whoHasIt(decision, title: thread.title, launcherSaid: readable(reply) ?? "")
        switch await readOff(prompt, about: thread, LauncherAnswer.init(reply:)) {
        case .handled?: return true
        case .passed?: return asksYouHere && inbox.passedUp[passed.launcher] != nil
        case .left?, nil: return false
        }
    }
}
