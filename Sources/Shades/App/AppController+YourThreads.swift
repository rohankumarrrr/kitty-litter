import Foundation
import ShadesCore

extension AppController {
    func mayRead(_ thread: AgentThread, by kitten: Kitten?) -> Bool {
        let isPrivate = settings.privateFolders.flatMap { $0.hold(thread) }
        return kitten == nil ? isPrivate == false : isPrivate != true
    }

    func isYourOwn(_ thread: AgentThread) -> Bool {
        thread.lastWordsFromYouAt != nil && !thread.isDelegated && !thread.isLiveTest
            && !hiddenThreads.contains(thread.id) && !watch.isQuick(thread.id) && !inRouterFolder(thread.projectPath)
            && mayRead(thread, by: nil)
    }

    func isOwed(_ thread: AgentThread) -> Bool {
        kitten(of: thread) == nil ? inbox.owesYours(thread) && isYourOwn(thread) : inbox.owes(thread)
    }

    func yourLastWords(in thread: AgentThread) async throws -> Date? {
        guard let said = await backend.exchanges(threadID: thread.id) else { throw CocoaError(.fileReadUnknown) }
        return said.filter { $0.asker == .you && !$0.isTheKittyLittersOwnNote }.map(\.askedAt).max()
    }
}
