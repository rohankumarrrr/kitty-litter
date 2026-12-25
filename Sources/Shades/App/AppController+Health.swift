import Foundation
import ShadesCore

private final class FirstAnswer<Value>: @unchecked Sendable {
    var continuation: CheckedContinuation<Value?, Never>?

    func finish(_ value: Value?) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

private struct T3Answers {
    var silence: T3Silence?
    var reached = false
    var frontDoorError: Error?
    var kittensNotInT3: [Kitten] = []
    var routinesT3CanLose: [KittenRoutines] = []
    var doingGaps: [DoingGaps] = []
}

extension AppController {
    private static let sweepEvery: TimeInterval = 3600
    private static let sweepBack: TimeInterval = 24 * 3600

    func startHealthChecks() {
        healthTask = Task {
            await waitForThreadList()
            let findings = await runHealthCheck()
            if findings.contains(HealthCheck.badSignature) {
                say(CatWords.finding(HealthCheck.badSignature), unasked: true)
            }
        }
        sweeps = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.sweepEvery))
                await self?.sweepForMissedAsks()
            }
        }
    }

    func checkMyselfPressed() {
        healthTask = Task {
            missedAsks = await within(t3Wait) { await self.findMissedAsks() } ?? missedAsks
            await runHealthCheck(each: { [weak self] in self?.sayHowItWent($0) })
        }
    }

    func sweepForMissedAsks() async {
        let known = missedAsks
        missedAsks = await findMissedAsks()
        guard missedAsks != known else { return }
        let findings = await runHealthCheck()
        if let missed = findings.first(where: { $0.check == HealthCheck.asks && !$0.ok }) {
            say(CatWords.finding(missed), unasked: true)
        }
    }

    private func findMissedAsks() async -> MissedAsks {
        let kittens = loadKittens()
        let recent = now().addingTimeInterval(-Self.sweepBack)
        let late = now().addingTimeInterval(-Self.lateAfter)
        var missed = MissedAsks()
        for thread in watch.threads where !hiddenThreads.contains(thread.id) && (thread.status.isActive || thread.updatedAt >= recent) {
            let isKittens = kittens.contains { KittenBoard.belongs(thread, to: $0) }
            let owed = (isKittens ? inbox.owes(thread) : inbox.owesYours(thread) && isYourOwn(thread)) && (thread.lastRunEndedAt ?? thread.updatedAt) < late
            let held = inbox.passedUp[thread.id].map { isStuck($0, by: thread) } == true
            if owed || held { missed.unread.append(thread.title) }
            guard isKittens, let ended = try? await backend.endedRuns(of: thread),
                  inbox.missingRequests(in: ended, at: now()).contains(where: { ($0.endedAt ?? .distantFuture) < late })
            else { continue }
            missed.requests.append(thread.title)
            fileRequests(of: thread)
        }
        judged = [:]
        fileOwedReports()
        raiseWhatNobodyTookUp()
        return missed
    }

    private func sayHowItWent(_ findings: [HealthFinding]) {
        notices.removeAll { $0.caption == CatWords.selfCheckCaption && $0.threadID == nil }
        let problems = findings.filter { !$0.ok }
        let text = problems.isEmpty ? CatWords.allGood : problems.map(CatWords.finding).joined(separator: "\n\n")
        post(caption: CatWords.selfCheckCaption, text: text, threadID: nil)
    }

    @discardableResult
    func runHealthCheck(each: (([HealthFinding]) -> Void)? = nil, asksServer: Bool = true) async -> [HealthFinding] {
        healthChecks += 1
        let check = healthChecks
        if asksServer {
            askServer(tryingAgain: each != nil, each: each)
            askUsage(each: each)
        }
        let kittens = loadKittens().filter { !$0.planned }
        let asking = Task { await askT3(about: kittens) }
        if let answers = await within(t3Wait, { await asking.value }) {
            return await report(answers, kittens: kittens, check: check, each: each)
        }
        if check == healthChecks {
            t3Recheck = Task {
                if await within(t3StuckAfter, { await asking.value }) == nil {
                    await report(T3Answers(silence: .stuck), kittens: kittens, check: check, each: each)
                }
                await report(await asking.value, kittens: kittens, check: check, each: each)
            }
        }
        return await report(T3Answers(silence: .connecting), kittens: kittens, check: check, each: each)
    }

    static let serverSignInRenewsBefore: TimeInterval = 7 * 24 * 60 * 60

    private func askServer(tryingAgain: Bool, each: (([HealthFinding]) -> Void)?) {
        guard let server, serverCheck == nil else { return }
        serverCheck = Task {
            let found: ServerHealth
            do {
                let until = try await server.signedInUntil(tryingAgain: tryingAgain)
                found = .signedIn(until: until, renews: until.map { $0.timeIntervalSince(now()) > Self.serverSignInRenewsBefore } ?? true)
            } catch {
                found = .outOfReach(error.localizedDescription)
            }
            serverCheck = nil
            guard found != serverHealth else { return }
            serverHealth = found
            if health != nil { await runHealthCheck(each: each, asksServer: false) }
        }
    }

    private func askT3(about kittens: [Kitten]) async -> T3Answers {
        var answers = T3Answers()
        do { _ = try await routerProjectID(for: settings.quickModel) } catch { answers.frontDoorError = error }
        await waitForThreadList()
        answers.reached = threadListArrived
        guard answers.reached else { return answers }
        for kitten in kittens {
            if await backend.projectID(atPath: kitten.workspace) == nil { answers.kittensNotInT3.append(kitten) }
        }
        let schedules = await backend.scheduledTasks()
        if let schedules {
            let hasServer = latestThreads.contains { $0.machine == .server }
            noteScheduledTasks(schedules, sawServer: hasServer && backend.hasServerScheduledTasks)
        }
        answers.routinesT3CanLose = await routinesT3CanLose(of: kittens, among: schedules ?? [])
        answers.doingGaps = DoingGaps.found(for: kittens, backlogs: readPriorities(kittens).backlogs, threads: latestThreads, schedules: schedules)
        return answers
    }

    private func askUsage(each: (([HealthFinding]) -> Void)?) {
        guard let readUsageSummary, usageCheck == nil else { return }
        let today = UsageDay.string(now(), in: Calendar.current)
        usageCheck = Task {
            let found: UsageHealth
            do {
                _ = try await readUsageSummary(UsageQuery(sinceDay: today, untilDay: today, timeZone: TimeZone.current.identifier, provisional: true))
                found = .readable
            } catch {
                found = .unreadable(error.localizedDescription)
            }
            usageCheck = nil
            guard found != usageHealth else { return }
            usageHealth = found
            if health != nil { await runHealthCheck(each: each, asksServer: false) }
        }
    }

    private func routinesT3CanLose(of kittens: [Kitten], among schedules: [ScheduledTask]) async -> [KittenRoutines] {
        let tasks = schedules.filter(\.canBeLost)
        guard !tasks.isEmpty else { return [] }
        var found: [KittenRoutines] = []
        for kitten in kittens {
            var projects: Set<String> = []
            for path in Set([kitten.folder, kitten.project]) {
                if let id = await backend.projectID(atPath: path) { projects.insert(id) }
            }
            let lost = tasks.filter { projects.contains($0.projectID) }
            if !lost.isEmpty { found.append(KittenRoutines(kitten: kitten.name, tasks: lost)) }
        }
        return found
    }

    @discardableResult
    private func report(_ t3: T3Answers, kittens: [Kitten], check: Int, each: (([HealthFinding]) -> Void)?) async -> [HealthFinding] {
        var facts = await systemFacts()
        facts.inboxSaves = !inboxSaveFailed
        (facts.waitingLeft, facts.waitingLeftWithoutYou) = inbox.record.leftSince(now().addingTimeInterval(-7 * 24 * 3600))
        facts.missedAsks = missedAsks
        facts.settingsNotRead = settings.couldntRead
        facts.shortcutsTaken = takenShortcuts
        facts.quickestUpdate = quickestUpdate
        facts.phoneNeedsPairingAgain = phone?.door.needsPairingAgain ?? false
        facts.t3Silence = t3.silence
        facts.reachedT3 = t3.reached
        facts.kittensNotInT3 = t3.kittensNotInT3
        facts.routinesT3CanLose = t3.routinesT3CanLose
        facts.doingGaps = t3.doingGaps
        facts.usage = usageHealth
        facts.kittensCheck = KittensCheck(summary: kittensCheckSummary(), kittens: kittens, now: now())
        facts.claudeFallback = activeClaudeFallback
        facts.server = serverHealth
        facts.serverGetsScreen = settings.server?.sendsScreen == true
        facts.phoneHub = currentPhoneHubHealth()
        if let privateFolders = settings.privateFolders {
            facts.privateListUnreadable = privateFolders.folders == nil
            facts.privateFolderGone = await Task.detached(priority: .utility) { !privateFolders.areAllThere }.value
        }
        facts.activityLayoutAnomalies = ActivityDiagnostics.summary
        facts.lockdownKittenGone = settings.lockdown != nil && settings.lockdown != .holdingEverything && lockedDownKitten == nil
        facts.t3GivesRunIDs = !latestThreads.contains { $0.status == .completed && $0.lastRunID == nil }
        switch t3.frontDoorError {
        case let problem as FrontDoorProblem:
            facts.frontDoorProblem = problem
        case let error? where t3.reached:
            facts.frontDoorProjectTrouble = CatWords.problem(error, while: .agents)
        default:
            break
        }
        for kitten in kittens {
            if !fileExists(kitten.folder + "/CLAUDE.md") { facts.kittensWithoutInstructions.append(kitten.name) }
            // Outside the repo: only Claude Code reads the settings files that make up the screen block.
            if !kitten.seesScreen, settings.frontierModel.provider != "claudeAgent" || !screenBlockGaps(kitten.folder).isEmpty {
                facts.kittensOffScreenInNameOnly.append(kitten.name)
            }
        }

        let findings = HealthCheck.findings(from: facts)
        guard check == healthChecks else { return findings }
        health = findings
        reportHealth(findings, settings.lockdown.map { lockedDownKitten?.name ?? $0.kitten })
        each?(findings)
        return findings
    }

    private func within<Value>(_ seconds: TimeInterval, _ work: @escaping @MainActor () async -> Value) async -> Value? {
        let once = FirstAnswer<Value>()
        return await withCheckedContinuation { continuation in
            once.continuation = continuation
            Task { @MainActor in once.finish(await work()) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                once.finish(nil)
            }
        }
    }

    var screenBlockedBy: String? {
        health?.first { $0 == HealthCheck.badSignature }.map(CatWords.finding)
    }

    func currentPhoneHubHealth() -> PhoneHubHealth? {
        guard let hub = settings.phoneHub else { return nil }
        guard settings.phone else { return hubMayKnowPhones ? .mayKnowPhones : nil }
        if phoneHubStatus == .connected {
            return .connected(hub.publicAddress)
        }
        if phoneHubTokens.load() == nil {
            return phoneHubTokens.cantRead ? .tokenUnreadable : .missingToken
        }
        if case .disconnected(let why)? = phoneHubStatus {
            return .disconnected(why)
        }
        return .disconnected(nil)
    }
}
