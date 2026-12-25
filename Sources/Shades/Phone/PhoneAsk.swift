import Foundation
import ShadesContext
import ShadesCore

struct PhoneAsk: Decodable {
    var act: String
    var key: String?
    var text: String?
    var id: String?
    var ids: [String]?
    var value: String?
    var answers: [[String]]?
    var kind: String?
    var also: Bool?
    var files: [String]?
    var shown: String?

    private func isOn(_ card: ShownCard) -> Bool { card.id == id && card.proof == shown }

    private func report(in book: ChannelBook) -> InboxEntry? {
        book.waiting.reports.first { $0.id == id }.flatMap { isOn($0.shown) ? $0 : nil }
    }

    func action(in book: ChannelBook, newTopic: () -> String, file uploaded: (String) -> Drop? = { _ in nil }, now: () -> Date = Date.init) -> (action: MessagesAction, opens: String?)? {
        switch act {
        case "send":
            let words = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ids = files ?? []
            let attached = ids.compactMap(uploaded)
            guard let key, !words.isEmpty || !attached.isEmpty, attached.count == ids.count, Set(ids).count == ids.count, ids.count <= Drop.mostAtOnce else { return nil }
            let place = PhonePlace(key, in: book)
            guard let target = place.target, attached.isEmpty || target.takesFiles else { return nil }
            switch target {
            case .router:
                if book.waiting.lockdown == nil, let kitten = MessageTarget.mentioned(in: words, among: book.mentionable) {
                    let topic = newTopic()
                    return (.startTopic(words, with: kitten, id: topic, files: attached), PhonePlace.key(.thread(topic, in: .channel(.of(kitten)))))
                }
                return (.send(words, to: target, shownIn: place.selection?.channelID, files: attached), nil)
            case .thread(let id, _, let report):
                let home = book.home(ofThread: id) ?? .shades
                let opens: String? = if let report, key.hasPrefix("r:"),
                    book.waiting.reports.contains(where: { $0.id == report && $0.choice != nil }),
                    let opened = PhonePlace.opening(.thread(id, in: .channel(home)), in: book) {
                    PhonePlace.key(opened)
                } else {
                    nil
                }
                return (.send(words, to: target, shownIn: home, alsoSent: also == true && place.alsoSendTo(in: book) != nil, files: attached), opens)
            case .newThread(let kitten):
                let topic = newTopic()
                return (.startTopic(words, with: kitten, id: topic, files: attached), PhonePlace.key(.thread(topic, in: .channel(.of(kitten)))))
            case .starting, .question:
                return nil
            }
        case "approval":
            guard let request = book.waiting.approvals.first(where: { $0.id == id }), isOn(request.shown) else { return nil }
            if value == PhoneView.ignore.value { return (.ignore(request), nil) }
            guard let decision = value.flatMap(ApprovalDecision.init(rawValue:)),
                  decision != .acceptForSession || ApprovalPolicy.offersSessionAllow(request.kind)
            else { return nil }
            return (.approval(request, decision), nil)
        case "answer":
            guard let question = book.waiting.questions.first(where: { $0.id == id }), isOn(question.shown),
                  let parts = question.form?.parts, let answers, answers.count == parts.count,
                  zip(parts, answers).allSatisfy({ $0.takes($1) })
            else { return nil }
            return (.answer(question, answers), nil)
        case "done":
            guard let entry = report(in: book), entry.kind == .decision, entry.change == nil, entry.ask == nil, entry.choice == nil else { return nil }
            return (.inbox(.done(entry.shown)), nil)
        case "choose":
            guard let entry = report(in: book),
                  let choice = entry.choice,
                  !PhonePlace.staysOnMac(entry, in: book)
            else { return nil }
            if value == PhoneView.ignore.value { return (.inbox(.ignore(entry.shown)), nil) }
            guard let raw = value, let index = Int(raw), choice.options.indices.contains(index) else { return nil }
            return (.inbox(.choose(entry.shown, option: index)), nil)
        case "idea":
            guard let entry = book.waiting.ideas.first(where: { $0.id == id }), isOn(entry.shown),
                  !PhonePlace.staysOnMac(.thread(entry.threadID, in: .activity), in: book)
            else { return nil }
            switch value {
            case "do": return (.inbox(.doIdea(entry.shown)), nil)
            case "later": return (.inbox(.deferIdea(entry.shown)), nil)
            case "no": return (.inbox(.dismissIdea(entry.shown)), nil)
            default: return nil
            }
        case "ask":
            guard let entry = report(in: book),
                  entry.change != nil || entry.ask != nil,
                  !PhonePlace.staysOnMac(entry, in: book)
            else { return nil }
            if value == PhoneView.ignore.value { return (.inbox(.ignore(entry.shown)), nil) }
            guard let decision = value.flatMap(ApprovalDecision.init(rawValue:)),
                  [.accept, .decline].contains(decision),
                  decision != .accept || entry.change?.problem == nil
            else { return nil }
            return (.inbox(decision == .accept ? .allow(entry.shown) : .deny(entry.shown)), nil)
        case "clear":
            guard let kind = self.kind.flatMap(InboxEntry.Kind.init(rawValue:)), kind != .decision else { return nil }
            return (.inbox(.clear(kind)), nil)
        case "seen":
            guard var selection = key.flatMap({ PhonePlace($0, in: book).selection }) else { return nil }
            if selection.channelID == .shades {
                guard let thread = selection.thread else { return nil }
                selection = .thread(thread, in: .threads)
            }
            return (.seen(selection), nil)
        case "read":
            guard let selection = key.flatMap({ PhonePlace($0, in: book).selection }), selection.thread == nil else { return nil }
            let threads = PhoneView.unreadThreads(in: selection.place, of: book)
            guard !threads.isEmpty else { return nil }
            return (.markRead(threads), nil)
        case "unread":
            guard let thread = key.flatMap({ PhonePlace($0, in: book).selection?.thread }), book.canMarkUnread(thread),
                  let id, book.threads[thread]?.messages.contains(where: { $0.id == id }) == true
            else { return nil }
            return (.markUnread(thread, from: id), nil)
        case "retry":
            if let message = id.flatMap(book.message), message.canTryAgain {
                return (.tryAgain(message.exchangeID), nil)
            }
            if let id, id.hasPrefix("route-ask:"), id.hasSuffix(":ask") {
                let routeID = String(id.dropFirst("route-ask:".count).dropLast(":ask".count))
                if book.shadesRoutes.contains(where: { $0.id == routeID && $0.canRetry }) {
                    return (.tryAgain(routeID), nil)
                }
            }
            return nil
        case "react":
            guard let message = id.flatMap(book.message), message.reactions != nil, let reaction = value.flatMap(Reaction.init(rawValue:)) else { return nil }
            return (.react(message.id, reaction), nil)
        case "older":
            guard let channel = key.flatMap({ PhonePlace($0, in: book).selection?.channelID }), channel != .shades else { return nil }
            return (.older(channel), nil)
        case "picture":
            guard let message = id.flatMap(book.message), book.home(ofThread: message.threadID) != .shades,
                  let url = message.files.lazy.compactMap(\.source?.webAddress).first(where: { $0.absoluteString == value })
            else { return nil }
            return (.showPicture(url), nil)
        case "stop":
            let threadID = id ?? key.flatMap { PhonePlace($0, in: book).selection?.thread }
            guard let threadID,
                  !PhonePlace.staysOnMac(.thread(threadID, in: .activity), in: book),
                  book.canStop(thread: threadID)
            else { return nil }
            return (.stopThread(threadID), nil)
        case "stopChildren":
            let valid = (ids ?? []).filter { child in
                !PhonePlace.staysOnMac(.thread(child, in: .activity), in: book) && book.canStop(thread: child)
            }
            guard !valid.isEmpty else { return nil }
            return (.stopThreads(valid), nil)
        case "dismissStoppedChildren":
            guard let threadID = id,
                  !PhonePlace.staysOnMac(.thread(threadID, in: .activity), in: book),
                  book.stoppedChildren[threadID] != nil
            else { return nil }
            return (.dismissStoppedChildren(threadID), nil)
        case "carryOn":
            let threadID = id ?? key.flatMap { PhonePlace($0, in: book).selection?.thread }
            guard let threadID,
                  !PhonePlace.staysOnMac(.thread(threadID, in: .activity), in: book),
                  book.canCarryOn(thread: threadID, at: now())
            else { return nil }
            return (.carryOn(threadID), nil)
        case "carryOnAll":
            let eligible = book.carryOnAllEligible(at: now())
                .filter { !PhonePlace.staysOnMac(.thread($0.id, in: .activity), in: book) }
            guard eligible.count >= 2 else { return nil }
            return (.carryOnAll(eligible.map(\.id)), nil)
        default:
            return nil
        }
    }
}
