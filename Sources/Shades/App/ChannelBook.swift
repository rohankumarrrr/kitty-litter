import Foundation
import ShadesCore

enum Speaker: Hashable {
    case you
    case kitten(String)
    case cat
    case someoneElse
}

enum ChannelID: Hashable {
    case kitten(String)
    case shades

    static func of(_ kitten: Kitten) -> ChannelID { .kitten(kitten.id) }
}

struct ChannelMessage: Equatable, Identifiable {
    enum Kind: String {
        case ask, reply
    }

    var exchangeID: String
    var kind: Kind
    var speaker: Speaker
    var text: String?
    var at: Date
    var threadID: String
    var threadTitle: String
    var earlierNotes = 0
    var isStillGoing = false
    var failure: String?
    var files: [ChannelFile] = []
    var isSending = false
    var retryable = true
    var reactions: [Reaction]?
    var workspaceRoots: [String] = []
    var isOnServer = false
    var allowsWorkspaceFiles = true

    var workspaceFiles: [WorkspaceFileRef] {
        guard kind == .reply, allowsWorkspaceFiles, let text else { return [] }
        return WorkspaceFile.references(in: text, roots: workspaceRoots, isServer: isOnServer)
    }

    var allWorkspaceFiles: [WorkspaceFileRef] {
        guard kind == .reply, allowsWorkspaceFiles, let text else { return [] }
        return WorkspaceFile.references(in: text, roots: workspaceRoots, isServer: isOnServer, limit: nil)
    }

    var id: String { "\(exchangeID):\(kind.rawValue)" }
    var canTryAgain: Bool { speaker == .you && failure != nil && files.isEmpty && retryable }
}

struct ChannelFile: Equatable {
    var name: String
    var attachmentID: String?
    var thumbnail: Data?
    var source: PictureSource?
    var couldntShow = false
    var isVideo = false
    var mimeType: String?
    var byteCount: Int?
}

struct ChannelThread: Equatable, Identifiable {
    var id: String
    var title: String
    var home: ChannelID
    var owner: String?
    var parent: ChannelMessage
    var replies: [ChannelMessage]
    var isCut = false
    var isPosted = true

    var latest: ChannelMessage { replies.last ?? parent }
    var messages: [ChannelMessage] { [parent] + replies }
    var replyCount: Int { replies.filter { !($0.isStillGoing && $0.text == nil) }.count }
    var isGoing: Bool { latest.isStillGoing }
    var repliers: [Speaker] {
        var seen: Set<Speaker> = []
        return replies.compactMap { seen.insert($0.speaker).inserted ? $0.speaker : nil }
    }
    var hasYou: Bool { parent.speaker == .you || replies.contains { $0.speaker == .you } }
    var isStarting: Bool { parent.threadID.isEmpty }
}

enum ChannelPost: Equatable {
    case thread(String)
    case message(ChannelMessage)
    case alsoSent(ChannelMessage, thread: String)
}

struct Channel: Equatable, Identifiable {
    var id: ChannelID
    var posts: [ChannelPost]
    var isCut: Bool
    var isLoadingOlder = false
}

struct SentMessage: Equatable {
    var channel: ChannelID
    var message: ChannelMessage
    var startsThread = false
    var alsoSent = false
    var isReply = false
    var target: MessageTarget?
}

struct Waiting: Equatable {
    struct Stood: Equatable {
        var threadID: String
        var button: PressedButton?
    }

    var approvals: [ApprovalRequest] = []
    var questions: [AgentQuestion] = []
    var owners: [String: String] = [:]
    var listed: [String: String] = [:]
    var reports: [InboxEntry] = []
    var ideas: [IdeaEntry] = []
    var sendingIdeas: Set<String> = []
    var sendingAnswers: Set<String> = []
    var stood: [String: Stood] = [:]
    var settled: [String: String] = [:]
    var shadesWork: [AgentThread] = []
    var away: [Missed] = []
    var doNotDisturb = false
    var lockdown: Lockdown?
    var notifications: [String: ChannelNotifications] = [:]
    var phone = false
    var followUpBehavior = FollowUpBehavior.steer

    var count: Int { approvals.count + questions.count + reports.filter(\.needsYou).count }

    func isSending(_ card: String) -> Bool { sendingAnswers.contains(card) || sendingIdeas.contains(card) }

    var threadIDs: Set<String> {
        var ids: Set<String> = []
        for request in approvals { ids.insert(listed[request.id] ?? request.threadID) }
        for question in questions { ids.insert(listed[question.id] ?? question.threadID) }
        for entry in reports { ids.insert(entry.threadID) }
        for thread in shadesWork { ids.insert(thread.id) }
        for missed in away {
            if case .thread(let id) = missed { ids.insert(id) }
        }
        return ids
    }
}

struct KittenIssues: Equatable {
    var kitten: Kitten
    var threads: [AgentThread]
}

struct ChannelBook: Equatable {
    static let keptExchanges = 200
    static let carryOnAllWindow: TimeInterval = 6 * 3600

    var statuses: [KittenStatus]
    var channels: [Channel]
    var threads: [String: ChannelThread]
    var issues: [KittenIssues]
    var schedules: [ScheduledTask] = []
    var runs: [String: [RunWork]] = [:]
    var waitingOn: [String: WaitingOn] = [:]
    var waiting: Waiting
    var unreadThreads: Set<String>
    var pinnedThreads: Set<String> = []
    var userStoppedThreads: Set<String> = []
    var stoppedChildren: [String: [String]] = [:]
    var newFrom: [String: String] = [:]
    var listed: [String: AgentThread]
    var listedHomes: [String: ChannelID] = [:]
    var started: [String: String]
    var talks: Set<String>
    var catsWork: Set<String> = []
    var onPhone: Set<String> = []
    var shadesRoutes: [ShadesRoute] = []
    var hasPhone = false
    var alsoSentHeard: [String: HeardAlsoSent] = [:]

    struct HeardAlsoSent: Equatable {
        var thread: String
        var channel: ChannelID
    }
    var isReading: Bool
    var readingThreads: Set<String> = []
    var unreadable: Int
    var cantReachT3: Bool
    var searchingT3: String?
    var pulls: [String: String] = [:]

    fileprivate struct Gathered {
        var title: String
        var home: ChannelID
        var owner: String?
        var messages: [ChannelMessage]
        var isCut = false
        var isPosted = true
    }

    fileprivate struct ThreadStamp: Equatable {
        var isTalk: Bool
        var title: String
        var home: ChannelID
        var owner: String?
        var isPosted: Bool
        var isStillGoing: Bool
        var workspaceRoots: [String]
        var isOnServer: Bool
        var referencedSenders: [String: Speaker]
    }

    private struct Placed {
        var position: Date
        var sequence: Int
        var post: ChannelPost
    }

    struct Sources: Equatable {
        let kittens: [Kitten]
        let threads: [AgentThread]
        let transcripts: [String: [Exchange]]
        let messagesThreads: [String: Date]
        let withShades: Set<String>
        let catsWork: Set<String>
        let couldntRead: Set<String>
        let reactions: [String: [Reaction]]
        let record: WorkRecord
        let activityThreads: Set<String>
        let pendingReads: Set<String>
        let places: [String: String]

        static func == (lhs: Sources, rhs: Sources) -> Bool {
            lhs.kittens == rhs.kittens
                && lhs.messagesThreads == rhs.messagesThreads
                && lhs.withShades == rhs.withShades
                && lhs.catsWork == rhs.catsWork
                && lhs.couldntRead == rhs.couldntRead
                && lhs.reactions == rhs.reactions
                && lhs.record == rhs.record
                && lhs.activityThreads == rhs.activityThreads
                && lhs.pendingReads == rhs.pendingReads
                && lhs.places == rhs.places
                && ChannelBook.sameArray(lhs.threads, rhs.threads)
                && ChannelBook.sameTranscripts(lhs.transcripts, rhs.transcripts)
        }

        init(
            kittens: [Kitten],
            threads: [AgentThread],
            transcripts: [String: [Exchange]],
            messagesThreads: [String: Date] = [:],
            withShades: Set<String> = [],
            catsWork: Set<String> = [],
            couldntRead: Set<String> = [],
            reactions: [String: [Reaction]] = [:],
            record: WorkRecord = WorkRecord(),
            activityThreads: Set<String> = [],
            pendingReads: Set<String> = []
        ) {
            self.kittens = kittens
            self.threads = threads
            self.transcripts = transcripts
            self.messagesThreads = messagesThreads
            self.withShades = withShades
            self.catsWork = catsWork
            self.couldntRead = couldntRead
            self.reactions = reactions
            self.record = record
            self.activityThreads = activityThreads
            self.pendingReads = pendingReads
            let paths = Set(kittens.flatMap { [$0.folder, $0.project] } + threads.compactMap { withShades.contains($0.id) ? nil : $0.projectPath })
            places = Dictionary(uniqueKeysWithValues: paths.map { ($0, FolderPath.standard($0)) })
        }
    }

    struct Gathering {
        let sources: Sources
        fileprivate let talks: Set<String>
        fileprivate let talkThreads: [AgentThread]
        fileprivate let nonTalkThreads: [AgentThread]
        fileprivate let threadsByID: [String: AgentThread]
        fileprivate let owners: [String: Kitten?]
        fileprivate let assignedOwner: [String: Kitten]
        fileprivate let statuses: [KittenStatus]
        fileprivate let channelIDs: [ChannelID]
        fileprivate let gathered: [String: Gathered]
        fileprivate let stamps: [String: ThreadStamp]
        fileprivate let order: [String]
        fileprivate let built: [String: ChannelThread]
        fileprivate let leftOut: Set<ChannelID>
        fileprivate let issues: [KittenIssues]
        fileprivate let unfinished: UnfinishedWork
        fileprivate let named: [String: AgentThread]
        fileprivate let homes: [String: ChannelID]
        fileprivate let pulls: [String: String]

        fileprivate func owner(of thread: AgentThread) -> Kitten? {
            owners[thread.id] ?? nil
        }
    }

    static func build(
        kittens: [Kitten],
        threads: [AgentThread],
        transcripts: [String: [Exchange]],
        runs: [String: [RunWork]] = [:],
        isReading: Bool,
        readingThreads: Set<String> = [],
        unreadable: Int,
        cantReachT3: Bool,
        waiting: Waiting = Waiting(),
        sent: [SentMessage] = [],
        passedOn: [String: String] = [:],
        isUnread: (AgentThread) -> Bool = { _ in false },
        firstNew: (AgentThread, [ChannelMessage]) -> String? = { _, _ in nil },
        messagesThreads: [String: Date] = [:],
        withShades: Set<String> = [],
        catsWork: Set<String> = [],
        onPhone: Set<String> = [],
        shadesRoutes: [ShadesRoute] = [],
        hasPhone: Bool = false,
        pinnedThreads: Set<String> = [],
        userStoppedRuns: [String: String] = [:],
        stoppedChildren: [String: [String]] = [:],
        alsoSent: Set<String> = [],
        olderPages: [ChannelID: Int] = [:],
        loadingOlder: Set<ChannelID> = [],
        couldntRead: Set<String> = [],
        reactions: [String: [Reaction]] = [:],
        record: WorkRecord = WorkRecord(),
        searchingT3: String? = nil,
        now: Date = Date(),
        said: (String) -> String? = ChannelBook.said
    ) -> ChannelBook {
        build(
            gather(Sources(kittens: kittens, threads: threads, transcripts: transcripts, messagesThreads: messagesThreads, withShades: withShades, catsWork: catsWork, couldntRead: couldntRead, reactions: reactions, record: record, activityThreads: waiting.threadIDs), said: said),
            runs: runs,
            isReading: isReading,
            readingThreads: readingThreads,
            unreadable: unreadable,
            cantReachT3: cantReachT3,
            waiting: waiting,
            sent: sent,
            passedOn: passedOn,
            isUnread: isUnread,
            firstNew: firstNew,
            onPhone: onPhone,
            shadesRoutes: shadesRoutes,
            hasPhone: hasPhone,
            pinnedThreads: pinnedThreads,
            userStoppedRuns: userStoppedRuns,
            stoppedChildren: stoppedChildren,
            alsoSent: alsoSent,
            olderPages: olderPages,
            loadingOlder: loadingOlder,
            searchingT3: searchingT3,
            now: now
        )
    }

    static func normalized(_ threads: [AgentThread]) -> [AgentThread] {
        threads.map { thread in
            guard thread.pendingQuestion != nil else { return thread }
            var waiting = thread
            waiting.status = .waitingForAnswer
            return waiting
        }
    }

    static func gather(_ sources: Sources, reusing previous: Gathering? = nil, said: (String) -> String? = ChannelBook.said) -> Gathering {
        let (kittens, transcripts, messagesThreads, catsWork, couldntRead, reactions) = (sources.kittens, sources.transcripts, sources.messagesThreads, sources.catsWork, sources.couldntRead, sources.reactions)

        let changedReactionIDs: Set<String>
        if let previous, reactions != previous.sources.reactions {
            var diff: Set<String> = []
            for (key, value) in reactions where previous.sources.reactions[key] != value { diff.insert(key) }
            for key in previous.sources.reactions.keys where reactions[key] == nil { diff.insert(key) }
            changedReactionIDs = diff
        } else {
            changedReactionIDs = []
        }

        if let previous,
           sameArray(sources.threads, previous.sources.threads),
           kittens == previous.sources.kittens,
           sources.places == previous.sources.places,
           sources.withShades == previous.sources.withShades,
           messagesThreads == previous.sources.messagesThreads,
           catsWork == previous.sources.catsWork,
           sources.record == previous.sources.record,
           sources.activityThreads == previous.sources.activityThreads
        {
            return gatherIncremental(sources, reusing: previous, changedReactionIDs: changedReactionIDs, said: said)
        }

        var talkThreads: [AgentThread] = []
        var nonTalkThreads: [AgentThread] = []
        nonTalkThreads.reserveCapacity(sources.threads.count)
        for thread in sources.threads {
            if sources.withShades.contains(thread.id) {
                talkThreads.append(thread)
            } else if thread.pendingQuestion != nil {
                var waiting = thread
                waiting.status = .waitingForAnswer
                nonTalkThreads.append(waiting)
            } else {
                nonTalkThreads.append(thread)
            }
        }
        let threads = nonTalkThreads
        let threadsByID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let canReuseOwnership = previous.map { $0.sources.kittens == kittens && $0.sources.places == sources.places } ?? false
        let lookup = KittenBoard.Owners(kittens) { sources.places[$0] ?? FolderPath.standard($0) }
        var owners: [String: Kitten?] = [:]
        owners.reserveCapacity(threads.count)
        if canReuseOwnership, let previous {
            for thread in threads {
                if let prior = previous.threadsByID[thread.id],
                   prior.title == thread.title,
                   prior.projectPath == thread.projectPath,
                   let cachedOwner = previous.owners[thread.id]
                {
                    owners[thread.id] = cachedOwner
                } else {
                    owners[thread.id] = lookup.of(thread)
                }
            }
        } else {
            for thread in threads {
                owners[thread.id] = lookup.of(thread)
            }
        }
        let ownerOf = { (thread: AgentThread) in owners[thread.id] ?? nil }
        let unfinished = UnfinishedWork(threadsByID, record: sources.record)
        let byOwner = Dictionary(grouping: threads) { thread -> String? in
            if let owner = ownerOf(thread) { return owner.id }
            guard !thread.isLiveTest, messagesThreads[thread.id] == nil, !catsWork.contains(thread.id), unfinished.contains(thread) else { return nil }
            return unfinished.launcher(of: thread) { ownerOf($0) != nil }.flatMap(ownerOf)?.id ?? sources.record.doing[thread.id]
        }
        let statuses = KittenBoard.statuses(kittens: kittens, byOwner: byOwner)
        let channelIDs = [ChannelID.shades] + statuses.map { .of($0.kitten) }
        let channelIDSet = Set(channelIDs)
        let sameChannels = previous?.channelIDs == channelIDs
        let kittensByID = Dictionary(kittens.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var assignedOwner: [String: Kitten] = [:]
        for (id, group) in byOwner {
            guard let id, let kitten = kittensByID[id] else { continue }
            for thread in group where ownerOf(thread) == nil { assignedOwner[thread.id] = kitten }
        }

        var gathered: [String: Gathered] = [:]
        var stamps: [String: ThreadStamp] = [:]
        var built: [String: ChannelThread] = [:]
        var order: [String] = []
        var leftOut: Set<ChannelID> = []
        gathered.reserveCapacity(transcripts.count)
        stamps.reserveCapacity(transcripts.count)
        built.reserveCapacity(transcripts.count)
        order.reserveCapacity(transcripts.count)

        func keepGathered(_ id: String, _ thread: Gathered, stamp: ThreadStamp, reusedBuilt: ChannelThread?) {
            if gathered[id] == nil { order.append(id) }
            gathered[id] = thread
            stamps[id] = stamp
            if let reusedBuilt {
                built[id] = reusedBuilt
            } else if let builtThread = channelThread(id, thread, in: channelIDSet) {
                built[id] = builtThread
            }
        }

        for thread in talkThreads where !thread.isLiveTest {
            guard let exchanges = transcripts[thread.id] else {
                if !couldntRead.contains(thread.id), !sources.pendingReads.contains(thread.id) { leftOut.insert(.shades) }
                continue
            }
            if let previous,
               let prevStamp = previous.stamps[thread.id],
               prevStamp.isTalk,
               prevStamp.title == thread.title,
               prevStamp.isStillGoing == thread.status.isActive,
               let prevGathered = previous.gathered[thread.id],
               let prevExchanges = previous.sources.transcripts[thread.id],
               sameArray(exchanges, prevExchanges),
               changedReactionIDs.isEmpty || !prevGathered.messages.contains(where: { changedReactionIDs.contains($0.id) })
            {
                keepGathered(thread.id, prevGathered, stamp: prevStamp, reusedBuilt: sameChannels ? previous.built[thread.id] : nil)
                continue
            }
            let messages = talk(in: thread, exchanges, said: said).map { reacted($0, reactions) }
            let stamp = ThreadStamp(isTalk: true, title: thread.title, home: .shades, owner: nil, isPosted: true, isStillGoing: thread.status.isActive, workspaceRoots: [], isOnServer: false, referencedSenders: [:])
            keepGathered(thread.id, Gathered(title: thread.title, home: .shades, messages: messages, isCut: exchanges.count >= keptExchanges), stamp: stamp, reusedBuilt: nil)
        }
        for thread in threads {
            let owner = ownerOf(thread)
            let inChannel = owner != nil || messagesThreads[thread.id] != nil || catsWork.contains(thread.id)
            let issueOwner = owner == nil ? assignedOwner[thread.id] : nil
            let inActivity = issueOwner != nil || sources.activityThreads.contains(thread.id)
            guard inChannel || inActivity else { continue }
            guard let exchanges = transcripts[thread.id] else {
                if inChannel, !couldntRead.contains(thread.id), !sources.pendingReads.contains(thread.id) { leftOut.insert(home(of: owner)) }
                continue
            }
            let threadHome = home(of: owner)
            let replier: Speaker = owner.map { .kitten($0.id) } ?? (inChannel ? .cat : .someoneElse)
            let shownOwner = owner ?? issueOwner
            let title = shownOwner.map { Self.title(of: thread, owner: $0) } ?? thread.title
            let isActiveFlag = thread.status.isActive && !thread.turnEnded && !KittenBoard.needsYou(thread)
            let roots = Self.workspaceRoots(of: thread, owner: shownOwner)
            let isOnServer = thread.machine == .server

            if let previous,
               let prevStamp = previous.stamps[thread.id],
               !prevStamp.isTalk,
               prevStamp.title == title,
               prevStamp.home == threadHome,
               prevStamp.owner == owner?.id,
               prevStamp.isPosted == inChannel,
               prevStamp.isStillGoing == isActiveFlag,
               prevStamp.workspaceRoots == roots,
               prevStamp.isOnServer == isOnServer,
               let prevGathered = previous.gathered[thread.id],
               let prevExchanges = previous.sources.transcripts[thread.id],
               sameArray(exchanges, prevExchanges),
               changedReactionIDs.isEmpty || !prevGathered.messages.contains(where: { changedReactionIDs.contains($0.id) }),
               prevStamp.referencedSenders.allSatisfy({ senderID, oldSpeaker in
                   speaker(of: .agent(threadID: senderID), replier: replier, threads: threadsByID, owner: ownerOf, messagesThreads: messagesThreads, catsWork: catsWork) == oldSpeaker
               })
            {
                keepGathered(thread.id, prevGathered, stamp: prevStamp, reusedBuilt: sameChannels ? previous.built[thread.id] : nil)
                continue
            }

            var messages: [ChannelMessage] = []
            var referencedSenders: [String: Speaker] = [:]
            for (index, exchange) in exchanges.enumerated() {
                let asker = speaker(of: exchange.asker, replier: replier, threads: threadsByID, owner: ownerOf, messagesThreads: messagesThreads, catsWork: catsWork)
                if case .agent(let senderID?) = exchange.asker {
                    referencedSenders[senderID] = asker
                }
                let isStillGoing = isActiveFlag && index == exchanges.count - 1
                messages += self.messages(of: exchange, in: thread.id, title: title, asker: asker, replier: replier, isStillGoing: isStillGoing, workspaceRoots: roots, isOnServer: isOnServer).map { reacted($0, reactions) }
            }
            guard !messages.isEmpty else { continue }
            let stamp = ThreadStamp(isTalk: false, title: title, home: threadHome, owner: owner?.id, isPosted: inChannel, isStillGoing: isActiveFlag, workspaceRoots: roots, isOnServer: isOnServer, referencedSenders: referencedSenders)
            keepGathered(thread.id, Gathered(title: title, home: threadHome, owner: owner?.id, messages: messages, isCut: exchanges.count >= keptExchanges, isPosted: inChannel), stamp: stamp, reusedBuilt: nil)
        }

        let issues = statuses.compactMap { status -> KittenIssues? in
            let mine = owned(by: status.kitten, in: byOwner[status.kitten.id] ?? [])
            let open = mine.filter(unfinished.contains).sorted { (urgency($0), $1.updatedAt, $0.id) < (urgency($1), $0.updatedAt, $1.id) }
            return status.state == .notSetUp && open.isEmpty ? nil : KittenIssues(kitten: status.kitten, threads: open)
        }
        var named: [String: AgentThread] = [:]
        var homes: [String: ChannelID] = [:]
        named.reserveCapacity(sources.threads.count)
        for thread in talkThreads where named[thread.id] == nil { named[thread.id] = thread }
        for thread in threads where named[thread.id] == nil {
            var namedThread = thread
            let owner = ownerOf(thread)
            if owner != nil || messagesThreads[thread.id] != nil || catsWork.contains(thread.id) { homes[thread.id] = home(of: owner) }
            if let shownOwner = owner ?? assignedOwner[thread.id] { namedThread.title = title(of: thread, owner: shownOwner) }
            named[thread.id] = namedThread
        }
        let pulls: [String: String]
        if let previous, sameArray(sources.threads, previous.sources.threads) {
            pulls = previous.pulls
        } else {
            pulls = Self.extractPulls(from: sources.threads)
        }
        return Gathering(
            sources: sources,
            talks: Set(talkThreads.map(\.id)),
            talkThreads: talkThreads,
            nonTalkThreads: threads,
            threadsByID: threadsByID,
            owners: owners,
            assignedOwner: assignedOwner,
            statuses: statuses,
            channelIDs: channelIDs,
            gathered: gathered,
            stamps: stamps,
            order: order,
            built: built,
            leftOut: leftOut,
            issues: issues,
            unfinished: unfinished,
            named: named,
            homes: homes,
            pulls: pulls
        )
    }

    private static func gatherIncremental(
        _ sources: Sources,
        reusing previous: Gathering,
        changedReactionIDs: Set<String>,
        said: (String) -> String?
    ) -> Gathering {
        let (transcripts, messagesThreads, catsWork, couldntRead, reactions) = (sources.transcripts, sources.messagesThreads, sources.catsWork, sources.couldntRead, sources.reactions)
        let prevTranscripts = previous.sources.transcripts
        let channelIDSet = Set(previous.channelIDs)
        let ownerOf = previous.owner(of:)

        var dirtyIDs: Set<String> = []
        for (id, exchanges) in transcripts {
            if let prev = prevTranscripts[id] {
                if !sameArray(exchanges, prev) { dirtyIDs.insert(id) }
            } else {
                dirtyIDs.insert(id)
            }
        }
        for id in prevTranscripts.keys where transcripts[id] == nil {
            dirtyIDs.insert(id)
        }
        if !changedReactionIDs.isEmpty {
            for (id, entry) in previous.gathered where entry.messages.contains(where: { changedReactionIDs.contains($0.id) }) {
                dirtyIDs.insert(id)
            }
        }

        var gathered = previous.gathered
        var stamps = previous.stamps
        var built = previous.built
        var orderChanged = false

        for id in dirtyIDs {
            guard let exchanges = transcripts[id] else {
                if gathered.removeValue(forKey: id) != nil { orderChanged = true }
                stamps.removeValue(forKey: id)
                built.removeValue(forKey: id)
                continue
            }
            if previous.talks.contains(id) {
                guard let thread = previous.named[id], !thread.isLiveTest else { continue }
                let messages = talk(in: thread, exchanges, said: said).map { reacted($0, reactions) }
                let entry = Gathered(title: thread.title, home: .shades, messages: messages, isCut: exchanges.count >= keptExchanges)
                if gathered[id] == nil { orderChanged = true }
                gathered[id] = entry
                stamps[id] = ThreadStamp(isTalk: true, title: thread.title, home: .shades, owner: nil, isPosted: true, isStillGoing: thread.status.isActive, workspaceRoots: [], isOnServer: false, referencedSenders: [:])
                built[id] = channelThread(id, entry, in: channelIDSet)
                continue
            }
            guard let thread = previous.threadsByID[id] else { continue }
            let owner = ownerOf(thread)
            let inChannel = owner != nil || messagesThreads[id] != nil || catsWork.contains(id)
            let issueOwner = owner == nil ? previous.assignedOwner[id] : nil
            let inActivity = issueOwner != nil || sources.activityThreads.contains(id)
            guard inChannel || inActivity else { continue }
            let threadHome = home(of: owner)
            let replier: Speaker = owner.map { .kitten($0.id) } ?? (inChannel ? .cat : .someoneElse)
            let shownOwner = owner ?? issueOwner
            let title = shownOwner.map { Self.title(of: thread, owner: $0) } ?? thread.title
            let isActiveFlag = thread.status.isActive && !thread.turnEnded && !KittenBoard.needsYou(thread)
            let roots = Self.workspaceRoots(of: thread, owner: shownOwner)
            let isOnServer = thread.machine == .server
            var messages: [ChannelMessage] = []
            var referencedSenders: [String: Speaker] = [:]
            for (index, exchange) in exchanges.enumerated() {
                let asker = speaker(of: exchange.asker, replier: replier, threads: previous.threadsByID, owner: ownerOf, messagesThreads: messagesThreads, catsWork: catsWork)
                if case .agent(let senderID?) = exchange.asker {
                    referencedSenders[senderID] = asker
                }
                let isStillGoing = isActiveFlag && index == exchanges.count - 1
                messages += self.messages(of: exchange, in: id, title: title, asker: asker, replier: replier, isStillGoing: isStillGoing, workspaceRoots: roots, isOnServer: isOnServer).map { reacted($0, reactions) }
            }
            guard !messages.isEmpty else {
                if gathered.removeValue(forKey: id) != nil { orderChanged = true }
                stamps.removeValue(forKey: id)
                built.removeValue(forKey: id)
                continue
            }
            let entry = Gathered(title: title, home: threadHome, owner: owner?.id, messages: messages, isCut: exchanges.count >= keptExchanges, isPosted: inChannel)
            if gathered[id] == nil { orderChanged = true }
            gathered[id] = entry
            stamps[id] = ThreadStamp(isTalk: false, title: title, home: threadHome, owner: owner?.id, isPosted: inChannel, isStillGoing: isActiveFlag, workspaceRoots: roots, isOnServer: isOnServer, referencedSenders: referencedSenders)
            built[id] = channelThread(id, entry, in: channelIDSet)
        }

        let order: [String]
        if orderChanged {
            var rebuiltOrder: [String] = []
            rebuiltOrder.reserveCapacity(gathered.count)
            var seen: Set<String> = []
            for thread in previous.talkThreads where !thread.isLiveTest && gathered[thread.id] != nil && seen.insert(thread.id).inserted {
                rebuiltOrder.append(thread.id)
            }
            for thread in previous.nonTalkThreads where gathered[thread.id] != nil && seen.insert(thread.id).inserted {
                rebuiltOrder.append(thread.id)
            }
            order = rebuiltOrder
        } else {
            order = previous.order
        }

        var leftOut: Set<ChannelID> = []
        for thread in previous.talkThreads where !thread.isLiveTest && transcripts[thread.id] == nil && !couldntRead.contains(thread.id) && !sources.pendingReads.contains(thread.id) {
            leftOut.insert(.shades)
            break
        }
        for (id, homeChannel) in previous.homes where transcripts[id] == nil && !couldntRead.contains(id) && !sources.pendingReads.contains(id) {
            leftOut.insert(homeChannel)
        }

        return Gathering(
            sources: sources,
            talks: previous.talks,
            talkThreads: previous.talkThreads,
            nonTalkThreads: previous.nonTalkThreads,
            threadsByID: previous.threadsByID,
            owners: previous.owners,
            assignedOwner: previous.assignedOwner,
            statuses: previous.statuses,
            channelIDs: previous.channelIDs,
            gathered: gathered,
            stamps: stamps,
            order: order,
            built: built,
            leftOut: leftOut,
            issues: previous.issues,
            unfinished: previous.unfinished,
            named: previous.named,
            homes: previous.homes,
            pulls: previous.pulls
        )
    }

    static func build(
        _ gathering: Gathering,
        runs: [String: [RunWork]] = [:],
        knowsWhatItsOn: (AgentThread) -> Bool = { _ in true },
        isReading: Bool,
        readingThreads: Set<String> = [],
        unreadable: Int,
        cantReachT3: Bool,
        waiting: Waiting = Waiting(),
        sent: [SentMessage] = [],
        passedOn: [String: String] = [:],
        isUnread: (AgentThread) -> Bool = { _ in false },
        firstNew: (AgentThread, [ChannelMessage]) -> String? = { _, _ in nil },
        onPhone: Set<String> = [],
        shadesRoutes: [ShadesRoute] = [],
        hasPhone: Bool = false,
        pinnedThreads: Set<String> = [],
        userStoppedRuns: [String: String] = [:],
        stoppedChildren: [String: [String]] = [:],
        alsoSent: Set<String> = [],
        olderPages: [ChannelID: Int] = [:],
        loadingOlder: Set<ChannelID> = [],
        searchingT3: String? = nil,
        now: Date = Date()
    ) -> ChannelBook {
        let threadsByID = gathering.threadsByID
        let ownerOf = gathering.owner(of:)
        var gathered = gathering.gathered
        var order = gathering.order
        var changed: Set<String> = []
        func gather(_ id: String, _ thread: Gathered) {
            if gathered[id] == nil { order.append(id) }
            gathered[id] = thread
            changed.insert(id)
        }

        var placed: [ChannelID: [Placed]] = [:]
        let ours = Set(sent.map(\.message.id))
        var alsoSentHeard: [String: HeardAlsoSent] = [:]
        var claimed: Set<String> = []
        for (sequence, sent) in sent.enumerated() {
            var message = sent.message
            let post = { (post: ChannelPost) in placed[sent.channel, default: []].append(Placed(position: message.at, sequence: sequence, post: post)) }
            if message.threadID.isEmpty {
                guard sent.startsThread else {
                    post(.message(message))
                    continue
                }
                let owner: String? = if case .kitten(let id) = sent.channel { id } else { nil }
                gather(message.exchangeID, Gathered(title: "", home: sent.channel, owner: owner, messages: [message]))
                continue
            }
            guard var thread = gathered[message.threadID] else {
                if sent.alsoSent {
                    post(.message(message))
                    continue
                }
                let listed = threadsByID[message.threadID]
                let owner = listed.flatMap(ownerOf)
                let home = owner.map(ChannelID.of) ?? sent.channel
                if let listed { message.threadTitle = owner.map { title(of: listed, owner: $0) } ?? listed.title }
                gather(message.threadID, Gathered(title: message.threadTitle, home: home, owner: owner?.id, messages: [message], isPosted: !sent.isReply))
                continue
            }
            if let index = thread.messages.firstIndex(where: { !claimed.contains($0.id) && isEcho(of: message, $0) }) {
                claimed.insert(thread.messages[index].id)
                // Outside the repo: Safari on iPhone can give every photo from the camera the same name.
                var shown: [String: [ChannelFile]] = [:]
                for file in message.files { shown[file.name, default: []].append(file) }
                var seen: [String: Int] = [:]
                var files = thread.messages[index].files
                for file in files.indices {
                    let place = seen[files[file].name, default: 0]
                    seen[files[file].name] = place + 1
                    guard let same = shown[files[file].name], same.indices.contains(place) else { continue }
                    let local = same[place]
                    if files[file].thumbnail == nil { files[file].thumbnail = local.thumbnail }
                    if !files[file].isVideo { files[file].isVideo = local.isVideo }
                    if files[file].mimeType == nil { files[file].mimeType = local.mimeType }
                    if files[file].byteCount == nil { files[file].byteCount = local.byteCount }
                }
                if files != thread.messages[index].files {
                    thread.messages[index].files = files
                    gather(message.threadID, thread)
                }
                let echo = thread.messages[index]
                if sent.alsoSent, echo.id != thread.messages.first?.id {
                    post(.alsoSent(echo, thread: message.threadID))
                    if !ours.contains(echo.id), message.failure == nil, echo.at >= message.at.addingTimeInterval(-2) {
                        alsoSentHeard[echo.id] = HeardAlsoSent(thread: message.threadID, channel: sent.channel)
                    }
                }
                continue
            }
            message.threadTitle = thread.title
            claimed.insert(message.id)
            if let first = thread.messages.first, message.at < first.at {
                thread.messages.insert(message, at: 0)
            } else {
                thread.messages.append(message)
                if sent.alsoSent { post(.alsoSent(message, thread: message.threadID)) }
            }
            gather(message.threadID, thread)
        }

        var built = gathering.built
        if !changed.isEmpty {
            let channelIDSet = Set(gathering.channelIDs)
            for id in changed {
                built[id] = gathered[id].flatMap { channelThread(id, $0, in: channelIDSet) }
            }
        }
        for (index, id) in order.enumerated() {
            guard let thread = built[id], gathered[id]?.isPosted == true else { continue }
            placed[thread.home, default: []].append(Placed(position: thread.parent.at, sequence: index - order.count, post: .thread(id)))
        }
        if !alsoSent.isEmpty {
            for (index, id) in order.enumerated() {
                guard let thread = built[id] else { continue }
                for message in thread.replies where alsoSentHeard[message.id] == nil && alsoSent.contains(message.id) {
                    placed[thread.home, default: []].append(Placed(position: message.at, sequence: sent.count + index, post: .alsoSent(message, thread: id)))
                }
            }
        }

        let channels = gathering.channelIDs.map { id in
            channel(id, placed[id] ?? [], leavesOutThreads: !isReading && gathering.leftOut.contains(id), pages: olderPages[id] ?? 0, isLoadingOlder: loadingOlder.contains(id))
        }
        var waiting = waiting
        for entry in waiting.reports {
            waiting.owners[entry.id] = threadsByID[entry.threadID].flatMap(ownerOf)?.id
        }
        let underKittens = Set(gathering.issues.flatMap(\.threads).map(\.id))
        waiting.shadesWork.removeAll { underKittens.contains($0.id) }
        let asksYou = Set(waiting.approvals.map { waiting.listed[$0.id] ?? $0.threadID } + waiting.questions.map { waiting.listed[$0.id] ?? $0.threadID } + waiting.reports.filter(\.needsYou).map(\.threadID))
        var waitingOn: [String: WaitingOn] = [:]
        for thread in gathering.issues.flatMap(\.threads) + waiting.shadesWork {
            waitingOn[thread.id] = gathering.unfinished.waitingOn(thread, asksYou: asksYou, title: { gathering.named[$0.id]?.title ?? $0.title }, now: now)
                ?? (thread.isWorking && !KittenBoard.needsYou(thread) ? .working(knowsWhatItsOn(thread) ? run(of: thread, in: runs[thread.id] ?? [])?.workingOn(at: now) : nil) : nil)
        }
        let unreadShown = Set(built.compactMap { id, thread in thread.isPosted && threadsByID[id].map(isUnread) == true ? id : nil })
        let newFrom = Dictionary(uniqueKeysWithValues: unreadShown.compactMap { id -> (String, String)? in
            guard let listed = threadsByID[id], let thread = built[id] else { return nil }
            return firstNew(listed, thread.messages).map { (id, $0) }
        })
        let started = Dictionary(sent.compactMap { $0.startsThread && !$0.message.threadID.isEmpty ? ($0.message.exchangeID, $0.message.threadID) : nil }, uniquingKeysWith: { first, _ in first })
            .merging(passedOn) { first, _ in first }
        let userStoppedThreads = Set(gathering.named.values.compactMap { thread -> String? in
            guard let run = userStoppedRuns[thread.id] else { return nil }
            if let last = thread.lastRunID { return last == run ? thread.id : nil }
            return thread.activeRunID == nil && thread.status == .interrupted ? thread.id : nil
        })
        var liveStoppedChildren: [String: [String]] = [:]
        for (parent, children) in stoppedChildren where gathering.named[parent]?.isWorking != true {
            let active = children.filter { gathering.named[$0]?.isWorking == true }
            if !active.isEmpty { liveStoppedChildren[parent] = active }
        }
        let catsWork = gathering.sources.catsWork
        let knownNonTalks = Set(built.keys).union(threadsByID.keys).subtracting(gathering.talks)
        return ChannelBook(
            statuses: gathering.statuses,
            channels: channels,
            threads: built,
            issues: gathering.issues,
            schedules: gathering.sources.record.schedules ?? [],
            runs: runs,
            waitingOn: waitingOn,
            waiting: waiting,
            unreadThreads: unreadShown,
            pinnedThreads: pinnedThreads,
            userStoppedThreads: userStoppedThreads,
            stoppedChildren: liveStoppedChildren,
            newFrom: newFrom,
            listed: gathering.named,
            listedHomes: gathering.homes,
            started: started,
            talks: gathering.talks,
            catsWork: catsWork.intersection(Set(threadsByID.keys).union(waiting.ideas.map(\.threadID)).union(waiting.reports.map(\.threadID))),
            onPhone: onPhone.intersection(catsWork).intersection(knownNonTalks),
            shadesRoutes: shadesRoutes,
            hasPhone: hasPhone,
            alsoSentHeard: alsoSentHeard,
            isReading: isReading,
            readingThreads: readingThreads,
            unreadable: unreadable,
            cantReachT3: cantReachT3,
            searchingT3: searchingT3,
            pulls: gathering.pulls
        )
    }

    private static func extractPulls(from threads: [AgentThread]) -> [String: String] {
        var pulls: [String: String] = [:]
        var seen: Set<String> = []
        for thread in threads {
            guard seen.insert(thread.id).inserted,
                  let pull = thread.pullRequest,
                  let urlString = pull.url,
                  let url = URL(string: urlString),
                  let key = Markup.pull(url)?.key,
                  pulls[key] == nil
            else { continue }
            pulls[key] = pull.state
        }
        return pulls
    }

    private static func sameArray<Element: Equatable>(_ lhs: [Element], _ rhs: [Element]) -> Bool {
        if lhs.count != rhs.count { return false }
        if lhs.isEmpty { return true }
        let sameBuffer = lhs.withUnsafeBufferPointer { lb in
            rhs.withUnsafeBufferPointer { rb in
                lb.baseAddress == rb.baseAddress
            }
        }
        return sameBuffer || lhs == rhs
    }

    private static func sameTranscripts(_ lhs: [String: [Exchange]], _ rhs: [String: [Exchange]]) -> Bool {
        if lhs.count != rhs.count { return false }
        for (key, value) in lhs {
            guard let other = rhs[key], sameArray(value, other) else { return false }
        }
        return true
    }

    private static func channelThread(_ id: String, _ thread: Gathered, in channelIDs: Set<ChannelID>) -> ChannelThread? {
        guard let parent = thread.messages.first else { return nil }
        return ChannelThread(
            id: id,
            title: thread.title,
            home: channelIDs.contains(thread.home) ? thread.home : .shades,
            owner: thread.owner,
            parent: parent,
            replies: Array(thread.messages.dropFirst()),
            isCut: thread.isCut,
            isPosted: thread.isPosted
        )
    }

    private static func run(of thread: AgentThread, in runs: [RunWork]) -> RunWork? {
        runs.last { $0.endedAt == nil && (thread.activeRunID == nil || thread.activeRunID == $0.id) }
    }

    private static func home(of owner: Kitten?) -> ChannelID {
        owner.map(ChannelID.of) ?? .shades
    }

    private static func speaker(of asker: Exchange.Asker, replier: Speaker, threads: [String: AgentThread], owner: (AgentThread) -> Kitten?, messagesThreads: [String: Date], catsWork: Set<String>) -> Speaker {
        switch asker {
        case .you:
            return .you
        case .schedule:
            return replier
        case .agent(let threadID):
            guard let threadID, let asking = threads[threadID] else { return .someoneElse }
            if let kitten = owner(asking) { return .kitten(kitten.id) }
            return messagesThreads[threadID] != nil || catsWork.contains(threadID) ? .cat : .someoneElse
        }
    }

    static func workspaceRoots(of thread: AgentThread, owner: Kitten?) -> [String] {
        var roots: [String] = []
        func append(_ path: String?) {
            guard let path, !path.isEmpty, !roots.contains(path) else { return }
            roots.append(path)
        }
        append(thread.projectPath)
        for folder in thread.folders { append(folder) }
        for folder in thread.remoteFolders { append(folder) }
        if roots.isEmpty, let owner {
            append(owner.folder)
            append(owner.project)
        }
        return roots
    }

    private static func messages(
        of exchange: Exchange,
        in threadID: String,
        title: String,
        asker: Speaker,
        replier: Speaker,
        isStillGoing: Bool,
        workspaceRoots: [String],
        isOnServer: Bool
    ) -> [ChannelMessage] {
        let talkingToItself = asker == replier
        var messages: [ChannelMessage] = []
        if (exchange.ask != nil || !exchange.files.isEmpty), !talkingToItself {
            messages.append(ChannelMessage(exchangeID: exchange.id, kind: .ask, speaker: asker, text: exchange.ask, at: exchange.askedAt, threadID: threadID, threadTitle: title, files: files(of: exchange, threadID: threadID)))
        }
        if exchange.reply != nil || exchange.failure != nil || (isStillGoing && !talkingToItself) {
            messages.append(ChannelMessage(
                exchangeID: exchange.id,
                kind: .reply,
                speaker: replier,
                text: exchange.reply,
                at: exchange.repliedAt ?? exchange.askedAt,
                threadID: threadID,
                threadTitle: title,
                earlierNotes: exchange.earlierNotes,
                isStillGoing: isStillGoing,
                failure: exchange.failure,
                files: exchange.reply.map { pictures(in: $0, threadID: threadID) } ?? [],
                workspaceRoots: workspaceRoots,
                isOnServer: isOnServer
            ))
        }
        return messages
    }

    private static func reacted(_ message: ChannelMessage, _ reactions: [String: [Reaction]]) -> ChannelMessage {
        guard message.text != nil || !message.files.isEmpty else { return message }
        var message = message
        message.reactions = reactions[message.id] ?? []
        return message
    }

    private static func files(of exchange: Exchange, threadID: String) -> [ChannelFile] {
        exchange.files.map { file in
            ChannelFile(
                name: file.name,
                attachmentID: file.attachmentID,
                source: file.isImage ? file.attachmentID.map { PictureSource.sent(threadID: threadID, attachmentID: $0) } : nil,
                isVideo: file.isVideo,
                mimeType: file.mimeType,
                byteCount: file.byteCount
            )
        }
    }

    static func pictures(in reply: String, threadID: String) -> [ChannelFile] {
        Markup.pictures(in: reply).compactMap { picture in
            PictureSource(picture.url, inThread: threadID).map { ChannelFile(name: picture.name, source: $0) }
        }
    }

    private static func channel(_ id: ChannelID, _ placed: [Placed], leavesOutThreads: Bool, pages: Int, isLoadingOlder: Bool) -> Channel {
        let ordered = placed.sorted { a, b in
            if a.position != b.position { return a.position < b.position }
            return a.sequence < b.sequence
        }
        let kept = keptExchanges * (pages + 1)
        return Channel(id: id, posts: ordered.suffix(kept).map(\.post), isCut: leavesOutThreads || ordered.count > kept, isLoadingOlder: isLoadingOlder)
    }

    private static func talk(in thread: AgentThread, _ exchanges: [Exchange], said: (String) -> String?) -> [ChannelMessage] {
        exchanges.enumerated().flatMap { index, exchange -> [ChannelMessage] in
            let isStillGoing = thread.status.isActive && index == exchanges.count - 1
            var messages: [ChannelMessage] = []
            if exchange.asker == .you, let ask = exchange.ask {
                messages.append(ChannelMessage(exchangeID: exchange.id, kind: .ask, speaker: .you, text: ask, at: exchange.askedAt, threadID: thread.id, threadTitle: thread.title, files: files(of: exchange, threadID: thread.id)))
            }
            let reply = exchange.reply.flatMap { isStillGoing ? saidSoFar($0) : said($0) }
            if reply != nil || exchange.failure != nil || isStillGoing {
                messages.append(ChannelMessage(
                    exchangeID: exchange.id,
                    kind: .reply,
                    speaker: .cat,
                    text: reply,
                    at: exchange.repliedAt ?? exchange.askedAt,
                    threadID: thread.id,
                    threadTitle: thread.title,
                    isStillGoing: isStillGoing && reply == nil,
                    failure: exchange.failure,
                    allowsWorkspaceFiles: false
                ))
            }
            return messages
        }
    }

    static func saidSoFar(_ reply: String) -> String? {
        var holdback = ReplyHoldback()
        return holdback.add(withoutPromptBlocks(reply)).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func withoutPromptBlocks(_ reply: String) -> String {
        Prompts.withoutBlocks(named: "screen|attached|sessions|kittens", in: reply)
    }

    static func said(_ reply: String) -> String? {
        let reply = withoutPromptBlocks(reply)
        let corrected = !Prompts.corrections(in: reply).owners.isEmpty
        switch ReplyHoldback().finish(fullText: reply) {
        case .answer(let text, _): return text.isEmpty ? (corrected ? CatWords.passedOnCorrection : nil) : text
        case .rewrite(let text): return text
        case .handoff(let task): return CatWords.handedOff(task)
        case .route: return CatWords.passedOnToSession
        case .kitten: return CatWords.passedOnToKitten
        }
    }

    private static func isEcho(of message: ChannelMessage, _ said: ChannelMessage) -> Bool {
        guard message.speaker == .you || message.speaker == .cat else { return false }
        return said.speaker == message.speaker && said.text == message.text && said.at >= message.at.addingTimeInterval(-60)
    }

    private static func owned(by kitten: Kitten, in threads: [AgentThread]) -> [AgentThread] {
        threads
            .map { thread in
                var thread = thread
                thread.title = title(of: thread, owner: kitten)
                return thread
            }
    }

    private static func urgency(_ thread: AgentThread) -> Int {
        KittenBoard.needsYou(thread) ? 0 : thread.status.isActive ? 1 : 2
    }

    private static func title(of thread: AgentThread, owner: Kitten) -> String {
        title(of: thread.title, owner: owner)
    }

    static func title(of title: String, owner: Kitten) -> String {
        let prefix = "\(owner.name):"
        guard title.hasPrefix(prefix) else { return title }
        return title.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    }

    static func slug(_ name: String) -> String {
        name.lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "_") }
            .joined(separator: "-")
    }
}

extension ChannelBook {
    var issueCount: Int { issues.reduce(0) { $0 + $1.threads.count } }

    func channel(_ id: ChannelID) -> Channel? {
        channels.first { $0.id == id }
    }

    func kitten(_ id: String) -> Kitten? {
        statuses.first { $0.id == id }?.kitten
    }

    func thread(holding request: String, else threadID: String) -> String {
        waiting.listed[request] ?? threadID
    }

    func kitten(of requestID: String) -> Kitten? {
        waiting.owners[requestID].flatMap { kitten($0) }
    }

    var mentionable: [Kitten] {
        statuses.filter { $0.state != .notSetUp }.map(\.kitten)
    }

    func writableKitten(in id: ChannelID) -> Kitten? {
        guard case .kitten(let kitten) = id else { return nil }
        return statuses.first { $0.id == kitten && $0.state != .notSetUp }?.kitten
    }

    func title(ofThread id: String) -> String {
        if let title = listed[id]?.title { return title }
        guard let thread = threads[id] else { return "" }
        return thread.title.isEmpty ? ChannelRows.firstWords(of: thread.parent.text ?? "") : thread.title
    }

    func isUserStopped(_ thread: AgentThread) -> Bool {
        userStoppedThreads.contains(thread.id)
    }

    func isUserStopped(thread id: String) -> Bool {
        userStoppedThreads.contains(id)
    }

    func canStop(thread id: String) -> Bool {
        guard !talks.contains(id), let thread = listed[id], !thread.isLiveTest, thread.isWorking else { return false }
        return thread.activeRunID != nil || thread.lastRunID != nil
    }

    func canCarryOn(_ thread: AgentThread, at now: Date) -> Bool {
        guard !talks.contains(thread.id),
              !thread.isLiveTest,
              !thread.isDelegated,
              !thread.isSettled,
              !thread.isWorking,
              thread.status == .failed || thread.status == .interrupted
        else { return false }
        if thread.stoppedByUsageLimit, let reset = thread.usageLimitResetAt, reset > now { return false }
        if case .claude = waitingOn[thread.id] { return false }
        return true
    }

    func canCarryOn(thread id: String, at now: Date) -> Bool {
        listed[id].map { canCarryOn($0, at: now) } ?? false
    }

    func carryOnAllEligible(at now: Date) -> [AgentThread] {
        var seen: Set<String> = []
        let pool = waiting.shadesWork + issues.flatMap(\.threads)
        return pool.filter { thread in
            guard seen.insert(thread.id).inserted else { return false }
            guard canCarryOn(thread, at: now),
                  !isUserStopped(thread),
                  !thread.stoppedByUsageLimit
            else { return false }
            if let started = thread.lastRunStartedAt, let ended = thread.lastRunEndedAt, started > ended {
                return false
            }
            let stoppedAt = thread.lastRunEndedAt ?? thread.updatedAt
            return now.timeIntervalSince(stoppedAt) <= Self.carryOnAllWindow
        }
    }

    mutating func eachMessage(_ change: (inout ChannelMessage) -> Void) {
        for thread in threads.values.indices {
            change(&threads.values[thread].parent)
            for index in threads.values[thread].replies.indices { change(&threads.values[thread].replies[index]) }
        }
        for channel in channels.indices {
            for post in channels[channel].posts.indices {
                switch channels[channel].posts[post] {
                case .message(var message):
                    change(&message)
                    channels[channel].posts[post] = .message(message)
                case .alsoSent(var message, let thread):
                    change(&message)
                    channels[channel].posts[post] = .alsoSent(message, thread: thread)
                case .thread:
                    break
                }
            }
        }
    }

    func message(_ id: String) -> ChannelMessage? {
        let loose = channels.flatMap(\.posts).compactMap { post -> ChannelMessage? in
            if case .message(let message) = post { message } else { nil }
        }
        return (threads.values.flatMap(\.messages) + loose).first { $0.id == id }
    }

    func canMarkUnread(_ id: String) -> Bool {
        listed[id] != nil && threads[id]?.isPosted == true && !talks.contains(id)
    }

    func knows(thread id: String) -> Bool {
        listed[id] != nil || threads[id].map { !$0.isStarting } == true
    }

    func home(ofThread id: String) -> ChannelID? {
        if talks.contains(id) { return .shades }
        if listed[id] != nil { return listedHomes[id] }
        return threads[id]?.home
    }

    func home(of kitten: Kitten?) -> ChannelID {
        kitten.map(ChannelID.of) ?? .shades
    }

    func status(of speaker: Speaker) -> KittenStatus? {
        statuses.first { .kitten($0.id) == speaker }
    }

    func name(of speaker: Speaker) -> String {
        switch speaker {
        case .you: return CatWords.you
        case .kitten: return status(of: speaker)?.kitten.name ?? CatWords.someoneElse
        case .cat: return CatWords.shades
        case .someoneElse: return CatWords.someoneElse
        }
    }

    func name(of id: ChannelID) -> String {
        switch id {
        case .kitten(let kitten): return self.kitten(kitten)?.name ?? kitten
        case .shades: return CatWords.shades
        }
    }

    func badge(of id: ChannelID) -> Int {
        guard case .kitten(let kitten) = id else { return 0 }
        let mine = { (request: String) in waiting.owners[request] == kitten }
        return waiting.approvals.filter { mine($0.id) }.count + waiting.questions.filter { mine($0.id) }.count
            + waiting.reports.filter { $0.needsYou && mine($0.id) }.count
    }

    func isUnread(_ id: ChannelID) -> Bool {
        !unreadThreads(in: .channel(id)).isEmpty
    }

    func unreadThreads(in place: ChannelPlace) -> [String] {
        switch place {
        case .activity: return []
        case .threads: return unreadThreads.filter { threads[$0].map(isYours) == true }.sorted()
        case .channel(let id): return unreadThreads.filter { threads[$0]?.isPosted == true && threads[$0]?.home == id }.sorted()
        }
    }

    var yours: [ChannelThread] {
        threads.values
            .filter(isYours)
            .sorted { a, b in
                let unreadA = unreadThreads.contains(a.id), unreadB = unreadThreads.contains(b.id)
                if unreadA != unreadB { return unreadA }
                if a.latest.at != b.latest.at { return a.latest.at > b.latest.at }
                return a.id < b.id
            }
    }

    private func isYours(_ thread: ChannelThread) -> Bool {
        thread.isPosted && thread.hasYou && !talks.contains(thread.id) && !catsWork.contains(thread.id)
    }

    func threads(in id: ChannelID) -> [String] {
        channel(id)?.posts.compactMap { if case .thread(let thread) = $0 { thread } else { nil } } ?? []
    }
}
