import Foundation
import ShadesCore

enum Landing: Equatable {
    case reached(String)
    case reachedWithoutFile(String)
    case stopped(String)

    var thread: String? {
        switch self {
        case .reached(let id), .reachedWithoutFile(let id): id
        case .stopped: nil
        }
    }
}

enum FrontDoorProblem: LocalizedError, Equatable {
    case notClaude, noFolder

    var errorDescription: String? {
        switch self {
        case .notClaude: return CatWords.frontDoorNotClaude
        case .noFolder: return CatWords.frontDoorNoFolder
        }
    }
}

extension AppController {
    static let rosterSize = 10
    static let rosterWindow: TimeInterval = 24 * 60 * 60
    static let rosterWait: TimeInterval = 1.5
    static let lookupCacheTTL: TimeInterval = 60

    func waitForThreadList() async {
        let deadline = Date().addingTimeInterval(threadListWait)
        while !threadListArrived, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func hasYourWords(_ thread: AgentThread) -> Bool {
        guard let words = thread.lastWordsFromYouAt else { return false }
        return !inbox.isAppWrite(to: thread.id, at: words)
    }

    func isUserFacing(_ thread: AgentThread) -> Bool {
        guard !thread.isDelegated else { return false }
        guard thread.startedByAgent else { return true }
        return isForYou(thread.id)
            || messagesThreads[thread.id] != nil
            || catsWork[thread.id] != nil
            || hasYourWords(thread)
            || KittenBoard.needsYou(thread)
            || inbox.needsYou(thread.id)
    }

    func rosterThreads(excluding current: String?, only isOffered: (AgentThread) -> Bool = { _ in true }) -> [AgentThread] {
        let at = now()
        return latestThreads
            .filter {
                $0.id != current
                    && ($0.status.isActive || at.timeIntervalSince($0.updatedAt) < Self.rosterWindow)
                    && !hiddenThreads.contains($0.id)
                    && !watch.isQuick($0.id)
                    && isUserFacing($0)
                    && isOffered($0)
            }
            .sorted { a, b in
                if a.status.isActive != b.status.isActive { return a.status.isActive }
                return a.updatedAt > b.updatedAt
            }
            .prefix(Self.rosterSize)
            .map { $0 }
    }

    func briefs(for threads: [AgentThread]) async -> [SessionBrief] {
        let backend = self.backend
        let readable = threads.filter { !isHeldBack($0) }
        var reports: [String: String] = [:]
        var missing: [AgentThread] = []
        for thread in readable {
            if let cached = channels.freshReply(for: thread) {
                if let cached { reports[thread.id] = cached }
            } else if let cached = cachedBriefReports[thread.id], cached.updatedAt == thread.updatedAt {
                if let report = cached.report { reports[thread.id] = report }
            } else {
                missing.append(thread)
            }
        }
        if !missing.isEmpty {
            let missingIDs = missing.map(\.id)
            let fetched = await firstOf(seconds: Self.rosterWait) { () -> [String: String?] in
                await withTaskGroup(of: (String, String?).self) { group in
                    for id in missingIDs {
                        group.addTask { (id, await backend.finalReport(threadID: id)) }
                    }
                    var found: [String: String?] = [:]
                    for await (id, report) in group {
                        found.updateValue(report, forKey: id)
                    }
                    return found
                }
            } ?? [:]
            for thread in missing {
                if let entry = fetched[thread.id] {
                    cachedBriefReports[thread.id] = (thread.updatedAt, entry)
                    if let report = entry { reports[thread.id] = report }
                }
            }
            if cachedBriefReports.count > 200 {
                let keep = Set(threads.map(\.id))
                cachedBriefReports = cachedBriefReports.filter { keep.contains($0.key) }
            }
        }

        let at = now()
        return threads.enumerated().map { index, thread in
            SessionBrief(
                number: index + 1,
                title: thread.title,
                project: thread.projectTitle,
                status: CatWords.sessionStatus(thread, now: at),
                model: ModelNames.friendly(model: thread.model),
                lastSaid: reports[thread.id].map { ReportDigest.firstSentences(of: $0) }
            )
        }
    }

    @discardableResult
    func sayPassedOn(_ said: String, threadID: String, missesScreen: Bool, asked: Int, followUp: Bool = false) -> Int? {
        guard missesScreen, asked == questionsAsked else {
            say(said, threadID: threadID, fades: true)
            return nil
        }
        line = nil
        post(caption: said, text: CatWords.sendTheLink, threadID: threadID, first: true)
        if let index = notices.firstIndex(where: { $0.id == lineCounter }) { notices[index].followUp = followUp }
        return lineCounter
    }

    func carriesScreen(_ shared: ScreenSnapshot?) -> Bool {
        shared.map { !$0.isPrivate && !$0.isEmpty } ?? false
    }

    func dropScreenWarning(for threadID: String?, run: String? = nil) {
        notices.removeAll { $0.text == CatWords.sendTheLink && $0.threadID == threadID && !$0.followUp && (run == nil || $0.after != run) }
        renderBubble()
    }

    func dropScreenWarnings(forFailuresIn threads: [AgentThread]) {
        let failed = Dictionary(threads.filter { $0.status == .failed }.map { ($0.id, $0.lastRunID) }, uniquingKeysWith: { first, _ in first })
        let before = notices.count
        notices.removeAll { notice in
            guard notice.text == CatWords.sendTheLink, !notice.followUp, let id = notice.threadID, let run = failed[id] else { return false }
            return notice.after == nil || (run != nil && notice.after != run)
        }
        if notices.count != before { renderBubble() }
    }

    func moveScreenWarnings(from threadID: String, to next: String) {
        let known = latestThreads.first { $0.id == next }
        let finishedWell = known.map { !$0.status.isActive && $0.status != .failed } == true
        for index in notices.indices where notices[index].text == CatWords.sendTheLink && notices[index].threadID == threadID {
            notices[index].threadID = next
            notices[index].after = finishedWell ? known?.lastRunID : nil
            notices[index].followUp = false
        }
        dropScreenWarnings(forFailuresIn: known.map { [$0] } ?? [])
    }

    func takeBackNotice(_ id: Int) {
        notices.removeAll { $0.id == id }
        renderBubble()
    }

    func cachedProjectID(atPath path: String) async -> String? {
        let key = FolderPath.standard(path)
        let current = now()
        if let cached = cachedProjectIDs[key], current.timeIntervalSince(cached.at) < Self.lookupCacheTTL {
            return cached.id
        }
        guard let id = await backend.projectID(atPath: path) else { return nil }
        cachedProjectIDs[key] = (id, now())
        return id
    }

    // Outside the repo: only Claude Code reads the router folder's settings, so another provider runs there only as Claude's fallback.
    func routerProjectID(for model: ModelChoice, usual: ModelChoice? = nil, at: Date? = nil) async throws -> String {
        guard model.isClaude || isFallbackFrontDoor(model, for: usual, at: at) else { throw FrontDoorProblem.notClaude }
        guard let folder = routerFolder() else { throw FrontDoorProblem.noFolder }
        if let id = await cachedProjectID(atPath: folder) { return id }
        do {
            let id = try await backend.addProject(atPath: folder, title: "Shades router")
            cachedProjectIDs[FolderPath.standard(folder)] = (id, now())
            return id
        } catch {
            // Outside the repo: T3 turns away a second project at the same folder, which another question may have just added.
            if let id = await cachedProjectID(atPath: folder) { return id }
            throw error
        }
    }

    func closeTalk(_ talk: String, archives: Bool) -> (Landing) -> Void {
        var closed = false
        return { [weak self] landing in
            guard let self, !closed else { return }
            closed = true
            let backend = self.backend
            if archives, let destination = landing.thread {
                self.channels.passedOn(talk, to: destination)
                Task { try? await backend.archive(threadID: talk) }
            } else {
                Task { try? await backend.settle(threadID: talk) }
            }
        }
    }

    func give(_ words: String, to kitten: Kitten, snapshot: ScreenSnapshot?, as errand: Errand = .work, youPicked: Bool = false, asked: Int? = nil, onStarted: ((Landing) -> Void)? = nil, refused: (() -> Void)? = nil) {
        let seesScreen = mayHaveScreen(kitten)
        let title = words.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        let takesAttached = !seesScreen && snapshot?.hasAttachedFiles == true && mayHaveAttachedFiles(kitten, title: title)
        let takesAppWindow = !seesScreen && snapshot?.hasAppWindow == true && mayCaptureChannelsWindow() && mayHaveAppWindow(kitten, title: title)
        if !seesScreen && !takesAttached, snapshot?.isDropped == true {
            if let refused { refused() } else { onStarted?(.stopped(CatWords.cantTakeFiles(kitten.name))) }
            say(CatWords.cantTakeFiles(kitten.name))
            if errand == .correction { give(words, to: kitten, snapshot: nil, as: .correctionCopy) }
            return
        }
        let shared = seesScreen ? snapshot : snapshot?.restricted(attached: takesAttached, appWindow: takesAppWindow)
        let attachedOnly = takesAttached || takesAppWindow
        let hasLookedAtTarget = seesScreen ? carriesScreen(shared)
            : takesAttached ? carriesScreen(shared)
            : takesAppWindow ? (shared?.isViewingAppWindow == true && carriesScreen(shared))
            : false
        let missesScreen = errand != .correctionCopy && !hasLookedAtTarget && ScreenWords.pointAtScreen(words)
        let asked = asked ?? questionsAsked
        flow = Task {
            guard let projectID = await backend.projectID(atPath: kitten.workspace) else {
                onStarted?(.stopped(CatWords.notSetUp(kitten)))
                tell(CatWords.notSetUp(kitten), as: errand)
                return
            }
            let mayStartThere = seesScreen && (shared == nil || settings.server?.sendsScreen == true)
            let place = mayStartThere ? await serverPlace(for: kitten, words: words, correction: errand != .work, screen: shared) : .thisMac
            startFrontier(
                title: nil,
                text: Prompts.forKitten(
                    kitten,
                    words: words,
                    snapshot: shared,
                    screenshotPath: seesScreen ? saveScreenshot(of: shared) : nil,
                    screenLeftOut: !seesScreen && !attachedOnly && snapshot != nil,
                    correction: errand != .work,
                    attachedOnly: attachedOnly
                ),
                snapshot: shared,
                projectID: projectID,
                kitten: kitten,
                as: errand,
                youPicked: youPicked,
                missesScreen: missesScreen,
                asked: asked,
                place: place,
                onStarted: onStarted
            )
        }
    }

    enum Place: Equatable {
        case thisMac
        case server(ServerPrompt)
        case thisMacInstead(since: ServerNotStarted.Reason)
        case thisMacAskedFor(by: String, hadScreen: Bool)

        var askedForBy: String? { if case .thisMacAskedFor(let thread, _) = self { thread } else { nil } }
        var carriesOnWithScreen: Bool { if case .thisMacAskedFor(_, let hadScreen) = self { hadScreen } else { false } }
        var ranHereSince: ServerNotStarted.Reason? { if case .thisMacInstead(let reason) = self { reason } else { nil } }
    }

    private struct PlaceThere: Sendable {
        var projectID: String
        var kittensFolder: String?
    }

    private nonisolated static func serverFolder(for repository: String?, on server: ServerBackend) async throws -> String? {
        guard let repository else { return nil }
        return try await server.folder(forRepository: repository)
    }

    func serverPlace(for kitten: Kitten, words: String, correction: Bool, screen: ScreenSnapshot? = nil) async -> Place {
        guard let server, kitten.runsOn == .server, activeClaudeFallback == nil, screen == nil || settings.server?.sendsScreen == true else {
            return .thisMac
        }
        let cacheKey = "\(FolderPath.standard(kitten.workspace))\0\(FolderPath.standard(kitten.folder))"
        let resolved: PlaceThere
        if let cached = cachedServerPlaces[cacheKey], now().timeIntervalSince(cached.at) < Self.lookupCacheTTL {
            resolved = PlaceThere(projectID: cached.projectID, kittensFolder: cached.kittensFolder)
        } else {
            let worksElsewhere = kitten.workspace != kitten.folder
            let backend = self.backend
            async let workedInLookup = backend.repository(atPath: kitten.workspace)
            async let ownLookup: String? = worksElsewhere ? backend.repository(atPath: kitten.folder) : nil
            let (workedIn, own) = await (workedInLookup, ownLookup)
            guard let workedIn else { return .thisMac }
            if worksElsewhere, own == nil { return .thisMac }
            let found = await firstOf(seconds: serverWait) { () -> Result<PlaceThere?, Error> in
                do {
                    async let projectIDLookup = server.projectID(forRepository: workedIn)
                    async let folderLookup = Self.serverFolder(for: own, on: server)
                    let (projectID, folder) = try await (projectIDLookup, folderLookup)
                    guard let projectID else { return .success(nil) }
                    if own != nil, folder == nil { return .success(nil) }
                    return .success(PlaceThere(projectID: projectID, kittensFolder: folder))
                } catch {
                    return .failure(error)
                }
            }
            guard activeClaudeFallback == nil else { return .thisMac }
            switch found {
            case .success(let there?):
                cachedServerPlaces[cacheKey] = (there.projectID, there.kittensFolder, now())
                resolved = there
            case .success(nil):
                return .thisMac
            case .failure, nil:
                return .thisMacInstead(since: .noAnswer)
            }
        }
        guard activeClaudeFallback == nil else { return .thisMac }
        var kittenThere = kitten
        if let folder = resolved.kittensFolder { kittenThere.folder = folder }
        guard let screen else {
            return .server(ServerPrompt(
                for: kittenThere,
                words: words,
                correction: correction,
                model: settings.frontierModel,
                runtimeMode: frontierMode(carrying: nil),
                projectID: resolved.projectID
            ))
        }
        let withScreen = ServerPrompt(
            for: kittenThere,
            words: words,
            screen: screen,
            correction: correction,
            model: settings.frontierModel,
            frontierMode: frontierMode(carrying: screen),
            projectID: resolved.projectID
        )
        return withScreen.map(Place.server) ?? .thisMac
    }

    func bringLevel(_ folder: String) async {
        guard let command = settings.syncCommand, !command.isEmpty else { return }
        let name = URL(fileURLWithPath: folder).lastPathComponent
        guard SyncCommand.isPlainName(name) else { return }
        let run = runSync
        _ = await firstOf(seconds: syncWait) { await run(command + [name]) }
    }

    func mayHaveScreen(_ kitten: Kitten) -> Bool {
        let sharesWithScreenless = loadKittens().contains {
            !$0.seesScreen && KittenBoard.belongs(title: "", projectPath: kitten.workspace, to: $0)
        }
        return kitten.seesScreen && !sharesWithScreenless
    }

    func mayHaveScreen(_ thread: AgentThread) -> Bool {
        thread.takesScreen && !loadKittens().contains { !$0.seesScreen && KittenBoard.belongs(thread, to: $0) }
    }

    func mayHaveAttachedFiles(_ kitten: Kitten, title: String = "") -> Bool {
        let sharesWithRefusing = loadKittens().contains {
            $0.refusesAttachedFiles && KittenBoard.belongs(title: title, projectPath: kitten.workspace, to: $0)
        }
        return !kitten.refusesAttachedFiles && !sharesWithRefusing
    }

    func mayHaveAppWindow(_ kitten: Kitten, title: String = "") -> Bool {
        let sharesWithRefusing = loadKittens().contains {
            $0.refusesAppWindow && KittenBoard.belongs(title: title, projectPath: kitten.workspace, to: $0)
        }
        return !kitten.refusesAppWindow && !sharesWithRefusing
    }

    func kittens(behind kitten: Kitten?, title: String = "") -> [Kitten] {
        let others = loadKittens().filter { $0 != kitten && KittenBoard.belongs(title: title, projectPath: kitten?.workspace, to: $0) }
        return (kitten.map { [$0] } ?? []) + others
    }

    func takesFiles(_ target: MessageTarget) -> Bool {
        guard target.takesFiles else { return false }
        switch target {
        case .router:
            guard settings.lockdown != nil else { return true }
            guard let kitten = lockedDownKitten else { return false }
            if let id = settings.lockdown?.thread { return latestThreads.first { $0.id == id }.map(takesFiles) ?? false }
            return mayHaveAttachedFiles(kitten)
        case .newThread(let kitten):
            return mayHaveAttachedFiles(kitten)
        case .thread(let id, _, _):
            return (latestThreads.first { $0.id == id } ?? channels.listed(id)).map(takesFiles) ?? false
        case .starting, .question:
            return false
        }
    }

    private func takesFiles(_ thread: AgentThread) -> Bool {
        if mayHaveScreen(thread) { return true }
        return thread.machine == .mac && thread.takesScreen && !loadKittens().contains { $0.refusesAttachedFiles && KittenBoard.belongs(thread, to: $0) }
    }

    func forward(
        _ words: String,
        to thread: AgentThread,
        snapshot: ScreenSnapshot?,
        correction: Bool = false,
        youPicked: Bool = false,
        behavior: FollowUpBehavior,
        asked: Int? = nil,
        refused: (() -> Void)? = nil,
        unheard: ((String) -> Void)? = nil,
        landed: ((Landing) -> Void)? = nil
    ) {
        let isQuick = watch.isQuick(thread.id)
        let asked = asked ?? questionsAsked
        let turn = snapshot == nil ? nil : fileTurns.next(in: thread.id)
        forwardTask = Task {
            await turn?.comes()
            var seesScreen = thread.takesScreen
            if seesScreen, snapshot != nil { seesScreen = await isClearOfScreenlessKittens(thread) }
            var takesAttached = false
            if !seesScreen, thread.machine == .mac, thread.takesScreen, snapshot?.hasAttachedFiles == true {
                takesAttached = await isClearOfFileRefusingKittens(thread)
            }
            var takesAppWindow = false
            if !seesScreen, thread.machine == .mac, thread.takesScreen, snapshot?.hasAppWindow == true, mayCaptureChannelsWindow() {
                takesAppWindow = await isClearOfAppWindowRefusingKittens(thread)
            }
            var landedAt: Landing?
            func land(_ landing: Landing) {
                guard landedAt == nil else { return }
                landedAt = landing
                turn?.isOver()
                landed?(landing)
            }
            let leavesOutFile = !seesScreen && !takesAttached && snapshot?.isDropped == true
            guard !leavesOutFile || !youPicked else {
                say(CatWords.cantTakeFiles(thread.title))
                refused?()
                land(.stopped(CatWords.cantTakeFiles(thread.title)))
                return
            }
            if correction {
                correctionSends.start(thread.id, wasDispatcher: dispatchers.contains(thread.id), wasCorrected: inbox.wasCorrected(thread.id))
                dispatchers.remove(thread.id)
                noteCorrection(in: thread.id)
            }
            let waits = behavior == .queue && thread.status.isActive
            if !youPicked { say(leavesOutFile ? CatWords.sentWithoutFile(thread) : waits ? CatWords.sentToBusy(thread) : CatWords.sentTo(thread), threadID: thread.id, fades: !leavesOutFile) }
            let shared = seesScreen ? snapshot : snapshot?.restricted(attached: takesAttached, appWindow: takesAppWindow)
            let attachedOnly = takesAttached || takesAppWindow
            let text = Prompts.forwarded(
                words: words,
                snapshot: thread.machine == .server ? shared?.withoutPathsOnThisMac : shared,
                screenshotPath: (!seesScreen || thread.machine == .server) ? nil : saveScreenshot(of: shared),
                screenLeftOut: !seesScreen && !attachedOnly && snapshot != nil,
                correction: correction,
                attachedOnly: attachedOnly
            )
            let hasLookedAtTarget = seesScreen ? carriesScreen(shared)
                : takesAttached ? carriesScreen(shared)
                : takesAppWindow ? (shared?.isViewingAppWindow == true && carriesScreen(shared))
                : false
            let missesScreen = !hasLookedAtTarget && ScreenWords.pointAtScreen(words, isFollowUp: true)
            var warning: Int?
            var heardBack = false
            var reached = true
            var noted: String?
            do {
                for try await event in backend.forward(threadID: thread.id, text: text, attachments: shared?.attachments ?? [], behavior: behavior) {
                    if case .started = event {
                        noted = noteSentToServer(words, in: thread.id, withScreen: snapshot != nil, correction: correction)
                        channels.confirmSent(in: thread.id)
                        land(leavesOutFile ? .reachedWithoutFile(thread.id) : .reached(thread.id))
                        if missesScreen {
                            warning = sayPassedOn(CatWords.sentTo(thread), threadID: thread.id, missesScreen: true, asked: asked, followUp: true)
                        }
                        continue
                    }
                    heardBack = true
                    switch event {
                    case .finished where isQuick:
                        reportOn(thread)
                    case .usageLimited(let message, let resetAt):
                        if thread.isClaude { noteClaudeUsageLimit(resetAt: resetAt, message: message) }
                        if let warning { takeBackNotice(warning) }
                        if isQuick { say(message, unasked: true) }
                    case .failed(let message):
                        if let warning { takeBackNotice(warning) }
                        if isQuick { say(message, unasked: true) }
                    default:
                        break
                    }
                }
            } catch {
                if !heardBack, let warning { takeBackNotice(warning) }
                if !heardBack { didntSendToServer(noted) }
                reached = heardBack
                let gotThere = landedAt != nil
                let problem = CatWords.problem(error, while: .agents)
                land(.stopped(problem))
                if !heardBack, !gotThere { unheard?(problem) }
                say(problem, unasked: heardBack)
            }
            land(.stopped(CatWords.noReply))
            if correction, let before = correctionSends.end(thread.id, reached: reached) {
                if before.wasDispatcher { dispatchers.insert(thread.id) }
                if !before.wasCorrected { forgetCorrection(in: thread.id) }
            }
        }
    }

    func isClearOfScreenlessKittens(threadID: String) async -> Bool {
        let screenless = loadKittens().filter { !$0.seesScreen }
        if screenless.isEmpty { return true }
        let backend = self.backend
        return await firstOf(seconds: Self.rosterWait) {
            await Self.traceIsClear(from: threadID, of: screenless, backend: backend)
        } ?? false
    }

    func isClearOfScreenlessKittens(_ thread: AgentThread) async -> Bool {
        await clearOfScreenlessKittens(thread) ?? false
    }

    func clearOfScreenlessKittens(_ thread: AgentThread) async -> Bool? {
        await clearance(of: thread, from: loadKittens().filter { !$0.seesScreen })
    }

    func isClearOfFileRefusingKittens(_ thread: AgentThread) async -> Bool {
        await isClear(thread, of: loadKittens().filter(\.refusesAttachedFiles))
    }

    func isClearOfAppWindowRefusingKittens(_ thread: AgentThread) async -> Bool {
        let all = loadKittens()
        let allowed = all.filter { !$0.seesScreen && $0.seesAppWindow }
        guard !allowed.isEmpty else { return false }
        let refusing = all.filter(\.refusesAppWindow)
        if refusing.contains(where: { KittenBoard.belongs(thread, to: $0) }) { return false }
        let backend = self.backend
        let id = thread.id
        guard let origins = await firstOf(seconds: Self.rosterWait, {
            await Self.trace(from: id, backend: backend)
        }) ?? nil else { return false }
        guard Self.areClear(origins, of: refusing) else { return false }
        return allowed.contains { kitten in
            KittenBoard.belongs(thread, to: kitten)
                || origins.contains { KittenBoard.belongs(title: $0.title, projectPath: $0.projectPath, to: kitten) }
        }
    }

    private func isClear(_ thread: AgentThread, of excluded: [Kitten]) async -> Bool {
        await clearance(of: thread, from: excluded) ?? false
    }

    private func clearance(of thread: AgentThread, from excluded: [Kitten]) async -> Bool? {
        if excluded.isEmpty { return true }
        if excluded.contains(where: { KittenBoard.belongs(thread, to: $0) }) { return false }
        let backend = self.backend
        let id = thread.id
        switch await firstOf(seconds: Self.rosterWait, { await Self.follow(from: id, backend: backend) }) {
        case .whole(let origins)?: return Self.areClear(origins, of: excluded)
        case .nobodyKnows?: return false
        case .unread?, nil: return nil
        }
    }

    enum WithClaudeOut: Equatable {
        case leaves([Kitten])
        case waits, leftAlone
    }

    func withClaudeOut(_ thread: AgentThread) async throws -> WithClaudeOut {
        guard !inRouterFolder(thread.projectPath), !watch.isQuick(thread.id),
              thread.isLiveTest != hidesTestThreads, !thread.isDelegated
        else { return .leftAlone }
        var traced = await Self.trace(from: thread.id, backend: backend)
        if traced == nil {
            try await backend.connect(for: thread.id)
            traced = await Self.trace(from: thread.id, backend: backend)
        }
        let origins = (traced ?? []) + [ThreadOrigin(title: thread.title, projectPath: thread.projectPath, startedBy: .unknown)]
        let allKittens = loadKittens()
        let kittens = allKittens.filter { !Self.areClear(origins, of: [$0]) }
        guard !origins.contains(where: { inRouterFolder($0.projectPath) }) else { return .leftAlone }
        if kittens.contains(where: \.waitsForClaude) { return .waits }
        if kittens.isEmpty, thread.isClaude, await mayBeScheduled(thread) { return .waits }
        if traced == nil, allKittens.contains(where: \.waitsForClaude) {
            return .waits
        }
        return .leaves(kittens)
    }

    private func mayBeScheduled(_ thread: AgentThread) async -> Bool {
        if scheduledThreadIDs.contains(thread.id) { return true }
        guard let tasks = await backend.scheduledTasks() else { return true }
        if thread.machine == .server, !backend.hasServerScheduledTasks { return true }
        return tasks.contains { $0.threadID == thread.id }
    }

    private nonisolated static func traceIsClear(from threadID: String, of screenless: [Kitten], backend: AgentBackend) async -> Bool {
        guard let origins = await trace(from: threadID, backend: backend) else { return false }
        return areClear(origins, of: screenless)
    }

    private nonisolated static func areClear(_ origins: [ThreadOrigin], of kittens: [Kitten]) -> Bool {
        !origins.contains { origin in
            kittens.contains { KittenBoard.belongs(title: origin.title, projectPath: origin.projectPath, to: $0) }
        }
    }

    private enum Trace: Sendable {
        case whole([ThreadOrigin])
        case nobodyKnows, unread
    }

    private nonisolated static func trace(from threadID: String, backend: AgentBackend) async -> [ThreadOrigin]? {
        guard case .whole(let origins) = await follow(from: threadID, backend: backend) else { return nil }
        return origins
    }

    private nonisolated static func follow(from threadID: String, backend: AgentBackend) async -> Trace {
        var next = threadID
        var origins: [String: ThreadOrigin] = [:]
        while origins[next] == nil {
            guard let origin = await backend.origin(of: next) else { return .unread }
            origins[next] = origin
            switch origin.startedBy {
            case .person: return .whole(Array(origins.values))
            case .thread(let starter): next = starter
            case .unknown: return .nobodyKnows
            case .unread: return .unread
            }
        }
        return .nobodyKnows
    }
}
