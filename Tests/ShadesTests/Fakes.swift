import CoreGraphics
@testable import Shades
import ShadesContext
import ShadesCore
import ShadesT3
import XCTest

@MainActor
func outOfSight<T>(_ make: () -> T) -> T {
    let was = Offstage.isOn
    Offstage.isOn = true
    defer { Offstage.isOn = was }
    return make()
}

final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func add(_ entry: String) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

@MainActor
final class FakeStage: CatStage {
    let log: Log
    var bubbles: [BubbleContent?] = []
    var catSaid: [String] {
        bubbles.compactMap { bubble in
            switch bubble {
            case .line(let text, _), .notice(_, let text, _, _), .reply(let text, _, _, _, _): text
            default: nil
            }
        }
    }
    var input: InputRequest?
    var status: CatStatus = .none
    var busy = false
    var celebrated = 0
    var wentHome = 0
    var came = 0
    var ranTo: CGRect?
    var held: [String?] = []
    var statusText = ""
    var kittens: [KittenStatus]?
    var isKittensVisible: Bool { kittens != nil }
    var channelsShown: [ChannelBook] = []
    var channelsUpdated: [ChannelBook] = []
    var copied: String?
    var openedSettings: [Permissions.Pane] = []
    var usageLines: [String?] = []
    var usageBoards: [UsageBoard] = []
    var arriveImmediately = true
    var isPointerOnBubble = false
    var pendingArrival: (() -> Void)?
    var ownWindowAt: CGRect?

    init(log: Log) { self.log = log }

    var bubble: BubbleContent? { bubbles.last ?? nil }

    func catWake() {}
    func catHold(_ word: String?) { held.append(word) }
    func catStatus(_ status: CatStatus) { self.status = status }
    func catLevel(_ level: Float) {}
    func catAgentsBusy(_ busy: Bool) { self.busy = busy }
    func catCelebrate() { celebrated += 1 }
    func catPet() {}
    var doNotDisturb = false
    func catDoNotDisturb(_ on: Bool) { doNotDisturb = on }
    func catComeToYou(arrived: @escaping () -> Void) {
        came += 1
        if arriveImmediately { arrived() } else { pendingArrival = arrived }
    }
    func catRun(toRegion region: CGRect, arrived: @escaping () -> Void) {
        ranTo = region
        log.add("catRun")
        arrived()
    }
    func catGoHome() { wentHome += 1 }
    func isOwnWindow(at region: CGRect) -> Bool { ownWindowAt?.contains(CGPoint(x: region.midX, y: region.midY)) == true }
    func showBubble(_ content: BubbleContent?) { bubbles.append(content) }
    var isInputVisible: Bool { input != nil }
    func showInput(_ request: InputRequest) {
        log.add("showInput")
        input = request
    }
    func setInputText(_ text: String) {}
    func submitInput(_ text: String) {
        let request = input
        input = nil
        request?.onSubmit(text)
    }
    func hideInput() {
        let request = input
        input = nil
        request?.onCancel()
    }
    var listeningIn: VoiceBox?
    func showListening(in box: VoiceBox?) { listeningIn = box }
    func showStatus(_ status: String, needsYou: Bool) {
        statusText = status
    }
    var needsYouBadge = 0
    func showNeedsYou(_ count: Int) { needsYouBadge = count }
    var isFrontmost = false
    var ownBoxTakesTyping = false
    var typedInOwnBox: [String] = []
    func typeInOwnBox(_ text: String) -> Bool {
        guard ownBoxTakesTyping else { return false }
        typedInOwnBox.append(text)
        return true
    }
    func showKittens(_ statuses: [KittenStatus]) { kittens = statuses }
    func hideKittens() { kittens = nil }
    var isChannelsOpen = false
    var isChannelsCovered = false
    var isChannelsInFront: Bool { isChannelsOpen && !isChannelsCovered }
    var visibleChannelsWindowID: CGWindowID? = nil
    var isViewingChannelsWindow = false
    var channelsSelection: ChannelSelection? = nil
    var isSearchingChannels = false
    var isChannelsOnCustomPage = false
    var selections: [ChannelSelection?] = []
    func showChannels(_ book: ChannelBook, selecting selection: ChannelSelection?) {
        channelsShown.append(book)
        selections.append(selection)
        if let selection { channelsSelection = selection }
        isChannelsOpen = true
        isChannelsCovered = false
    }
    func updateChannels(_ book: ChannelBook) { channelsUpdated.append(book) }
    func hideChannels() { isChannelsOpen = false }
    var isMessagesBoxTyping = false
    var streamedInMessages: [String] = []
    var finishedDictationInMessages: [String] = []
    var keptInMessages: [String] = []
    var sentInMessages: [String] = []
    var messagesBoxHeld = false
    func holdMessagesBox() { messagesBoxHeld = true }
    func streamInMessages(_ text: String) { streamedInMessages.append(text) }
    func finishDictationInMessages(_ text: String) {
        finishedDictationInMessages.append(text)
        messagesBoxHeld = false
    }
    func keepInMessages(_ text: String) {
        keptInMessages.append(text)
        messagesBoxHeld = false
    }
    func sendInMessages(_ text: String) {
        sentInMessages.append(text)
        messagesBoxHeld = false
    }
    func releaseMessagesBox() { messagesBoxHeld = false }
    var settingsShown: [(form: SettingsForm, overMessages: Bool)] = []
    var settingsForms: [SettingsForm] = []
    func showSettings(_ form: SettingsForm, overMessages: Bool) {
        settingsShown.append((form, overMessages))
        settingsForms.append(form)
    }
    func settingsChanged(_ form: SettingsForm) { settingsForms.append(form) }
    var textSizes: [TextSize] = []
    var fonts: [String?] = []
    func showText(size: TextSize, font: String?) {
        textSizes.append(size)
        fonts.append(font)
    }
    var pairings: [PhonePairingCard?] = []
    var onPairing: ((PhonePairingCard?) -> Void)?
    func showPairing(_ card: PhonePairingCard?) {
        pairings.append(card)
        onPairing?(card)
    }
    func copyToPasteboard(_ text: String) { copied = text }
    func openSettings(_ pane: Permissions.Pane) { openedSettings.append(pane) }
    func showUsageLine(_ line: String?) { usageLines.append(line) }
    func showUsage(_ board: UsageBoard) { usageBoards.append(board) }

    func type(_ text: String) {
        submitInput(text)
    }
}

final class FakeBackend: AgentBackend, @unchecked Sendable {
    enum Mode: String { case start, followUp, forward }
    struct Sent {
        var mode: Mode
        var threadID: String?
        var prompt: AgentPrompt
        var behavior: FollowUpBehavior?
    }

    private let lock = NSLock()
    private var _sent: [Sent] = []
    private var _responses: [(String, ApprovalDecision)] = []
    private var _opened: [String] = []
    private var watcher: AsyncStream<[AgentThread]>.Continuation?
    var replies: [[AgentReplyEvent]] = []
    var routerSays: [String: String] = [:]
    var replyTo: ((AgentPrompt) -> [AgentReplyEvent]?)?
    var held: Task<Void, Never>?
    var afterHeld: [AgentReplyEvent] = []
    var heldBeforeStarted: Task<Void, Never>?
    var failFollowUpsAfter: Task<Void, Never>?
    var heldProject: Task<Void, Never>?
    var reports: [String: String] = [:]
    var projects: [String: String] = [:]
    var repositories: [String: String] = [:]
    var scheduled: [ScheduledTask]?
    var serverSchedulesArrived = true
    var hasServerScheduledTasks: Bool { serverSchedulesArrived }
    var usage: ClaudeUsage?
    private var _settled: [String] = []
    private var _archived: [String] = []
    var settled: [String] { lock.withLock { _settled } }
    var archived: [String] { lock.withLock { _archived } }
    var failFollowUps = false
    var failResponses = false
    var origins: [String: ThreadOrigin] = [:]
    var untraceable: Set<String> = []
    var holdStarts = false
    var whileReadingAReport: (() async -> Void)?
    var whileFindingAProject: (() async -> Void)?
    var connectError: Error?
    var streamError: Error?
    var forwardError: Error?
    var droppedAfterReply: Error?
    var runReports: [String: String] = [:]
    var runs: [String: [EndedRun]] = [:]
    var silentRuns: Set<String> = []
    var readFails = false
    var addedProjects: [String] = []
    var addProjectError: Error?
    var nameThread: (Int) -> String = { "thread-\($0)" }
    private var count = 0

    var sent: [Sent] { lock.withLock { _sent } }
    var sentApartFromLooks: [Sent] { sent.filter { $0.prompt.title?.hasPrefix(AppController.reviewTitle) != true } }
    var responses: [(String, ApprovalDecision)] { lock.withLock { _responses } }
    var opened: [String] { lock.withLock { _opened } }

    private(set) var connects = 0

    @MainActor func connect() async throws {
        connects += 1
        if let connectError { throw connectError }
    }

    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        if prompt.text.hasPrefix("You are Shades,") {
            XCTAssertEqual(prompt.projectID, "project-router")
            if !prompt.model.isClaude {
                XCTAssertEqual(prompt.runtimeMode, .approvalRequired, "an off-Claude router must run in approval-required mode, not \(prompt.runtimeMode.rawValue)")
                XCTAssertTrue(prompt.text.contains(Prompts.offClaudeFrontDoor), "an off-Claude router must carry the tool-limit reminder")
            }
        }
        let id = lock.withLock { () -> Int in
            count += 1
            _sent.append(Sent(mode: .start, threadID: nil, prompt: prompt))
            return count
        }
        if holdStarts { return AsyncThrowingStream { $0.yield(.started(threadID: nameThread(id))) } }
        if let holdTurn, prompt.text.hasPrefix(holdTurn) { return heldTurn(threadID: nameThread(id)) }
        return play(threadID: nameThread(id), prompt: prompt)
    }

    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        lock.withLock { _sent.append(Sent(mode: .followUp, threadID: threadID, prompt: prompt)) }
        if failFollowUps {
            return AsyncThrowingStream { $0.finish(throwing: URLError(.badServerResponse)) }
        }
        if let failFollowUpsAfter {
            return AsyncThrowingStream { continuation in
                Task {
                    await failFollowUpsAfter.value
                    continuation.finish(throwing: URLError(.badServerResponse))
                }
            }
        }
        return play(threadID: threadID, prompt: prompt)
    }

    var holdQuestion: String?
    var holdTurn: String?
    private var heldTurns: [() -> Void] = []
    func releaseHeld() {
        let waiting = lock.withLock { () -> [() -> Void] in
            defer { heldTurns = [] }
            return heldTurns
        }
        waiting.forEach { $0() }
    }

    private func heldTurn(threadID: String, _ given: [AgentReplyEvent]? = nil) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let events = given ?? lock.withLock { replies.isEmpty ? [AgentReplyEvent.finished(fullText: "Okay.")] : replies.removeFirst() }
        return AsyncThrowingStream { continuation in
            continuation.yield(.started(threadID: threadID))
            lock.withLock {
                heldTurns.append {
                    events.forEach { continuation.yield($0) }
                    continuation.finish()
                }
            }
        }
    }

    var listed: [AgentThread]?
    var said: [String: [Exchange]] = [:]
    var unreadableTranscripts: Set<String> = []
    private(set) var listsAsked = 0
    var neverGivesItsList = false
    private let neverListed = AsyncStream<Void>.makeStream()
    var neverGivesItsSchedules = false
    private let neverScheduled = AsyncStream<Void>.makeStream()
    var environment: String?
    var neverGivesEnvironment = false
    private let neverEnvironment = AsyncStream<Void>.makeStream()
    @MainActor func environmentID() async -> String? {
        if neverGivesEnvironment { for await _ in neverEnvironment.stream {} }
        return environment
    }
    @MainActor func allThreads() async -> [AgentThread]? {
        listsAsked += 1
        if neverGivesItsList { for await _ in neverListed.stream {} }
        return listed
    }
    @MainActor func scheduledTasks() async -> [ScheduledTask]? {
        if neverGivesItsSchedules { for await _ in neverScheduled.stream {} }
        return scheduled
    }
    @MainActor func usageLimits() async -> UsageLimitsRead? {
        UsageLimitsRead(providers: usage.map { [ProviderLimits(id: "claudeAgent", driver: "claudeAgent", name: "Claude", checkedAt: $0.checkedAt, windows: $0.windows)] } ?? [], claude: usage)
    }
    var scheduledToggled: [(id: String, enabled: Bool, machine: Machine)] = []
    var scheduledRan: [(id: String, machine: Machine)] = []
    var scheduledActionError: Error?
    @MainActor func setScheduledTaskEnabled(id: String, enabled: Bool, on machine: Machine) async throws -> ScheduledTask {
        if let scheduledActionError { throw scheduledActionError }
        scheduledToggled.append((id, enabled, machine))
        if var list = scheduled, let index = list.firstIndex(where: { $0.id == id }) {
            list[index].enabled = enabled
            scheduled = list
            return list[index]
        }
        return ScheduledTask(id: id, title: id, projectID: "p", enabled: enabled, schedule: .other("interval"), threadID: nil, machine: machine)
    }
    @MainActor func runScheduledTaskNow(id: String, on machine: Machine) async throws -> ScheduledTask {
        if let scheduledActionError { throw scheduledActionError }
        scheduledRan.append((id, machine))
        if var list = scheduled, let index = list.firstIndex(where: { $0.id == id }) {
            list[index].lastRunStatus = .running
            scheduled = list
            return list[index]
        }
        return ScheduledTask(id: id, title: id, projectID: "p", enabled: true, schedule: .other("interval"), threadID: nil, lastRunStatus: .running, machine: machine)
    }
    @MainActor func exchanges(threadID: String) async -> [Exchange]? { unreadableTranscripts.contains(threadID) ? nil : said[threadID] ?? [] }
    var work: [String: [RunWork]] = [:]
    @MainActor func transcript(threadID: String) async -> ThreadTranscript? {
        await exchanges(threadID: threadID).map { ThreadTranscript(exchanges: $0, runs: work[threadID] ?? []) }
    }

    private func play(threadID: String, prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let routed = routerSays.first { prompt.text.contains("Their question: \($0.key)") }?.value
        let chosen = routed.map { [AgentReplyEvent.finished(fullText: $0)] } ?? replyTo?(prompt)
        let looks = prompt.title?.hasPrefix(AppController.reviewTitle) == true
        let events = chosen ?? (looks ? [.finished(fullText: "NONE")] : lock.withLock { replies.isEmpty ? [AgentReplyEvent.finished(fullText: "Okay.")] : replies.removeFirst() })
        if let holdQuestion, prompt.text.contains("Their question: \(holdQuestion)") {
            return heldTurn(threadID: threadID, events)
        }
        let error = streamError
        let dropped = droppedAfterReply
        let held = self.held
        let afterHeld = self.afterHeld
        let heldBeforeStarted = self.heldBeforeStarted
        return AsyncThrowingStream { continuation in
            if let error {
                continuation.finish(throwing: error)
                return
            }
            if let heldBeforeStarted {
                Task {
                    await heldBeforeStarted.value
                    continuation.yield(.started(threadID: threadID))
                    events.forEach { continuation.yield($0) }
                    if let held {
                        await held.value
                        afterHeld.forEach { continuation.yield($0) }
                    }
                    continuation.finish()
                }
                return
            }
            continuation.yield(.started(threadID: threadID))
            events.forEach { continuation.yield($0) }
            guard let held else {
                continuation.finish(throwing: dropped)
                return
            }
            Task {
                await held.value
                afterHeld.forEach { continuation.yield($0) }
                continuation.finish(throwing: dropped)
            }
        }
    }

    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        if let forwardError {
            return AsyncThrowingStream { $0.finish(throwing: forwardError) }
        }
        let prompt = AgentPrompt(text: text, attachments: attachments, model: .quick, runtimeMode: .auto)
        lock.withLock { _sent.append(Sent(mode: .forward, threadID: threadID, prompt: prompt, behavior: behavior)) }
        if let holdTurn, text.hasPrefix(holdTurn) { return heldTurn(threadID: threadID) }
        return play(threadID: threadID, prompt: prompt)
    }

    var losesAnswersToWhatWasSent = false
    var answerErrors: [String: Error] = [:]
    var taken: [String: String] = [:]
    var refusesNextAnswer = false
    private(set) var refusedNumbers: [String: Int] = [:]
    private var _answersTried: [String] = []
    var answersTried: [String] { lock.withLock { _answersTried } }

    private var runsWhenTaken: [String: Int] = [:]
    var whileReadingBeforeAnAnswer: (() -> Void)?

    private(set) var answersTaken: [String] = []

    func take(_ id: String, as text: String, in threadID: String) {
        taken[id] = text
        runsWhenTaken[id] = runs[threadID]?.count
    }

    private func turns(of threadID: String) -> [ThreadTurn]? {
        runs[threadID].map { runs in
            func heard(after count: Int) -> [ThreadTurn] {
                let answers = taken.sorted { $0.key < $1.key }.filter { min(runsWhenTaken[$0.key] ?? .max, runs.count) == count }
                return answers.isEmpty ? [] : [ThreadTurn(run: "run-an-answer-started-after-\(count)", report: nil, answers: answers.map { HeldAnswer(id: $0.key, text: $0.value) })]
            }
            return heard(after: 0) + runs.enumerated().flatMap { index, run in
                [ThreadTurn(run: run.id, report: run.report, answers: run.answers)] + heard(after: index + 1)
            }
        }
    }

    private func standing(of answer: CardAnswer) -> ThreadRequests.Standing {
        if let turns = turns(of: answer.threadID) { return ThreadRequests(turns).standing(of: answer) }
        return taken[answer.request].map { .answered($0) } ?? .asks
    }

    @MainActor func answer(_ answer: CardAnswer, after refused: RefusedTries, behavior: FollowUpBehavior, whileShown isShown: @escaping @Sendable () async -> Bool) async throws -> AnswerTaken {
        let id = answer.request
        lock.withLock { _answersTried.append(id) }
        if let trouble = answerErrors[answer.threadID] ?? forwardError { throw trouble }
        let stood = standing(of: answer)
        whileReadingBeforeAnAnswer?()
        switch stood {
        case .answered(let text):
            if losesAnswersToWhatWasSent { throw T3Error.connectionLost }
            return text == answer.text ? .yours : .another(text)
        case .changed: return .changed
        case .cantTell, .unknownLegacy: return .cantTell
        case .asks: guard await isShown() else { return .changed }
        }
        if refusesNextAnswer || refused.last < refusedNumbers[id, default: 0] {
            refusesNextAnswer = false
            refusedNumbers[id] = max(refusedNumbers[id, default: 0], refused.last + 1)
            await refused.note(refused.last + 1)
            throw T3Error.rejected("That thread takes nothing right now.")
        }
        for try await _ in forward(threadID: answer.threadID, text: answer.text, attachments: [], behavior: behavior) { break }
        take(id, as: answer.text, in: answer.threadID)
        answersTaken.append(id)
        if losesAnswersToWhatWasSent { throw T3Error.connectionLost }
        return .yours
    }

    @MainActor func deliver(threadID: String, text: String) async throws {
        if let forwardError { throw forwardError }
        let prompt = AgentPrompt(text: text, model: .quick, runtimeMode: .auto)
        lock.withLock { _sent.append(Sent(mode: .forward, threadID: threadID, prompt: prompt, behavior: .steer)) }
    }

    struct CarryOn: Hashable {
        var threadID: String
        var run: String
        var model: ModelChoice?
    }

    var refusesCarryOns = false
    var carryOnError: Error?
    var refusesSwitches = false
    var switchErrorsToThrow = 0
    var modes: [String: RuntimeMode] = [:]
    private var _carriedOn: [CarryOn] = []
    private var _carryOnNotes: [String] = []
    private var _switched: [String: UsualModel] = [:]
    private var _switchesAsked = 0
    private var _modesSet: [RuntimeMode] = []
    var carriedOn: [CarryOn] { lock.withLock { _carriedOn } }
    var carryOnNotes: [String] { lock.withLock { _carryOnNotes } }
    var switched: [String: UsualModel] { lock.withLock { _switched } }
    var switchesAsked: Int { lock.withLock { _switchesAsked } }
    var modesSet: [RuntimeMode] { lock.withLock { _modesSet } }

    @MainActor func carryOn(threadID: String, after run: String, text: String, on model: ModelChoice?) async throws -> Bool {
        XCTAssertTrue(text.hasPrefix("---\n"), "nothing above the line, so none of it passes for your own words")
        if let mode = modes[threadID], let model { XCTAssertEqual(mode.held(on: model.provider), mode, "in \(mode.rawValue) on \(model.provider), T3 allows everything without asking") }
        lock.withLock {
            _carriedOn.append(CarryOn(threadID: threadID, run: run, model: model))
            _carryOnNotes.append(text)
        }
        if let carryOnError { throw carryOnError }
        return !refusesCarryOns
    }

    @MainActor func switchModel(of threadID: String, to usual: UsualModel, whileStillAt expected: ExpectedRun = .any) async throws -> Bool {
        lock.withLock { _switchesAsked += 1 }
        if switchErrorsToThrow > 0 {
            switchErrorsToThrow -= 1
            throw URLError(.networkConnectionLost)
        }
        if refusesSwitches { return false }
        if case .run(let expectedRun) = expected,
           let current = listed?.first(where: { $0.id == threadID }),
           current.lastRunID != expectedRun
        {
            return false
        }
        if case .model(let model) = usual, let mode = modes[threadID] {
            XCTAssertEqual(mode.held(on: model.provider), mode, "\(threadID) must be in \(mode.held(on: model.provider).rawValue) before switching to \(model.provider)")
        }
        lock.withLock { _switched[threadID] = usual }
        return true
    }

    var modeChangesToRefuse = 0

    struct StoppedCall: Equatable {
        var threadID: String
        var runID: String
    }

    struct ContinuedCall: Equatable {
        var threadID: String
        var after: String?
        var text: String
    }

    private var _stoppedRuns: [StoppedCall] = []
    var stoppedRuns: [StoppedCall] { lock.withLock { _stoppedRuns } }
    var refusesStops = false

    @MainActor func stopRun(threadID: String, runID: String) async throws -> Bool {
        lock.withLock { _stoppedRuns.append(StoppedCall(threadID: threadID, runID: runID)) }
        return !refusesStops
    }

    private var _continuedRuns: [ContinuedCall] = []
    var continuedRuns: [ContinuedCall] { lock.withLock { _continuedRuns } }
    var refusesContinues = false

    @MainActor func continueRun(threadID: String, after run: String?, text: String) async throws -> Bool {
        lock.withLock { _continuedRuns.append(ContinuedCall(threadID: threadID, after: run, text: text)) }
        return !refusesContinues
    }

    @MainActor func setMode(_ mode: RuntimeMode, of threadID: String, from expected: RuntimeMode?) async throws -> Bool {
        if modeChangesToRefuse > 0 {
            modeChangesToRefuse -= 1
            return false
        }
        if let current = modes[threadID] {
            if current == mode { return true }
            if let expected, current != expected { return mode != .fullAccess }
        }
        lock.withLock { _modesSet.append(mode) }
        modes[threadID] = mode
        return true
    }

    func watchThreads() -> AsyncStream<[AgentThread]> {
        AsyncStream { continuation in watcher = continuation }
    }

    var asksNow: [String: ApprovalRequest] = [:]
    var questionsNow: [String: AgentQuestion] = [:]

    @MainActor func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {
        if failResponses { throw URLError(.notConnectedToInternet) }
        if let now = asksNow[request.id], now.shown != request.shown { throw ApprovalChanged(now: now) }
        lock.withLock { _responses.append((request.id, decision)) }
    }

    private var _answers: [(String, [[String]])] = []
    var answers: [(String, [[String]])] { lock.withLock { _answers } }

    @MainActor func answer(_ question: AgentQuestion, with answers: [[String]]) async throws {
        if failResponses { throw URLError(.notConnectedToInternet) }
        if let now = questionsNow[question.id], now.shown != question.shown { throw QuestionChanged() }
        lock.withLock { _answers.append((question.id, answers)) }
    }

    var neverAnswers = false
    var silentUntil: Task<Void, Never>?

    var repositoriesAsked: [String] = []
    var foldersThere: [ProjectFolder] = []
    var neverSaysRepositories = false

    @MainActor func repository(atPath path: String) async -> String? {
        repositoriesAsked.append(path)
        if neverSaysRepositories { await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in } }
        return repositories[path]
    }

    @MainActor func projectPath(forRepository repository: String) async -> String? {
        repositories.first { $0.value == repository }?.key
    }

    var isWatched: Bool { watcher != nil }

    var workspaceFiles: [String: Data] = [:]
    private var _workspaceFilesRequested: [(threadID: String, path: String)] = []
    var workspaceFilesRequested: [(threadID: String, path: String)] { lock.withLock { _workspaceFilesRequested } }

    func workspaceFile(threadID: String, path: String) async -> WorkspaceFileData? {
        lock.withLock { _workspaceFilesRequested.append((threadID, path)) }
        guard let ref = WorkspaceFile.validate(path),
              let data = lock.withLock({ workspaceFiles["\(threadID):\(ref.path)"] ?? workspaceFiles[ref.path] })
        else { return nil }
        return WorkspaceFileData(ref: ref, data: data)
    }

    var attachments: [String: DownloadedAttachment] = [:]
    private var _attachmentsRequested: [(threadID: String, id: String, maxBytes: Int)] = []
    var attachmentsRequested: [(threadID: String, id: String, maxBytes: Int)] { lock.withLock { _attachmentsRequested } }

    func attachment(threadID: String, id: String, maxBytes: Int) async -> DownloadedAttachment? {
        lock.withLock { _attachmentsRequested.append((threadID, id, maxBytes)) }
        guard let item = lock.withLock({ attachments["\(threadID):\(id)"] ?? attachments[id] }),
              item.data.count <= maxBytes
        else { return nil }
        return item
    }

    func show(_ threads: [AgentThread]) {
        watcher?.yield(threads)
    }

    @MainActor func projectID(atPath path: String) async -> String? {
        if lock.withLock({ neverAnswers }) { try? await Task.sleep(nanoseconds: 3_600_000_000_000) }
        if let silent = lock.withLock({ silentUntil }) { await silent.value }
        let happening = lock.withLock { () -> (() async -> Void)? in
            defer { whileFindingAProject = nil }
            return whileFindingAProject
        }
        await happening?()
        if let held = lock.withLock({ heldProject }), path.hasPrefix("/k/") { await held.value }
        return lock.withLock { projects[path] }
    }

    @MainActor func addProject(atPath path: String, title: String) async throws -> String {
        if let addProjectError { throw addProjectError }
        lock.withLock {
            addedProjects.append(path)
            projects[path] = "project-router"
        }
        return "project-router"
    }

    @MainActor func archive(threadID: String) async throws {
        lock.withLock { _archived.append(threadID) }
    }

    @MainActor func settle(threadID: String) async throws {
        lock.withLock { _settled.append(threadID) }
    }

    @MainActor func report(threadID: String, run: String?) async throws -> String? {
        let happening = lock.withLock { () -> (() async -> Void)? in
            defer { whileReadingAReport = nil }
            return whileReadingAReport
        }
        await happening?()
        let found = lock.withLock { () -> (fails: Bool, report: String?) in
            if readFails { return (true, nil) }
            if let run, silentRuns.contains(run) { return (false, nil) }
            if let run, let said = runReports[run] { return (false, said) }
            if let runs = runs[threadID] { return (false, runs.last { run == nil || $0.id == run }?.report) }
            return (false, reports[threadID])
        }
        if found.fails { throw URLError(.networkConnectionLost) }
        return found.report
    }

    @MainActor func endedRuns(of thread: AgentThread) async throws -> [EndedRun] {
        try lock.withLock {
            if readFails { throw URLError(.networkConnectionLost) }
            if let runs = runs[thread.id] { return runs }
            guard thread.status == .completed || thread.turnEnded else { return [] }
            guard let run = thread.lastRunID else {
                let said = reports[thread.id]
                return [EndedRun(id: "\(thread.id) \(said ?? "")", report: said, endedAt: thread.lastRunEndedAt)]
            }
            return [EndedRun(id: run, report: silentRuns.contains(run) ? nil : runReports[run] ?? reports[thread.id], endedAt: thread.lastRunEndedAt)]
        }
    }

    var keptPictures: [String: Data] = [:]
    private var _picturesRequested: [(threadID: String?, attachmentID: String)] = []
    var picturesRequested: [(threadID: String?, attachmentID: String)] { lock.withLock { _picturesRequested } }

    @MainActor func picture(attachmentID: String) async -> Data? {
        lock.withLock { _picturesRequested.append((nil, attachmentID)) }
        return keptPictures[attachmentID]
    }

    @MainActor func picture(threadID: String, attachmentID: String) async -> Data? {
        lock.withLock { _picturesRequested.append((threadID, attachmentID)) }
        return keptPictures["\(threadID):\(attachmentID)"] ?? keptPictures[attachmentID]
    }

    @MainActor func picture(threadID: String, path: String) async -> Data? {
        keptPictures["\(threadID):\(path)"]
    }

    private(set) var originsAsked: [String] = []

    @MainActor func origin(of threadID: String) async -> ThreadOrigin? {
        originsAsked.append(threadID)
        if untraceable.contains(threadID) { return nil }
        return origins[threadID] ?? ThreadOrigin(title: "Work", projectPath: nil, startedBy: .person)
    }

    var openFails: Error?

    @MainActor func open(threadID: String) async throws {
        lock.withLock { _opened.append(threadID) }
        if let openFails { throw openFails }
    }
}

final class FakeContext: ScreenContextProviding, @unchecked Sendable {
    static let savedPath = "/tmp/shot.jpg"
    let log: Log
    var snapshotValue = ScreenSnapshot(appName: "Safari", windowTitle: "Pricing", screenshotJPEG: Data([1, 2, 3]))
    var region: CGRect? = CGRect(x: 100, y: 200, width: 50, height: 60)
    var saved = 0
    var snapshotError: Error?
    private(set) var options: [CaptureOptions] = []

    init(log: Log) { self.log = log }

    @MainActor func snapshot(_ options: CaptureOptions) async throws -> ScreenSnapshot {
        log.add("snapshot")
        self.options.append(options)
        if let snapshotError { throw snapshotError }
        return snapshotValue
    }

    @MainActor func pickRegion() async -> CGRect? {
        log.add("pickRegion")
        return region
    }

    func saveScreenshot(of snapshot: ScreenSnapshot) throws -> String? {
        saved += 1
        return snapshot.screenshotJPEG == nil ? nil : Self.savedPath
    }
}

final class FakeVoice: VoiceEngine {
    var endError: Error?
    let partials: AsyncStream<String>
    let levels: AsyncStream<Float>
    let partialsIn: AsyncStream<String>.Continuation
    private let levelsIn: AsyncStream<Float>.Continuation
    var transcript = Transcript(raw: "what is this", cleaned: "What is this?", audioSeconds: 1, latencySeconds: 0.1)
    var beginError: Error?
    var vocabulary: [String] = []
    var began = 0
    var ended = 0
    var cancelled = 0

    init() {
        (partials, partialsIn) = AsyncStream.makeStream(of: String.self)
        (levels, levelsIn) = AsyncStream.makeStream(of: Float.self)
    }

    @MainActor func prepare() async throws {}
    func setVocabulary(_ words: [String]) { vocabulary = words }
    func begin() throws {
        if let beginError { throw beginError }
        began += 1
    }
    var holdsEnd = false
    private var heldEnds: [CheckedContinuation<Void, Never>] = []
    var endsHeld: Int { heldEnds.count }
    @MainActor func end() async throws -> Transcript {
        ended += 1
        let said = transcript
        if holdsEnd { await withCheckedContinuation { heldEnds.append($0) } }
        if let endError { throw endError }
        return said
    }
    func finishEnd() { heldEnds.removeFirst().resume() }
    func cancel() { cancelled += 1 }
}

final class FakeInserter: TextInserting {
    var inserted: [String] = []
    var replaced: [(original: String, bundleID: String?, text: String)] = []
    var replaces = true
    @MainActor func insert(_ text: String) async throws { inserted.append(text) }
    @MainActor func replaceSelection(_ original: String, in bundleID: String?, with text: String) async -> Bool {
        replaced.append((original, bundleID, text))
        return replaces
    }
}

final class FakeKeys: KeyHoldMonitoring {
    var onPress: ((HoldKey) -> Void)?
    var onRelease: ((HoldKey) -> Void)?
    var onCancel: ((HoldKey) -> Void)?
    func start(keys: [HoldKey]) throws {}
    func stop() {}
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}

final class FakeServerBackend: ServerBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _started: [ServerPrompt] = []
    private var _lookups = 0
    var projects: [String: String] = [:]
    var folders: [String: String] = [:]
    var isDown = false
    var notStarted: ServerNotStarted.Reason?
    var dropsTheLaunch = false
    var holdsTheLaunch = false
    var neverAnswers = false
    var whileLookingUp: (() async -> Void)?
    var reply = AgentReplyEvent.finished(fullText: "Done.")
    private let never = AsyncStream<Void>.makeStream()
    private let hold = AsyncStream<Void>.makeStream()

    func letGo() { hold.continuation.finish() }

    var started: [ServerPrompt] { lock.withLock { _started } }
    var lookups: Int { lock.withLock { _lookups } }

    func signedInUntil(tryingAgain: Bool) async throws -> Date? {
        if isDown { throw URLError(.cannotConnectToHost) }
        return nil
    }

    func projectID(forRepository repository: String) async throws -> String? {
        lock.withLock { _lookups += 1 }
        if neverAnswers { for await _ in never.stream {} }
        if isDown { throw URLError(.cannotConnectToHost) }
        await whileLookingUp?()
        return projects[repository]
    }

    func projectFolders() async -> [ProjectFolder] { [] }

    func folder(forRepository repository: String) async throws -> String? {
        if isDown { throw URLError(.cannotConnectToHost) }
        return folders[repository]
    }

    func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let count = lock.withLock { () -> Int in
            _started.append(prompt)
            return _started.count
        }
        if let notStarted { return AsyncThrowingStream { $0.finish(throwing: ServerNotStarted(notStarted)) } }
        if dropsTheLaunch { return AsyncThrowingStream { $0.finish(throwing: URLError(.networkConnectionLost)) } }
        let hold = holdsTheLaunch ? hold.stream : nil
        let reply = reply
        return AsyncThrowingStream { continuation in
            let launching = Task {
                if let hold { for await _ in hold {} }
                continuation.yield(.started(threadID: "server-thread-\(count)"))
                continuation.yield(reply)
                continuation.finish()
            }
            continuation.onTermination = { _ in launching.cancel() }
        }
    }
}

extension FakeBackend: ServerBackend {
    func signedInUntil(tryingAgain: Bool) async throws -> Date? { nil }

    @MainActor func projectID(forRepository repository: String) async throws -> String? {
        repositories.first { $0.value == repository }.flatMap { projects[$0.key] }
    }

    @MainActor func folder(forRepository repository: String) async throws -> String? {
        repositories.first { $0.value == repository }?.key
    }

    @MainActor func projectFolders() async -> [ProjectFolder] { foldersThere }

    func start(_ prompt: ServerPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        start(AgentPrompt(text: prompt.text, model: prompt.model, runtimeMode: prompt.runtimeMode, projectID: prompt.projectID))
    }
}

extension AppController {
    func card(_ id: String) -> ShownCard {
        inbox.entries.first { $0.id == id }?.shown ?? inbox.ideas.first { $0.id == id }?.shown ?? ShownCard(id: id, proof: "none")
    }
}

extension ChannelBook {
    func card(_ id: String?) -> ShownCard {
        let cards = waiting.approvals.map(\.shown) + waiting.questions.map(\.shown) + waiting.reports.map(\.shown) + waiting.ideas.map(\.shown)
        return cards.first { $0.id == id } ?? ShownCard(id: id ?? "", proof: "none")
    }
}

extension PhoneAsk {
    func asShown(in book: ChannelBook) -> PhoneAsk {
        var ask = self
        ask.shown = book.card(id).proof
        return ask
    }
}

extension AppDependencies {
    @MainActor
    static func fakes(
        backend: AgentBackend = FakeBackend(),
        log: Log = Log(),
        context: ScreenContextProviding? = nil,
        voice: VoiceEngine? = nil,
        settings: Settings = Settings(),
        _ configure: (inout AppDependencies) -> Void = { _ in }
    ) -> AppDependencies {
        var dependencies = AppDependencies(
            backend: backend,
            context: context ?? FakeContext(log: log),
            voice: voice ?? FakeVoice(),
            inserter: FakeInserter(),
            keys: FakeKeys(),
            settings: settings,
            saveSettings: { _ in }
        )
        configure(&dependencies)
        return dependencies
    }
}
