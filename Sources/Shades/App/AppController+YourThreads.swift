import Foundation
import ShadesCore

extension AppController {
    func mayRead(_ thread: AgentThread, by kitten: Kitten?) -> Bool {
        kitten == nil ? !thread.folders.isEmpty && settings.privateFolders?.hold(thread) == false : !isHeldBack(thread)
    }

    func isHeldBack(_ thread: AgentThread) -> Bool {
        settings.privateFolders?.holdsBack(thread) == true
    }

    func isPrivate(_ thread: AgentThread) -> Bool {
        settings.privateFolders?.hold(thread) == true
    }

    func mayReadLauncher(_ id: String) async -> Bool {
        if let listed = latestThreads.first(where: { $0.id == id }) { return mayRead(listed, by: kitten(of: listed)) }
        guard let origin = await backend.origin(of: id) else { return false }
        var thread = AgentThread(id: id, title: origin.title, projectTitle: nil, status: .completed, model: "", updatedAt: now(), projectPath: origin.projectPath)
        thread.machine = origin.machine
        thread.folders = origin.folders
        thread.isPrivateOnServer = origin.isPrivateOnServer
        return mayRead(thread, by: kitten(of: thread))
    }

    func isYourOwn(_ thread: AgentThread) -> Bool {
        thread.lastWordsFromYouAt != nil && !thread.isDelegated && !thread.isLiveTest
            && !hiddenThreads.contains(thread.id) && !watch.isQuick(thread.id) && !inRouterFolder(thread.projectPath)
            && mayRead(thread, by: nil)
    }

    func isOwed(_ thread: AgentThread) -> Bool {
        kitten(of: thread) == nil ? inbox.owesYours(thread) && isYourOwn(thread) : inbox.owes(thread)
    }

    func yourLastWords(in said: [Exchange]) -> Date? {
        said.filter { $0.asker == .you && !$0.isTheKittyLittersOwnNote }.map(\.askedAt).max()
    }
}
