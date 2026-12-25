import Foundation
@testable import Shades
import ShadesCore

@MainActor
struct PhoneHubLoad {
    static let stepsInAnHour = 720

    var book: ChannelBook
    var now = PhoneHubScenes.noon
    var privateFolders: [String]? = ["/made-up/elsewhere"]
    var lockdown: Lockdown?
    private static let kittens = [PhoneHubScenes.mochi, PhoneHubScenes.pip]
    private static let routines = 4
    private var rounds = 0
    private var newThreads = 0

    init(threads: Int, messages: Int) {
        let noon = PhoneHubScenes.noon
        var listed: [AgentThread] = []
        var said: [String: [Exchange]] = [:]
        for index in 0..<threads {
            let kitten = Self.kittens[index % Self.kittens.count]
            let at = noon.addingTimeInterval(-Double(index) * 60)
            var thread = Self.thread(Self.threadID(index), "\(kitten.name): Made-up thread \(index)", of: kitten, at: at)
            if index < 3 { thread.status = .running }
            if index % 4 == 2 { Self.moveToServer(&thread) }
            listed.append(thread)
            guard index < 220 else { continue }
            said[thread.id] = (0..<messages / 2).map { number in
                Exchange(id: "\(index)-\(number)", asker: .you, askedAt: at, ask: Self.words(400, index + number), reply: Self.words(2_600, index * 7 + number), repliedAt: at)
            }
        }
        book = ChannelBook.build(
            kittens: Self.kittens,
            threads: listed,
            transcripts: said,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            now: noon,
            said: { $0 }
        )
        book.schedules = (0..<Self.routines).map { index in
            ScheduledTask(id: "w\(index)", title: "Made-up routine \(index)", projectID: "p1", schedule: .interval(everyMs: 3_600_000), threadID: nil)
        }
        for index in 0..<3 { changeLastReply(index) { $0.isStillGoing = true } }
    }

    var contents: PhoneHubContents {
        PhoneHubSnapshot.build(book: book, kittens: Self.kittens, priorities: Priorities(), config: PhoneHubScenes.config(at: now, privateFolders: privateFolders, lockdown: lockdown))
    }

    func threadID(_ index: Int) -> String { Self.threadID(index) }

    mutating func threeAgentsWork() {
        rounds += 1
        now += 5
        for index in 0..<3 {
            let id = Self.threadID(index)
            book.listed[id]?.updatedAt = now
            guard index == rounds % 3, book.threads[id]?.latest.isStillGoing == true else { continue }
            let text = Self.words(1_200, rounds)
            changeLastReply(index) { $0.text = text }
        }
    }

    mutating func work(step: Int) {
        threeAgentsWork()
        for agent in 0..<3 {
            switch (step + agent * 40) % 120 {
            case 110: finishARun(agent)
            case 113 where agent == 0: takeBackTheAllow(agent)
            case 116: readItsReportAndWriteBack(agent)
            default: break
            }
        }
        switch step % 120 {
        case 60: book.waiting.questions = [AgentQuestion(id: "q\(step)", threadID: Self.threadID(5), threadTitle: "Made-up", text: Self.words(200, step))]
        case 70: book.waiting.questions = []
        default: break
        }
        for index in 0..<Self.routines {
            if step == 100 * (index + 1) { book.schedules[index].lastRunStatus = .running }
            if step == 100 * (index + 1) + 24 { book.schedules[index].lastRunStatus = .succeeded }
        }
        switch step % 90 {
        case 20: book.shadesRoutes.append(ShadesRoute(id: "s\(step)", asked: Self.words(60, step), at: now))
        case 21:
            book.shadesRoutes[book.shadesRoutes.count - 1].kind = .answered
            book.shadesRoutes[book.shadesRoutes.count - 1].answer = Self.words(300, step)
        default: break
        }
        switch step % 144 {
        case 72: startAThread()
        case 75: nameTheNewThread()
        default: break
        }
    }

    mutating func finishARun(_ index: Int) {
        let id = Self.threadID(index)
        let text = Self.words(2_600, rounds)
        book.listed[id]?.status = .completed
        changeLastReply(index) { reply in
            reply.isStillGoing = false
            reply.text = text
        }
        book.waiting.reports.append(InboxEntry(
            id: "r-\(id)",
            kind: .decision,
            text: Self.words(300, rounds),
            threadID: id,
            threadTitle: "Made-up",
            at: now,
            ask: AskRequest(ask: "Send the made-up note", readFromWords: true)
        ))
    }

    mutating func takeBackTheAllow(_ index: Int) {
        guard let row = book.waiting.reports.firstIndex(where: { $0.threadID == Self.threadID(index) }) else { return }
        book.waiting.reports[row].ask = nil
    }

    mutating func readItsReportAndWriteBack(_ index: Int) {
        let id = Self.threadID(index)
        let exchange = "\(index)-again-\(rounds)"
        dealWithTheReport(index)
        book.listed[id]?.status = .running
        book.listed[id]?.lastRunID = "run-\(exchange)"
        var reply = message(exchange, .reply, Self.words(200, rounds))
        reply.isStillGoing = true
        let said = [message(exchange, .ask, Self.words(400, rounds)), reply]
        book.threads[id]?.replies += said
    }

    mutating func dealWithTheReport(_ index: Int) {
        let id = Self.threadID(index)
        for report in book.waiting.reports where report.threadID == id { book.waiting.settled["request-\(report.id)-\(rounds)"] = id }
        book.waiting.reports.removeAll { $0.threadID == id }
    }

    mutating func rename(_ index: Int, to title: String) {
        book.listed[Self.threadID(index)]?.title = title
        book.threads[Self.threadID(index)]?.title = title
    }

    mutating func archive(_ index: Int) {
        book.listed[Self.threadID(index)] = nil
        book.threads[Self.threadID(index)] = nil
    }

    private mutating func startAThread() {
        newThreads += 1
        let kitten = PhoneHubScenes.mochi
        let id = "new-made-up-\(newThreads)"
        let ask = message(id, .ask, Self.words(400, rounds))
        book.listed[id] = Self.thread(id, "New thread", of: kitten, at: now)
        book.threads[id] = ChannelThread(id: id, title: "New thread", home: .kitten(kitten.id), owner: kitten.id, parent: ask, replies: [message(id, .reply, Self.words(2_600, rounds))])
    }

    private mutating func nameTheNewThread() {
        let id = "new-made-up-\(newThreads)"
        let title = "Mochi: Made-up new thread \(newThreads)"
        book.listed[id]?.title = title
        book.threads[id]?.title = title
    }

    private mutating func changeLastReply(_ index: Int, _ change: (inout ChannelMessage) -> Void) {
        let id = Self.threadID(index)
        guard let last = book.threads[id]?.replies.indices.last, var reply = book.threads[id]?.replies[last] else { return }
        change(&reply)
        book.threads[id]?.replies[last] = reply
    }

    private func message(_ exchange: String, _ kind: ChannelMessage.Kind, _ text: String) -> ChannelMessage {
        let speaker: Speaker = kind == .ask ? .you : .kitten(PhoneHubScenes.mochi.id)
        return ChannelMessage(exchangeID: exchange, kind: kind, speaker: speaker, text: text, at: now, threadID: "", threadTitle: "")
    }

    private static func thread(_ id: String, _ title: String, of kitten: Kitten, at: Date) -> AgentThread {
        var thread = AgentThread(id: id, title: title, projectTitle: kitten.name, status: .completed, model: "made-up", updatedAt: at, projectPath: kitten.folder)
        thread.folders = [kitten.folder]
        return thread
    }

    private static func moveToServer(_ thread: inout AgentThread) {
        thread.machine = .server
        thread.folders = []
        thread.project = ProjectFolder(path: "/made-up/server", repositories: ["example.com/made-up"])
        thread.project?.isPrivate = false
        thread.isPrivateOnServer = false
    }

    private static func threadID(_ index: Int) -> String {
        "00000000-made-up0-0000-" + String(format: "%012d", index)
    }

    private static func words(_ count: Int, _ seed: Int) -> String {
        let some = ["the", "window", "checks", "passed", "and", "a", "kitten", "tidied", "layout", "again", "while", "shelf"]
        var text = ""
        var next = seed
        while text.utf8.count < count {
            next = (next &* 1_103_515_245 &+ 12_345) & 0x7fff_ffff
            text += some[next % some.count] + " "
        }
        return text
    }
}
