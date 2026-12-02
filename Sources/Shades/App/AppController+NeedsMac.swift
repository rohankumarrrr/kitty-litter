import Foundation
import ShadesCore

struct ComingHere {
    var move: SentToServer.Move
    var kitten: Kitten
    var projectID: String
}

extension AppController {
    func noteSentToServer(_ words: String, in threadID: String, withScreen: Bool, correction: Bool = false) -> String? {
        let listed = latestThreads.first { $0.id == threadID } ?? channels.listed(threadID)
        let launched = inbox.sentToServer.kittenLaunched(in: threadID)
        guard listed.map({ $0.machine == .server }) ?? (launched != nil) else { return nil }
        let owners = loadKittens().filter { KittenBoard.belongs(title: "", projectPath: listed?.projectPath, to: $0) }
        guard let kitten = launched ?? (owners.count == 1 ? owners[0].id : nil) else { return nil }
        let message = SentToServer.Message(words, in: threadID, for: kitten, withScreen: withScreen, correction: correction, at: now())
        inbox.sentToServer.sent(message)
        keepInbox()
        return message.id
    }

    func didntSendToServer(_ id: String?) {
        guard let id else { return }
        inbox.sentToServer.didntSend(id)
        keepInbox()
    }

    func comingHere(in runs: [EndedRun], of thread: AgentThread) async throws -> ComingHere? {
        guard thread.machine == .server, let run = runs.last(where: { ChangeRequests.needsMac(in: $0.report) }),
              let asked = try await move(of: run, in: thread), let kitten = await kittenToBring(asked, from: thread)
        else { return nil }
        guard let projectID = await backend.projectID(atPath: kitten.workspace) else {
            say(CatWords.notSetUp(kitten), unasked: true)
            return nil
        }
        await bringLevel(kitten.folder)
        return try await move(of: run, in: thread).map { ComingHere(move: $0, kitten: kitten, projectID: projectID) }
    }

    private func move(of run: EndedRun, in thread: AgentThread) async throws -> SentToServer.Move? {
        guard let said = await backend.exchanges(threadID: thread.id) else { throw ServerOutOfReach() }
        return inbox.sentToServer.move(of: run.id, in: thread.id, said: said, at: now())
    }

    private func kittenToBring(_ move: SentToServer.Move, from thread: AgentThread) async -> Kitten? {
        guard let kitten = loadKittens().first(where: { $0.id == move.kitten }), kitten.runsOn == .server, mayHaveScreen(kitten) else { return nil }
        if inbox.sentToServer.kittenLaunched(in: thread.id) != nil { return kitten }
        return await isClearOfScreenlessKittens(thread) ? kitten : nil
    }

    func bringHere(_ coming: ComingHere) async {
        guard !inboxSaveFailed else { return say(CatWords.didntStart, unasked: true) }
        let move = coming.move
        let landing = await withCheckedContinuation { (landed: CheckedContinuation<Landing, Never>) in
            var waiting: CheckedContinuation<Landing, Never>? = landed
            startFrontier(
                title: nil,
                text: Prompts.broughtHere(
                    coming.kitten,
                    words: move.words,
                    screenLeftOut: move.withScreen,
                    correction: move.correction,
                    from: move.thread,
                    on: settings.server?.environmentID ?? ""
                ),
                snapshot: nil,
                projectID: coming.projectID,
                kitten: coming.kitten,
                as: move.correction ? .correction : .work,
                youPicked: true,
                place: .thisMacAskedFor(by: move.thread, hadScreen: move.withScreen),
                onStarted: {
                    waiting?.resume(returning: $0)
                    waiting = nil
                }
            )
        }
        guard let id = landing.thread else { return }
        dropScreenWarning(for: move.thread)
        inbox.sentToServer.started(move, as: id, at: now())
        keepInbox()
        if let since = messagesThreads[move.thread] { messagesThreads[id] = since }
        if settings.lockdown?.thread == move.thread { keepLockdownThread(id, of: coming.kitten) }
    }
}
