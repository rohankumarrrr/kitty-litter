import Foundation
import ShadesCore

extension AppController {
    func noteSentToServer(_ words: String, in threadID: String, withScreen: Bool) {
        let listed = latestThreads.first { $0.id == threadID } ?? channels.listed(threadID)
        guard listed.map({ $0.machine == .server }) ?? inbox.sentToServer.holdsWords(sentIn: threadID) else { return }
        inbox.sentToServer(words, in: threadID, withScreen: withScreen, at: now())
        keepInbox()
    }

    func moveHere(of run: EndedRun, in thread: AgentThread, said: [Exchange]) -> (move: SentToServer.Move, kitten: Kitten)? {
        guard thread.machine == .server, ChangeRequests.needsMac(in: run.report) else { return nil }
        let owners = loadKittens().filter { KittenBoard.belongs(title: "", projectPath: thread.projectPath, to: $0) }
        guard owners.count == 1, let kitten = owners.first, kitten.runsOn == .server, mayHaveScreen(kitten),
              let move = inbox.sentToServer.move(of: run.id, in: thread.id, said: said, at: now())
        else { return nil }
        return (move, kitten)
    }

    func bringHere(_ move: SentToServer.Move, _ kitten: Kitten) async {
        guard !inboxSaveFailed else { return say(CatWords.didntStart, unasked: true) }
        guard let projectID = await backend.projectID(atPath: kitten.workspace) else { return say(CatWords.notSetUp(kitten), unasked: true) }
        dropScreenWarning(for: move.thread)
        startFrontier(
            title: nil,
            text: Prompts.broughtHere(kitten, words: move.words, screenLeftOut: move.withScreen, from: move.thread, on: settings.server?.environmentID ?? ""),
            snapshot: nil,
            projectID: projectID,
            kitten: kitten,
            youPicked: true,
            place: .thisMacAskedFor(by: move.thread),
            onStarted: { [weak self] landing in
                guard let self, let id = landing.thread else { return }
                if let since = messagesThreads[move.thread] { messagesThreads[id] = since }
                if settings.lockdown?.thread == move.thread { keepLockdownThread(id, of: kitten) }
            }
        )
    }
}
