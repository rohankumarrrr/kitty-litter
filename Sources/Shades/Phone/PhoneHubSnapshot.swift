import Foundation
import ShadesCore

@MainActor
enum PhoneHubSnapshot {
    private static let maxThreads = 200
    private static let maxMessagesPerThread = 80
    private static let maxRoutes = 50
    private nonisolated static let capturesMarkerBytes = Array("shades/captures".utf8)
    private nonisolated static let appSupportSuffixBytes = Array("library/application support/".utf8)

    struct Config {
        var macEnvironmentID: String?
        var serverSendsScreen: Bool
        var privateFolders: PrivateFolders?
        var quickModel: ModelChoice
        var frontierModel: ModelChoice
        var fallbackModel: ModelChoice
        var workMode: RuntimeMode
        var channelNotifications: [String: ChannelNotifications]
        var notifyFinished: FinishedNotifications
        var doNotDisturb: Bool
        var followUpBehavior: FollowUpBehavior
        var lockdown: Lockdown?
        var usageLine: String?
        var usage: PhoneUsage?
        var claudeFallbackResetAt: Date?
        var you: String?
        var userStoppedRuns: [String: String]
        var repositoryByPath: [String: String]
        var serverFolders: [ProjectFolder] = []
        var now: Date
        var timeZone = TimeZone.current
    }

    static func build(
        book: ChannelBook,
        kittens: [Kitten],
        priorities: Priorities,
        config: Config
    ) -> PhoneHubContents {
        var rest: [String: Any] = [
            "timeZone": config.timeZone.identifier,
            "serverSendsScreen": config.serverSendsScreen,
            "kittens": kittens.map { encodeKitten($0, repositoryByPath: config.repositoryByPath) },
            "quickModel": encodeModel(config.quickModel),
            "frontierModel": encodeModel(config.frontierModel),
            "fallbackModel": encodeModel(config.fallbackModel),
            "frontierMode": config.workMode.rawValue,
            "channelNotifications": encodeChannelNotifications(config.channelNotifications),
            "notifyFinished": config.notifyFinished.rawValue,
            "doNotDisturb": config.doNotDisturb,
            "followUpBehavior": config.followUpBehavior.rawValue,
            "userStopped": config.userStoppedRuns,
            "priorities": encodePriorities(priorities),
        ]
        if let macEnv = config.macEnvironmentID, !macEnv.isEmpty {
            rest["macEnvironmentId"] = macEnv
        }
        let privateFolders = config.privateFolders.flatMap { $0.folders == nil ? nil : $0 }
        if let privateFolders {
            rest["privateFolders"] = privateFolders.folders
            rest["readableServerFolders"] = readableServerFolders(in: book, andOf: config.serverFolders, privateFolders: privateFolders)
        }
        if let usageLine = config.usageLine, !usageLine.isEmpty {
            rest["usageLine"] = sanitize(usageLine)
        }
        if let usage = config.usage, let data = try? JSONEncoder().encode(usage), let object = try? JSONSerialization.jsonObject(with: data) {
            rest["usage"] = sanitizeStrings(in: object)
        }
        if let resetAt = config.claudeFallbackResetAt {
            rest["claudeFallback"] = ["resetAt": millis(resetAt)]
        }
        if let you = config.you, !you.isEmpty {
            rest["you"] = you
        }

        let owners = KittenBoard.Owners(kittens)
        var listed: [String: PhoneHubContents.Listed] = [:]
        var privateThreadIDs: Set<String> = []
        var holds: [[String]: Bool?] = [:]
        func holdHere(_ thread: AgentThread) -> Bool? {
            if let known = holds[thread.folders] { return known }
            let held = config.privateFolders?.holdHere(thread)
            holds.updateValue(held, forKey: thread.folders)
            return held
        }
        func isPrivate(_ thread: AgentThread, hasKittenOwner: Bool) -> Bool {
            holdHere(thread) ?? !hasKittenOwner
        }

        let waitingIDs = book.waiting.threadIDs.union(book.waiting.ideas.map(\.threadID))
        let sortedListed = book.listed.values.sorted { ($0.updatedAt, $0.id) > ($1.updatedAt, $1.id) }
        for thread in sortedListed {
            if listed.count >= maxThreads, !book.unreadThreads.contains(thread.id), !waitingIDs.contains(thread.id) { continue }
            if staysOnMac(threadID: thread.id, thread: thread, in: book) { continue }
            let owner = owners.of(thread)
            if isPrivate(thread, hasKittenOwner: owner != nil) { privateThreadIDs.insert(thread.id) }
            listed[thread.id] = PhoneHubContents.Listed(
                thread: thread,
                owner: owner?.id,
                home: book.home(ofThread: thread.id) ?? owner.map(ChannelID.of),
                repository: thread.projectPath.flatMap { config.repositoryByPath[FolderPath.standard($0)] },
                mayBeRead: privateFolders.map { !$0.holdsBack(thread, here: holdHere(thread)) }
            )
        }

        var threads: [String: PhoneHubContents.Thread] = [:]
        for (id, row) in listed {
            guard let channelThread = book.threads[id] else { continue }
            let leavesOutWords = privateThreadIDs.contains(id) || isPrivate(row.thread, hasKittenOwner: channelThread.owner != nil)
            threads[id] = PhoneHubContents.Thread(
                id: channelThread.id,
                title: channelThread.title,
                home: channelThread.home,
                machine: row.thread.machine,
                hasYou: channelThread.hasYou,
                updatedAt: row.thread.updatedAt,
                owner: channelThread.owner,
                messages: leavesOutWords ? [] : channelThread.messages.suffix(maxMessagesPerThread)
            )
        }

        rest["unreadThreads"] = book.unreadThreads.filter { listed[$0] != nil }.sorted()
        rest["schedules"] = book.schedules
            .filter { task in task.machine == .mac && hasKitten(task, kittens: kittens, listed: book.listed, repositoryByPath: config.repositoryByPath) }
            .map { encodeSchedule($0, repositoryByPath: config.repositoryByPath) }
        rest["waiting"] = encodeWaiting(
            book.waiting,
            book: book,
            allowedThreadIDs: Set(listed.keys),
            privateThreadIDs: privateThreadIDs,
            lockdown: config.lockdown
        )
        rest["shadesRoutes"] = book.shadesRoutes.filter { !$0.answersAboutMacFiles }.suffix(maxRoutes).map(encodeRoute)
        return PhoneHubContents(syncedAt: millis(config.now), rest: rest, listed: listed, threads: threads)
    }

    private static func readableServerFolders(in book: ChannelBook, andOf projects: [ProjectFolder], privateFolders: PrivateFolders) -> [[String: Any]] {
        var isHeldBack: [ProjectFolder: Bool] = [:]
        for var thread in book.listed.values where thread.machine == .server {
            guard let project = thread.project, isHeldBack[project] == nil else { continue }
            thread.isPrivateOnServer = project.isPrivate
            isHeldBack[project] = privateFolders.holdsBack(thread)
        }
        let withThreads = Set(isHeldBack.keys.map(\.withoutTheAnswer))
        for project in projects where !withThreads.contains(project.withoutTheAnswer) {
            isHeldBack[project] = privateFolders.holdsBack(project)
        }
        let heldBack = isHeldBack.filter(\.value).keys.map(\.withoutTheAnswer)
        let readable = Set(isHeldBack.keys.map(\.withoutTheAnswer)).subtracting(heldBack)
        return readable.sorted { $0.path < $1.path }.compactMap { project in
            project.otherFolders.map { others -> [String: Any] in ["path": project.path, "repositories": project.repositories, "otherFolders": others] }
        }
    }

    private static func hasKitten(_ task: ScheduledTask, kittens: [Kitten], listed: [String: AgentThread], repositoryByPath: [String: String]) -> Bool {
        let repository = { (path: String) in repositoryByPath[FolderPath.standard(path)] }
        let ran = task.threadID.flatMap { listed[$0] }
        let title = task.title.lowercased()
        return kittens.contains { kitten in
            if kitten.planned { return false }
            if KittenBoard.belongs(title: task.title, projectPath: task.projectPath, to: kitten) { return true }
            if title.hasPrefix("\(kitten.name.lowercased()):") || ran.map({ KittenBoard.belongs($0, to: kitten) }) == true { return true }
            guard let shared = task.projectPath.flatMap(repository) else { return false }
            return [kitten.folder, kitten.project].contains { repository($0) == shared }
        }
    }

    static func staysOnMac(threadID: String, thread: AgentThread?, in book: ChannelBook) -> Bool {
        if thread?.projectTitle == "Shades router" { return true }
        return PhonePlace.staysOnMac(.thread(threadID, in: .threads), in: book)
    }

    static func isPrivateThread(_ thread: AgentThread, hasKittenOwner: Bool, privateFolders: PrivateFolders?) -> Bool {
        if let privateFolders {
            if let held = privateFolders.holdHere(thread) { return held }
            return !hasKittenOwner
        }
        return !hasKittenOwner
    }

    static func sanitizeStrings(in value: Any) -> Any {
        switch value {
        case let text as String: sanitize(text)
        case let list as [Any]: list.map(sanitizeStrings(in:))
        case let object as [String: Any]: object.mapValues(sanitizeStrings(in:))
        default: value
        }
    }

    nonisolated static func sanitize(_ text: String) -> String {
        let withoutScreen = Prompts.withoutBlocks(named: "screen", in: text)
        return redactCapturePaths(in: withoutScreen)
    }

    private nonisolated static func lowercaseASCII(_ byte: UInt8) -> UInt8 {
        (byte >= 65 && byte <= 90) ? byte + 32 : byte
    }

    private nonisolated static func findCapturesMarker(in utf8: String.UTF8View, from start: String.Index) -> Range<String.Index>? {
        let needle = capturesMarkerBytes
        let needleCount = needle.count
        var index = start
        while index < utf8.endIndex {
            if lowercaseASCII(utf8[index]) == needle[0] {
                var probe = utf8.index(after: index)
                var matched = 1
                while matched < needleCount, probe < utf8.endIndex, lowercaseASCII(utf8[probe]) == needle[matched] {
                    probe = utf8.index(after: probe)
                    matched += 1
                }
                if matched == needleCount {
                    return index..<probe
                }
            }
            index = utf8.index(after: index)
        }
        return nil
    }

    private nonisolated static func appSupportStart(in utf8: String.UTF8View, before end: String.Index, limit: String.Index) -> String.Index? {
        let suffix = appSupportSuffixBytes
        var probe = end
        var index = suffix.count - 1
        while true {
            guard probe > limit else { return nil }
            probe = utf8.index(before: probe)
            guard lowercaseASCII(utf8[probe]) == suffix[index] else { return nil }
            if index == 0 { return probe }
            index -= 1
        }
    }

    private nonisolated static func isCapturePathDelimiter(_ scalar: UnicodeScalar) -> Bool {
        scalar.properties.isWhitespace
            || scalar == "\""
            || scalar == "'"
            || scalar == "`"
            || scalar == "<"
            || scalar == ">"
            || scalar == "|"
    }

    private nonisolated static func redactCapturePaths(in text: String) -> String {
        let utf8 = text.utf8
        guard var match = findCapturesMarker(in: utf8, from: utf8.startIndex) else {
            return text
        }
        let scalars = text.unicodeScalars
        var result = ""
        result.reserveCapacity(utf8.count)
        var copiedUpTo = scalars.startIndex
        while true {
            let prefixEnd = appSupportStart(in: utf8, before: match.lowerBound, limit: copiedUpTo) ?? match.lowerBound
            var runStart = prefixEnd
            var firstSlash: String.Index?
            while runStart > copiedUpTo {
                let prev = scalars.index(before: runStart)
                let scalar = scalars[prev]
                if isCapturePathDelimiter(scalar) { break }
                if scalar == "/" { firstSlash = prev }
                runStart = prev
            }
            let slashOrEnd = firstSlash ?? prefixEnd
            let captureStart: String.Index
            if slashOrEnd > copiedUpTo {
                let before = scalars.index(before: slashOrEnd)
                captureStart = scalars[before] == "~" ? before : slashOrEnd
            } else {
                captureStart = slashOrEnd
            }
            var captureEnd = match.upperBound
            if captureEnd < scalars.endIndex, scalars[captureEnd] == "/" {
                while captureEnd < scalars.endIndex, !isCapturePathDelimiter(scalars[captureEnd]) {
                    captureEnd = scalars.index(after: captureEnd)
                }
            }
            result.unicodeScalars.append(contentsOf: scalars[copiedUpTo..<captureStart])
            result.unicodeScalars.append(contentsOf: "[capture]".unicodeScalars)
            copiedUpTo = captureEnd
            guard copiedUpTo < utf8.endIndex,
                  let next = findCapturesMarker(in: utf8, from: copiedUpTo)
            else { break }
            match = next
        }
        result.unicodeScalars.append(contentsOf: scalars[copiedUpTo...])
        return result
    }

    private static func encodeKitten(_ kitten: Kitten, repositoryByPath: [String: String]) -> [String: Any] {
        var entry: [String: Any] = [
            "id": kitten.id,
            "name": kitten.name,
            "role": kitten.role,
            "covers": kitten.covers,
            "folder": kitten.folder,
            "project": kitten.project,
            "workspace": kitten.workspace,
            "planned": kitten.planned,
            "seesScreen": kitten.seesScreen,
            "inbox": kitten.usesInbox,
            "runsOn": kitten.runsOn.rawValue,
            "usesFallback": kitten.usesFallback,
            "takesAttachedFiles": kitten.takesAttachedFiles,
            "seesAppWindow": kitten.seesAppWindow,
        ]
        if let color = ChannelSpeakerLook.color(of: kitten) {
            entry["color"] = Opal.hex(color)
        }
        if let repo = repositoryByPath[FolderPath.standard(kitten.folder)] {
            entry["folderRepositoryKey"] = repo
        }
        if let repo = repositoryByPath[FolderPath.standard(kitten.project)] {
            entry["projectRepositoryKey"] = repo
        }
        return entry
    }

    private static func encodeModel(_ choice: ModelChoice) -> [String: Any] {
        [
            "provider": choice.provider,
            "model": choice.model,
            "effort": choice.effort,
        ]
    }

    private static func encodeChannelNotifications(_ notifications: [String: ChannelNotifications]) -> [String: [String: Any]] {
        notifications.mapValues { item in
            [
                "muted": item.muted,
                "phone": item.phone.rawValue,
                "mac": item.mac.rawValue,
            ]
        }
    }

    private static func encodePriorities(_ priorities: Priorities) -> [String: Any] {
        var backlogs: [String: [String: Any]] = [:]
        for (kittenID, backlog) in priorities.backlogs {
            backlogs[kittenID] = [
                "items": backlog.items.map { item -> [String: Any] in
                    var dict: [String: Any] = [
                        "level": item.level.rawValue,
                        "what": sanitize(item.what),
                    ]
                    if let date = item.date { dict["date"] = date }
                    if let words = item.words { dict["words"] = sanitize(words) }
                    if let thread = item.thread { dict["thread"] = thread }
                    return dict
                },
            ]
        }
        var result: [String: Any] = ["backlogs": backlogs]
        if let focus = priorities.focus { result["focus"] = sanitize(focus) }
        return result
    }

    nonisolated static func encodeListed(_ listed: PhoneHubContents.Listed) -> [String: Any] {
        let thread = listed.thread
        var entry: [String: Any] = [
            "id": thread.id,
            "title": sanitize(thread.title),
            "status": thread.status.rawValue,
            "isWorking": thread.isWorking,
            "turnEnded": thread.turnEnded,
            "machine": thread.machine.rawValue,
            "updatedAt": millis(thread.updatedAt),
            "createdBy": thread.startedByAgent ? "agent" : "user",
            "hasYourWords": thread.lastWordsFromYouAt != nil,
            "home": homeKey(listed.home),
            "model": thread.model,
            "stoppedByUsageLimit": thread.stoppedByUsageLimit,
        ]
        if let projectTitle = thread.projectTitle { entry["projectTitle"] = projectTitle }
        if let projectPath = thread.projectPath {
            entry["projectPath"] = projectPath
            if let repo = listed.repository { entry["repositoryKey"] = repo }
        }
        if let lastRunID = thread.lastRunID { entry["lastRunID"] = lastRunID }
        if let activeRunID = thread.activeRunID { entry["activeRunID"] = activeRunID }
        if let ended = thread.lastRunEndedAt { entry["lastRunEndedAt"] = millis(ended) }
        if let owner = listed.owner { entry["ownerId"] = owner }
        if let mayBeRead = listed.mayBeRead { entry["mayBeRead"] = mayBeRead }
        if let provider = thread.provider { entry["provider"] = provider }
        if let pr = thread.pullRequest {
            var prDict: [String: Any] = [
                "number": pr.number,
                "state": pr.state,
                "watched": pr.watched,
            ]
            if let checks = pr.checks { prDict["checks"] = checks }
            if let review = pr.review { prDict["review"] = review }
            entry["pullRequest"] = prDict
        }
        return entry
    }

    nonisolated static func encodeThread(_ thread: PhoneHubContents.Thread) -> [String: Any] {
        var entry: [String: Any] = [
            "id": thread.id,
            "title": sanitize(thread.title),
            "home": homeKey(thread.home),
            "machine": thread.machine.rawValue,
            "hasYou": thread.hasYou,
            "updatedAt": millis(thread.updatedAt),
        ]
        if let owner = thread.owner { entry["ownerId"] = owner }
        return entry
    }

    nonisolated static func encodeMessage(_ message: ChannelMessage) -> [String: Any] {
        var entry: [String: Any] = [
            "id": message.id,
            "exchangeID": message.exchangeID,
            "kind": message.kind.rawValue,
            "speaker": speakerValue(message.speaker),
            "at": millis(message.at),
            "isStillGoing": message.isStillGoing,
            "earlierNotes": message.earlierNotes,
        ]
        let sanitizedText = message.text.map(sanitize)
        if let sanitizedText {
            entry["text"] = sanitizedText
        }
        if let failure = message.failure {
            entry["failure"] = sanitize(failure)
        }
        let safeFiles = message.files.compactMap { file -> [String: Any]? in
            let lowered = file.name.lowercased()
            if lowered.contains("shades/captures/") || lowered.contains("captures/") { return nil }
            var dict: [String: Any] = ["name": sanitize(file.name)]
            if file.couldntShow { dict["failed"] = true }
            return dict
        }
        if !safeFiles.isEmpty { entry["files"] = safeFiles }
        let workspaceFiles: [WorkspaceFileRef] = if message.kind == .reply, message.allowsWorkspaceFiles, let sanitizedText {
            WorkspaceFile.references(in: sanitizedText, roots: message.workspaceRoots, isServer: message.isOnServer)
                .filter { !$0.path.lowercased().contains("shades/captures/") && !$0.path.lowercased().hasPrefix("captures/") }
        } else {
            []
        }
        if !workspaceFiles.isEmpty {
            entry["workspaceFiles"] = workspaceFiles.map { ref -> [String: Any] in
                var dict: [String: Any] = [
                    "path": ref.path,
                    "name": ref.name,
                    "label": ref.displayLabel,
                    "mediaType": ref.contentType,
                ]
                if let folder = ref.folder { dict["folder"] = folder }
                return dict
            }
        }
        return entry
    }

    private static func encodeSchedule(_ task: ScheduledTask, repositoryByPath: [String: String]) -> [String: Any] {
        var entry: [String: Any] = [
            "id": task.id,
            "title": sanitize(task.title),
            "enabled": task.enabled,
            "machine": task.machine.rawValue,
        ]
        if let projectPath = task.projectPath {
            entry["projectPath"] = projectPath
            if let repo = repositoryByPath[FolderPath.standard(projectPath)] {
                entry["repositoryKey"] = repo
            }
        }
        if let threadID = task.threadID { entry["threadID"] = threadID }
        return entry
    }

    private static func encodeWaiting(
        _ waiting: Waiting,
        book: ChannelBook,
        allowedThreadIDs: Set<String>,
        privateThreadIDs: Set<String>,
        lockdown: Lockdown?
    ) -> [String: Any] {
        func threadAllowed(_ id: String) -> Bool {
            allowedThreadIDs.contains(id) && !privateThreadIDs.contains(id)
        }
        func machine(for threadID: String) -> String {
            (book.listed[threadID]?.machine ?? .mac).rawValue
        }

        let approvals: [[String: Any]] = waiting.approvals.compactMap { req in
            let threadID = waiting.listed[req.id] ?? req.threadID
            guard threadAllowed(threadID) else { return nil }
            var dict: [String: Any] = [
                "id": req.id,
                "threadID": threadID,
                "threadTitle": sanitize(req.threadTitle),
                "kind": approvalKindValue(req.kind),
                "summary": sanitize(req.summary),
                "createdAt": millis(req.createdAt),
                "machine": machine(for: threadID),
                "shown": req.shown.proof,
            ]
            if let owner = waiting.owners[req.id] { dict["kittenID"] = owner }
            return dict
        }

        let questions: [[String: Any]] = waiting.questions.compactMap { question in
            let threadID = waiting.listed[question.id] ?? question.threadID
            guard threadAllowed(threadID) else { return nil }
            var dict: [String: Any] = [
                "id": question.id,
                "threadID": threadID,
                "threadTitle": sanitize(question.threadTitle),
                "text": sanitize(question.text),
                "machine": machine(for: threadID),
                "shown": question.shown.proof,
            ]
            if let owner = waiting.owners[question.id] { dict["kittenID"] = owner }
            if let form = question.form {
                dict["form"] = [
                    "parts": form.parts.map { part -> [String: Any] in
                        [
                            "key": part.key,
                            "text": sanitize(part.text),
                            "options": part.options.map(sanitize),
                            "values": part.values,
                            "takesOwnWords": part.takesOwnWords,
                            "picksSeveral": part.picksSeveral,
                        ]
                    },
                ]
            }
            return dict
        }

        let reports: [[String: Any]] = waiting.reports.compactMap { entry in
            guard threadAllowed(entry.threadID) else { return nil }
            if entry.kind == .decision && !entry.needsYou { return nil }
            var dict: [String: Any] = [
                "id": entry.id,
                "threadID": entry.threadID,
                "threadTitle": sanitize(entry.threadTitle),
                "kind": entry.kind.rawValue,
                "text": sanitize(CatWords.reportText(entry)),
                "at": millis(entry.at),
                "newsAt": millis(entry.newsAt),
                "machine": machine(for: entry.threadID),
                "shown": entry.shown.proof,
            ]
            if let owner = waiting.owners[entry.id] { dict["kittenID"] = owner }
            if let answer = CatWords.reportAnswer(entry) { dict["answer"] = sanitize(answer) }
            if let request = entry.request { dict["request"] = request }
            if let ask = entry.ask {
                var askDict: [String: Any] = [
                    "ask": sanitize(ask.ask),
                    "readFromWords": ask.readFromWords,
                ]
                if let why = ask.why { askDict["why"] = sanitize(why) }
                if let review = ask.review { askDict["review"] = sanitize(review) }
                dict["ask"] = askDict
            }
            if let choice = entry.choice {
                var choiceDict: [String: Any] = [
                    "choose": sanitize(choice.choose),
                    "why": sanitize(choice.why),
                    "options": choice.options.map { ["label": sanitize($0.label), "does": sanitize($0.does)] },
                ]
                if let review = choice.review { choiceDict["review"] = sanitize(review) }
                dict["choice"] = choiceDict
            }
            if let change = entry.change {
                var changeDict: [String: Any] = [
                    "file": change.file,
                    "with": change.with,
                ]
                if let replace = change.replace { changeDict["replace"] = replace }
                if let why = change.why { changeDict["why"] = sanitize(why) }
                if let review = change.review { changeDict["review"] = sanitize(review) }
                dict["change"] = changeDict
            }
            return dict
        }

        let ideas: [[String: Any]] = waiting.ideas.compactMap { entry in
            guard threadAllowed(entry.threadID) else { return nil }
            var ideaDict: [String: Any] = [
                "idea": sanitize(entry.idea.idea),
                "why": sanitize(entry.idea.why),
                "size": sanitize(entry.idea.size),
            ]
            if let review = entry.idea.review { ideaDict["review"] = sanitize(review) }
            var dict: [String: Any] = [
                "id": entry.id,
                "request": entry.request,
                "threadID": entry.threadID,
                "threadTitle": sanitize(entry.threadTitle),
                "idea": ideaDict,
                "at": millis(entry.at),
                "machine": machine(for: entry.threadID),
                "shown": entry.shown.proof,
            ]
            if let kittenID = entry.kittenID { dict["kittenID"] = kittenID }
            return dict
        }

        var result: [String: Any] = [
            "approvals": approvals,
            "questions": questions,
            "reports": reports,
            "ideas": ideas,
            "sendingIdeas": Array(waiting.sendingIdeas).sorted(),
            "settled": waiting.settled.filter { threadAllowed($0.value) && machine(for: $0.value) == Machine.server.rawValue }.keys.sorted(),
        ]
        if let lockdown {
            var lockDict: [String: Any] = ["kitten": lockdown.kitten]
            if let thread = lockdown.thread { lockDict["thread"] = thread }
            result["lockdown"] = lockDict
        }
        return result
    }

    private static func encodeRoute(_ route: ShadesRoute) -> [String: Any] {
        var dict: [String: Any] = [
            "id": route.id,
            "asked": sanitize(route.asked),
            "at": millis(route.at),
            "updatedAt": millis(route.updatedAt),
            "kind": route.kind.rawValue,
            "fileLeftOut": route.fileLeftOut,
            "hasFiles": route.attachedFiles,
        ]
        if let answer = route.displayAnswer { dict["answer"] = sanitize(answer) }
        if let kittenID = route.kittenID { dict["kittenID"] = kittenID }
        if let kittenName = route.kittenName { dict["kittenName"] = kittenName }
        if let threadID = route.threadID { dict["threadID"] = threadID }
        if let threadTitle = route.threadTitle { dict["threadTitle"] = sanitize(threadTitle) }
        if let note = route.note { dict["note"] = sanitize(note) }
        return dict
    }

    private static func approvalKindValue(_ kind: ApprovalKind) -> String {
        switch kind {
        case .command: return "command"
        case .fileRead: return "file-read"
        case .fileChange: return "file-change"
        case .mcpElicitation: return "mcp-elicitation"
        case .permission: return "permission"
        }
    }

    private nonisolated static func homeKey(_ home: ChannelID?) -> String {
        switch home {
        case .kitten(let id): return "c:\(id)"
        case .shades: return "shades"
        case nil: return "threads"
        }
    }

    private nonisolated static func speakerValue(_ speaker: Speaker) -> String {
        switch speaker {
        case .you: return "you"
        case .kitten(let id): return "kitten:\(id)"
        case .cat: return "cat"
        case .someoneElse: return "agent"
        }
    }

    private nonisolated static func millis(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }
}
