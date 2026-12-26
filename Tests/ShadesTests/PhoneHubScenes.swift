import Foundation
import JavaScriptCore
@testable import Shades
import ShadesCore

struct PhoneHubScene {
    var name: String
    var contents: PhoneHubContents
}

@MainActor
enum PhoneHubScenes {
    static let noon = Date(timeIntervalSince1970: 1_750_000_000)
    static let mochi = Kitten(name: "Mochi", role: "Builder", covers: "app", folder: "/made-up/mochi", color: 0xB9A6FF, usesInbox: true)
    static let pip = Kitten(name: "Pip", role: "Planner", covers: "plans", folder: "/made-up/pip", color: 0x7FD6FF, usesInbox: true)
    nonisolated static let neverSent = ["SCREEN-WORDS", "shot-1"]
    nonisolated static let words = neverSent + [
        "NOTES-ASK-1", "NOTES-REPLY-1", "NOTES-ASK-2", "NOTES-LOOKING", "NOTES-DONE", "NOTES-REPORT",
        "PLANS-ASK-1", "PLANS-REPLY-1", "PLANS-REPORT",
        "CHORES-1", "CHORES-2", "CHORES-3", "ERRANDS-1", "FERRY-1",
        "NOTES-ALLOW", "NOTES-QUESTION", "NOTES-TRIMMED", "CHORES-BROKE", "CHORES-FILE", "CHORES-TITLE",
        "ROUTE-ANSWER", "ROUTINE-TITLE", "BACKLOG-ITEM",
    ]

    static var all: [PhoneHubScene] {
        [
            PhoneHubScene(name: "quiet", contents: contents(
                minute: 0, [notes(), plans(), chores([1, 2]), ferry(isPrivate: false)],
                waiting: [plansReport], settled: ["ferry-1"], privateFolders: [], usageLine: "40% used"
            )),
            PhoneHubScene(name: "working", contents: contents(
                minute: 1, [notes(looking), plans(), chores([1, 2]), ferry(isPrivate: false)],
                waiting: [plansReport], settled: ["ferry-1"], unread: ["chores"], privateFolders: [], usageLine: "41% used"
            )),
            PhoneHubScene(name: "answered", contents: contents(
                minute: 2, [notes(done), plans(), chores([2, 3]), ferry(isPrivate: false, run: 2)],
                waiting: [plansReport, notesReport], settled: ["ferry-1", "ferry-2"], privateFolders: ["/made-up/elsewhere"]
            )),
            PhoneHubScene(name: "plans turn private", contents: contents(
                minute: 3, [notes(done), plans(), chores([2, 3]), ferry(isPrivate: true, run: 2)],
                waiting: [plansReport, notesReport], settled: ["ferry-1", "ferry-2"], privateFolders: [pip.folder]
            )),
            PhoneHubScene(name: "notes stay on the Mac", contents: contents(
                minute: 4, [notes(done), plans(), chores([2, 3]), ferry(isPrivate: false, run: 2)],
                waiting: [plansReport, notesReport], settled: ["ferry-2"], catsWork: ["notes"]
            )),
            PhoneHubScene(name: "chores are gone", contents: contents(
                minute: 5, [notes(looking), plans(title: "Pip: Autumn plans")],
                waiting: [notesReport], asides: Asides(lockdown: Lockdown(kitten: pip.id, thread: "plans")), privateFolders: []
            )),
            PhoneHubScene(name: "errands are new", contents: contents(
                minute: 6, [notes(), chores([3]), errands, ferry(isPrivate: nil)],
                settled: ["ferry-1"], unread: ["errands"], asides: Asides(lockdown: Lockdown(kitten: mochi.id)),
                privateFolders: ["/made-up/elsewhere"], usageLine: "44% used", timeZone: "Asia/Tokyo"
            )),
            PhoneHubScene(name: "everything is said", contents: contents(
                minute: 7, [notes(done), chores([2], isTold: true), ferry(isPrivate: false, run: 3)],
                waiting: [allowReport], settled: ["ferry-1", "ferry-3"], asides: .told, privateFolders: ["/made-up/elsewhere"], usageLine: "45% used"
            )),
            PhoneHubScene(name: "the same rows say less", contents: contents(
                minute: 8, [notes(trimmed), chores([2]), ferry(isPrivate: true, run: 3)],
                waiting: [takenBackReport], settled: ["ferry-1", "ferry-3"], asides: .less, privateFolders: ["/made-up/elsewhere"]
            )),
        ]
    }

    static func config(
        at now: Date,
        privateFolders: [String]? = nil,
        usageLine: String? = nil,
        lockdown: Lockdown? = nil,
        timeZone: String = "Europe/Lisbon"
    ) -> PhoneHubSnapshot.Config {
        let model = ModelChoice(provider: "claudeAgent", model: "made-up", effort: "high")
        return PhoneHubSnapshot.Config(
            macEnvironmentID: "mac-made-up",
            serverSendsScreen: false,
            privateFolders: privateFolders.flatMap { PrivateFolders($0) },
            quickModel: model,
            frontierModel: model,
            fallbackModel: model,
            workMode: .fullAccess,
            channelNotifications: [:],
            notifyFinished: .off,
            doNotDisturb: false,
            followUpBehavior: .steer,
            lockdown: lockdown,
            usageLine: usageLine,
            claudeFallbackResetAt: nil,
            you: nil,
            userStoppedRuns: [:],
            repositoryByPath: [:],
            now: now,
            timeZone: TimeZone(identifier: timeZone)!
        )
    }

    private typealias Talk = (thread: AgentThread, said: [Exchange])

    private struct Asides {
        var questions: [AgentQuestion] = []
        var routes: [ShadesRoute] = []
        var routines: [ScheduledTask] = []
        var priorities = Priorities()
        var lockdown: Lockdown?

        @MainActor static let told = Asides(
            questions: [AgentQuestion(id: "q-notes", threadID: "notes", threadTitle: "Notes", text: "Which shelf? NOTES-QUESTION")],
            routes: [ShadesRoute(id: "s1", asked: "Where are they?", at: noon, kind: .answered, answer: "On the shelf ROUTE-ANSWER")],
            routines: [ScheduledTask(id: "w1", title: "Weekly ROUTINE-TITLE", projectID: "p1", schedule: .interval(everyMs: 3_600_000), threadID: "notes")],
            priorities: Priorities(backlogs: [mochi.id: Backlog(items: [Backlog.Item(level: .doing, what: "Paint it BACKLOG-ITEM")])]),
            lockdown: Lockdown(kitten: mochi.id)
        )
        @MainActor static let less = Asides(
            questions: [AgentQuestion(id: "q-notes", threadID: "notes", threadTitle: "Notes", text: "Which one?")],
            routes: [ShadesRoute(id: "s1", asked: "Where are they?", at: noon, kind: .answered)],
            routines: [ScheduledTask(id: "w1", title: "Weekly", projectID: "p1", schedule: .interval(everyMs: 3_600_000), threadID: "notes")],
            priorities: told.priorities,
            lockdown: told.lockdown
        )
    }

    private static let looking = Exchange(id: "n2", asker: .you, askedAt: noon.addingTimeInterval(30), ask: "Tidy them NOTES-ASK-2", reply: "Looking NOTES-LOOKING", earlierNotes: 1)
    private static let done = Exchange(id: "n2", asker: .you, askedAt: noon.addingTimeInterval(30), ask: "Tidy them NOTES-ASK-2", reply: "All tidy NOTES-DONE", repliedAt: noon.addingTimeInterval(90), earlierNotes: 4)
    private static let trimmed = Exchange(id: "n2", asker: .you, askedAt: noon.addingTimeInterval(30), ask: "Tidy them NOTES-ASK-2", reply: "NOTES-TRIMMED", repliedAt: noon.addingTimeInterval(90), earlierNotes: 4)
    private static let plansReport = InboxEntry(id: "r-plans", kind: .decision, text: "Which week? PLANS-REPORT", threadID: "plans", threadTitle: "Plans", at: noon)
    private static let notesReport = InboxEntry(id: "r-notes", kind: .shipped, text: "Tidied NOTES-REPORT", threadID: "notes", threadTitle: "Notes", at: noon.addingTimeInterval(90))

    private static let allowReport = InboxEntry(
        id: "r-notes",
        kind: .decision,
        text: "Ready to send",
        threadID: "notes",
        threadTitle: "Notes",
        at: noon.addingTimeInterval(90),
        ask: AskRequest(ask: "Send it NOTES-ALLOW", readFromWords: true)
    )
    private static let takenBackReport = InboxEntry(id: "r-notes", kind: .decision, text: "Ready to send", threadID: "notes", threadTitle: "Notes", at: noon.addingTimeInterval(90))

    private static func thread(_ id: String, _ title: String, of kitten: Kitten, _ status: AgentStatus = .completed, movedAt minute: Double = 0) -> AgentThread {
        var thread = AgentThread(id: id, title: title, projectTitle: kitten.name, status: status, model: "made-up", updatedAt: noon.addingTimeInterval(minute * 60), projectPath: kitten.folder)
        thread.folders = [kitten.folder]
        return thread
    }

    private static func notes(_ second: Exchange? = nil) -> Talk {
        let first = Exchange(id: "n1", asker: .you, askedAt: noon, ask: "Where are the notes? NOTES-ASK-1", reply: "On the shelf NOTES-REPLY-1", repliedAt: noon)
        guard let second else { return (thread("notes", "Mochi: Notes", of: mochi), [first]) }
        let isGoing = second.repliedAt == nil
        return (thread("notes", "Mochi: Notes", of: mochi, isGoing ? .running : .completed, movedAt: isGoing ? 1 : 2), [first, second])
    }

    private static func plans(title: String = "Pip: Plans") -> Talk {
        let reply = "Read it.\n<screen>\nSCREEN-WORDS\n</screen>\nIt's in ~/Library/Application Support/shades/captures/shot-1.png PLANS-REPLY-1"
        return (thread("plans", title, of: pip), [Exchange(id: "p1", asker: .you, askedAt: noon, ask: "Plan it PLANS-ASK-1", reply: reply, repliedAt: noon)])
    }

    private static func chores(_ numbers: [Int], isTold: Bool = false) -> Talk {
        (thread("chores", isTold ? "Mochi: CHORES-TITLE" : "Mochi: Chores", of: mochi), numbers.map { number in
            let at = noon.addingTimeInterval(Double(number))
            return Exchange(
                id: "c\(number)",
                asker: .you,
                askedAt: at,
                ask: "Chore \(number)",
                reply: "Did it CHORES-\(number)",
                repliedAt: at,
                failure: isTold ? "It broke CHORES-BROKE" : nil,
                files: [ExchangeFile(name: isTold ? "CHORES-FILE.txt" : "list.txt")]
            )
        })
    }

    private static var errands: Talk {
        (thread("errands", "Pip: Errands", of: pip, movedAt: 6), [Exchange(id: "x1", asker: .you, askedAt: noon, ask: "Buy milk", reply: "Bought ERRANDS-1", repliedAt: noon)])
    }

    private static func ferry(isPrivate: Bool?, run: Int = 1) -> Talk {
        var ferry = thread("ferry", "Mochi: Ferry", of: mochi)
        ferry.machine = .server
        ferry.folders = []
        ferry.project = ProjectFolder(path: "/made-up/server/ferry", repositories: ["example.com/ferry"])
        ferry.project?.isPrivate = isPrivate
        ferry.isPrivateOnServer = isPrivate
        ferry.lastRunID = "ferry-run-\(run)"
        return (ferry, [Exchange(id: "f1", asker: .you, askedAt: noon, ask: "When does it leave?", reply: "At nine FERRY-1", repliedAt: noon)])
    }

    private static func contents(
        minute: Double,
        _ talks: [Talk],
        waiting reports: [InboxEntry] = [],
        settled: [String] = [],
        unread: Set<String> = [],
        catsWork: Set<String> = [],
        asides: Asides = Asides(),
        privateFolders: [String]? = nil,
        usageLine: String? = nil,
        timeZone: String = "Europe/Lisbon"
    ) -> PhoneHubContents {
        let now = noon.addingTimeInterval(minute * 60)
        var waiting = Waiting(questions: asides.questions, reports: reports)
        waiting.settled = Dictionary(uniqueKeysWithValues: settled.map { ($0, "ferry") })
        var book = ChannelBook.build(
            kittens: [mochi, pip],
            threads: talks.map(\.thread),
            transcripts: Dictionary(uniqueKeysWithValues: talks.map { ($0.thread.id, $0.said) }),
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting,
            isUnread: { unread.contains($0.id) },
            catsWork: catsWork,
            shadesRoutes: asides.routes,
            now: now,
            said: { $0 }
        )
        book.schedules = asides.routines
        var contents = PhoneHubSnapshot.build(
            book: book,
            kittens: [mochi, pip],
            priorities: asides.priorities,
            config: config(at: now, privateFolders: privateFolders, usageLine: usageLine, lockdown: asides.lockdown, timeZone: timeZone)
        )
        if let usageLine { contents.rest["usage"] = ["meter": usageLine] }
        return contents
    }
}

final class PhoneHubScript {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private let context = JSContext()!
    private(set) var errors: [String] = []

    init() throws {
        context.exceptionHandler = { [weak self] _, error in self?.errors.append(error?.toString() ?? "an error") }
        try load("hub/src/delta.mjs", naming: "takeSnapshotDelta")
        try load("hub/test/left-behind.mjs", naming: "leftBehind")
        context.evaluateScript("""
        function ordered(value) {
          if (Array.isArray(value)) return value.map(ordered);
          if (value === null || typeof value !== 'object') return value;
          return Object.fromEntries(Object.keys(value).sort().map((key) => [key, ordered(value[key])]));
        }
        function tidied(json) {
          return JSON.stringify(ordered(JSON.parse(json)));
        }
        function taken(epoch, revision, snapshot, frame) {
          const after = takeSnapshotDelta({ epoch, revision, snapshot: JSON.parse(snapshot) }, JSON.parse(frame));
          return after && [JSON.stringify(ordered(after.snapshot)), after.savesNow];
        }
        function withoutWhatsGone(json) {
          const frame = JSON.parse(json);
          for (const rows of [frame.listed, frame.threads]) if (rows) rows.gone = [];
          return JSON.stringify(frame);
        }
        function whatsLeft(disk, held) {
          return leftBehind(JSON.parse(disk), JSON.parse(held)).join(', ');
        }
        function idsIn(snapshot) {
          const { listed, threads, waiting, schedules, shadesRoutes } = JSON.parse(snapshot);
          const messages = Object.values(threads).flatMap((thread) => thread.messages);
          const rows = [...messages, ...Object.values(waiting ?? {}).flat(), ...(schedules ?? []), ...(shadesRoutes ?? [])];
          return [...Object.keys(listed), ...Object.keys(threads), ...rows.map((row) => row?.id)].filter(Boolean);
        }
        function losesAnID(before, after) {
          const still = new Set(idsIn(after));
          return idsIn(before).some((id) => !still.has(id));
        }
        """)
    }

    private func load(_ file: String, naming function: String) throws {
        let source = try String(contentsOf: Self.repo.appendingPathComponent(file), encoding: .utf8)
        context.evaluateScript("const \(function) = (() => {\(source.replacingOccurrences(of: "export function", with: "function"))\nreturn \(function); })();")
    }

    func call(_ function: String, _ arguments: Any...) -> JSValue {
        context.objectForKeyedSubscript(function).call(withArguments: arguments)
    }

    func tidied(_ object: [String: Any]) throws -> String {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        return call("tidied", json).toString()
    }
}
