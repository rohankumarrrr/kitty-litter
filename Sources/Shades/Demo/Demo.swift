import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ShadesCore
import ShadesT3

private struct DemoError: LocalizedError {
    var errorDescription: String?
}

final class DemoBackend: AgentBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var threads: [AgentThread]
    private var watchers: [UUID: AsyncStream<[AgentThread]>.Continuation] = [:]
    private var counter = 0
    private var sortedReplies: [String: String] = [:]
    private var reports: [String: String] = [:]
    private var said: [String: [Exchange]] = [:]
    private var moved: [String: Date] = [:]
    private var opened: [String: String] = [:]
    private var runs = DemoChannels.runs
    private var schedules = DemoChannels.schedules
    var connectFails = false
    var stuck = false
    var onOpen: ((String) -> Void)?

    init() {
        threads = [
            AgentThread(id: "demo-tidy", title: "Steve Pawsniak: Tidy up the pricing page", projectTitle: "site", status: .running, model: "claude-opus-5-5", updatedAt: Date(), runtimeMode: .auto, lastRunID: "demo-tidy-run", activeRunID: "demo-tidy-run"),
            AgentThread(id: "demo-research", title: "Compare pixel fonts", projectTitle: nil, status: .running, model: "gpt-6.1-sol", updatedAt: Date(), runtimeMode: .auto, lastRunID: "demo-research-run", activeRunID: "demo-research-run"),
            AgentThread(id: "demo-login", title: "Clawde: Fix login", projectTitle: nil, status: .idle, model: "claude-opus-5-5", updatedAt: Date(), runtimeMode: .auto),
            AgentThread(id: "demo-icon", title: "Clawde: New icon", projectTitle: nil, status: .idle, model: "claude-opus-5-5", updatedAt: Date(), runtimeMode: .auto),
        ]
        threads[1].folders = [Demo.home]
        threads[1].lastWordsFromYouAt = Date()
        said["demo-research"] = [Exchange(id: "demo-research-ask", asker: .you, askedAt: Date(), ask: "Compare pixel fonts for the headings.")]
    }

    func connect() async throws {
        if connectFails { throw DemoError(errorDescription: CatWords.cantReachT3Yet) }
    }

    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let id = nextID()
        print("[demo] started \(id) with \(prompt.attachments.count) attachments: \(Self.oneLine(prompt.text))")
        print("[demo] \(id) runs in \(prompt.runtimeMode.rawValue)")
        if prompt.text.contains(Prompts.ownWindowNote) { print("[demo] told \(id) the marked spot is on The Kitty Litter's own window") }
        if prompt.text.contains("<ask>") {
            let reply: String
            if prompt.text.contains("What it would do on a yes:") {
                reply = "I'd allow it. It sends one email to the address you gave, and nothing else, though an email can't be taken back."
            } else if prompt.text.contains("tidies the docs") {
                reply = "\(Prompts.askMarker) Merge pull request #12 in the site's repo, which tidies the docs.\n\(Prompts.recommendMarker) I'd allow it. Its tests pass, and a merge can be undone."
            } else if prompt.text.contains("Options:\n") {
                reply = "Canary first limits blast radius while letting you watch live logs; waiting until Monday avoids an evening deploy. None of the options touches settings or widens access."
            } else if prompt.text.contains("Idea: ") {
                reply = "Worth doing when you have a spare minute. It stays inside the project folder, is easy to revert, and leaves settings untouched."
            } else {
                reply = "NONE"
            }
            return AsyncThrowingStream { continuation in
                continuation.yield(.started(threadID: id))
                continuation.yield(.finished(fullText: reply))
                continuation.finish()
            }
        }
        if prompt.text.contains("<request>") {
            let review = prompt.text.contains("settings.local.json")
                ? "I'd allow it if you're testing on the simulator. It lets agents in that one worktree drive it without asking, and leaves the screen block alone."
                : "I'd allow it. Claude Code can't read the file with that comma, so fixing it brings back the one command it lets out, and the install can run again."
            return AsyncThrowingStream { continuation in
                continuation.yield(.started(threadID: id))
                continuation.yield(.finished(fullText: review))
                continuation.finish()
            }
        }
        if prompt.text.contains("<report>") {
            let reply = sortedReplies.first { prompt.text.contains("Task: \($0.key)") }?.value ?? ""
            return AsyncThrowingStream { continuation in
                continuation.yield(.started(threadID: id))
                continuation.yield(.finished(fullText: reply))
                continuation.finish()
            }
        }
        if prompt.text.contains("started from the user's desktop cat") {
            return frontierTurn(threadID: id, prompt: prompt)
        }
        return quickTurn(threadID: id, prompt: prompt)
    }

    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        print("[demo] carried on in \(threadID) with \(prompt.attachments.count) attachments: \(Self.oneLine(prompt.text))")
        return quickTurn(threadID: threadID, prompt: prompt)
    }

    func deliver(threadID: String, text: String) async throws {
        if connectFails { throw DemoError(errorDescription: CatWords.cantReachT3Yet) }
        print("[demo] delivered to \(threadID): \(Self.oneLine(text))")
    }

    func forward(threadID: String, text: String, attachments: [AgentAttachment], behavior: FollowUpBehavior) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        if connectFails {
            return AsyncThrowingStream { $0.finish(throwing: DemoError(errorDescription: CatWords.cantReachT3Yet)) }
        }
        print("[demo] forwarded to \(threadID) with \(attachments.count) attachments, to \(behavior.rawValue): \(Self.oneLine(text))")
        let run = UUID().uuidString
        let asked = Exchange(id: UUID().uuidString, asker: .you, askedAt: Date(), ask: Prompts.ownWords(in: text), files: Prompts.droppedNames(in: text).map { ExchangeFile(name: $0) }, opensRun: run)
        lock.withLock {
            said[threadID, default: DemoChannels.transcripts[threadID] ?? DemoBusy.transcripts[threadID] ?? []].append(asked)
            moved[threadID] = Date()
            opened[threadID] = run
        }
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            threads[index].status = .running
            threads[index].updatedAt = Date()
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(.started(threadID: threadID))
            continuation.finish()
        }
    }

    func watchThreads() -> AsyncStream<[AgentThread]> {
        AsyncStream { continuation in
            let id = UUID()
            lock.lock()
            watchers[id] = continuation
            let now = threads
            lock.unlock()
            continuation.yield(now)
        }
    }

    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws {
        print("[demo] \(decision.rawValue): \(request.summary)")
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == request.threadID }) else { return }
            threads[index].pendingApprovals.removeAll { $0.id == request.id }
        }
    }

    func answer(_ question: AgentQuestion, with answers: [[String]]) async throws {
        print("[demo] answered: \(answers.map { $0.joined(separator: ", ") }.joined(separator: " | "))")
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == question.threadID }) else { return }
            threads[index].pendingQuestion = nil
            threads[index].status = .running
        }
    }

    func projectID(atPath path: String) async -> String? {
        while stuck { try? await Task.sleep(nanoseconds: 100_000_000) }
        return "demo-project"
    }

    func archive(threadID: String) async throws {
        print("[demo] archived \(threadID)")
    }

    func settle(threadID: String) async throws {
        print("[demo] settled \(threadID)")
    }

    func stopRun(threadID: String, runID: String) async throws -> Bool {
        if connectFails { throw DemoError(errorDescription: CatWords.cantReachT3Yet) }
        print("[demo] stopped \(threadID) (\(runID))")
        let now = Date()
        var found = false
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            found = true
            threads[index].status = .interrupted
            threads[index].turnEnded = false
            threads[index].activeRunID = nil
            threads[index].lastRunID = runID
            threads[index].lastRunEndedAt = now
            threads[index].updatedAt = now
        }
        return found
    }

    func continueRun(threadID: String, after run: String?, text: String) async throws -> Bool {
        if connectFails { throw DemoError(errorDescription: CatWords.cantReachT3Yet) }
        print("[demo] carried on \(threadID) after \(run ?? "latest"): \(Self.oneLine(text))")
        let now = Date()
        let nextRun = "demo-run-\(UUID().uuidString.prefix(8))"
        var found = false
        lock.withLock {
            if var exchanges = said[threadID], let last = exchanges.indices.last {
                exchanges[last].failure = nil
                said[threadID] = exchanges
            }
            moved[threadID] = now
        }
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            found = true
            threads[index].status = .running
            threads[index].turnEnded = false
            threads[index].activeRunID = nextRun
            threads[index].lastRunID = nextRun
            threads[index].lastRunStartedAt = now
            threads[index].updatedAt = now
        }
        return found
    }

    func report(threadID: String, run: String?) async throws -> String? {
        try? await Task.sleep(nanoseconds: 800_000_000)
        if let report = lock.withLock({ reports[threadID] }) { return report }
        return """
        Moved the pricing page to the new grid and fixed the checkout button on small screens. \
        It's in a pull request, and the tests pass. It needs your review before it can go out.
        """
    }

    func endedRuns(of thread: AgentThread) async throws -> [EndedRun] {
        guard thread.status == .completed || thread.turnEnded, let run = thread.lastRunID else { return [] }
        return [EndedRun(id: run, report: try await report(threadID: thread.id, run: run), endedAt: thread.lastRunEndedAt)]
    }

    func allThreads() async -> [AgentThread]? {
        if connectFails { return nil }
        return lock.withLock {
            threads + DemoChannels.threads.map { thread in
                var thread = thread
                thread.updatedAt = moved[thread.id] ?? thread.updatedAt
                return thread
            }
        }
    }

    func scheduledTasks() async -> [ScheduledTask]? { lock.withLock { schedules } }

    func setScheduledTaskEnabled(id: String, enabled: Bool, on machine: Machine) async throws -> ScheduledTask {
        if connectFails { throw DemoError(errorDescription: CatWords.cantReachT3Yet) }
        return try lock.withLock {
            guard let index = schedules.firstIndex(where: { $0.id == id && $0.machine == machine }) else {
                throw DemoError(errorDescription: CatWords.routineActionFailed)
            }
            schedules[index].enabled = enabled
            schedules[index].nextRunAt = enabled ? Date().addingTimeInterval(3_600) : nil
            print("[demo] routine \(enabled ? "resumed" : "paused") \(id) on \(machine.rawValue)")
            return schedules[index]
        }
    }

    func runScheduledTaskNow(id: String, on machine: Machine) async throws -> ScheduledTask {
        if connectFails { throw DemoError(errorDescription: CatWords.cantReachT3Yet) }
        return try lock.withLock {
            guard let index = schedules.firstIndex(where: { $0.id == id && $0.machine == machine }) else {
                throw DemoError(errorDescription: CatWords.routineActionFailed)
            }
            schedules[index].lastRunAt = Date()
            schedules[index].lastRunStatus = .running
            print("[demo] routine ran \(id) on \(machine.rawValue)")
            return schedules[index]
        }
    }

    func origin(of threadID: String) async -> ThreadOrigin? {
        guard let thread = await allThreads()?.first(where: { $0.id == threadID }) else { return nil }
        let askedBy = ["demo-steve-from-clawde": "demo-clawde-main", "demo-clawde-from-steve": "demo-steve-fonts", "demo-steve-from-pepper": "demo-pepper-plans"]
        return ThreadOrigin(title: thread.title, projectPath: thread.projectPath, startedBy: askedBy[threadID].map(ThreadOrigin.Starter.thread) ?? .person)
    }

    func picture(attachmentID: String) async -> Data? {
        attachmentID == DemoChannels.sentPicture ? Demo.samplePicture() : nil
    }

    func picture(threadID: String, attachmentID: String) async -> Data? {
        await picture(attachmentID: attachmentID)
    }

    func picture(threadID: String, path: String) async -> Data? {
        (threadID, path) == DemoChannels.folderPicture ? Demo.samplePicture() : nil
    }

    func attachment(threadID: String, id: String, maxBytes: Int) async -> DownloadedAttachment? {
        let item: DownloadedAttachment?
        switch id {
        case DemoChannels.sentJSON:
            let json = """
            {"theme":"Opal Horizon","headingFont":"Silkscreen","bodyFont":"SF Pro","sizes":{"display":24,"body":14,"caption":11},"contrastChecked":true}
            """
            item = DownloadedAttachment(id: id, mimeType: "application/json", data: Data(json.utf8))
        case DemoChannels.sentPicture:
            item = Demo.samplePicture().map { DownloadedAttachment(id: id, mimeType: "image/png", data: $0) }
        default:
            item = nil
        }
        guard let item, item.data.count <= maxBytes else { return nil }
        return item
    }

    func workspaceFile(threadID: String, path: String) async -> WorkspaceFileData? {
        guard threadID == "demo-steve-fonts", let ref = WorkspaceFile.validate(path) else { return nil }
        switch ref.path {
        case "outputs/font-spec.pdf":
            let pdfData = Demo.samplePDF().flatMap { try? Data(contentsOf: $0) }
                ?? Data("%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\n%%EOF\n".utf8)
            return WorkspaceFileData(ref: ref, data: pdfData)
        case "outputs/metrics.csv":
            let csv = """
            Font,Size (pt),Line Height,Weight,Best For
            Silkscreen,12,16,Regular / Bold,"Headings, badges"
            Press Start 2P,10,16,Regular,"Short display titles"
            SF Pro Text,14,20,Regular / Medium,"Body paragraphs"
            SF Mono,13,18,Regular,"Code, JSON, tables"
            """
            return WorkspaceFileData(ref: ref, data: Data(csv.utf8))
        case "outputs/notes.md":
            let md = """
            # Heading Font Specimen

            **Silkscreen** stays crisp at `12pt` on both Retina and 1x displays.

            - Bold cut holds its stroke width at small sizes
            - Narrower character advance than *Press Start 2P*
            - Pairs cleanly with **SF Pro** body text
            """
            return WorkspaceFileData(ref: ref, data: Data(md.utf8))
        default:
            return nil
        }
    }

    func exchanges(threadID: String) async -> [Exchange]? {
        lock.withLock { said[threadID] } ?? DemoChannels.transcripts[threadID] ?? DemoBusy.transcripts[threadID] ?? []
    }

    func transcript(threadID: String) async -> ThreadTranscript? {
        guard let exchanges = await exchanges(threadID: threadID) else { return nil }
        return ThreadTranscript(exchanges: exchanges, runs: lock.withLock { runs[threadID] } ?? DemoBusy.runs[threadID] ?? [])
    }

    func take(_ step: RunWork.Kind?, in threadID: String) {
        lock.withLock {
            guard var run = runs[threadID]?.last else { return }
            let now = Date()
            run.movedAt = step == nil ? now.addingTimeInterval(-RunWork.quietAfter - 60) : now
            run.latest = RunWork.Latest(kind: step ?? run.latest?.kind ?? .command, since: step == nil ? run.movedAt : now, endedAt: step == nil ? run.movedAt : nil)
            runs[threadID] = [run]
        }
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            threads[index].updatedAt = Date()
        }
    }

    func threads(matching words: String) async -> [String]? {
        if connectFails { return nil }
        try? await Task.sleep(for: .seconds(1))
        let words = words.lowercased().split(whereSeparator: \.isWhitespace)
        var found: [String] = []
        for thread in await allThreads() ?? [] {
            let said = (await exchanges(threadID: thread.id) ?? []).flatMap { [$0.ask, $0.reply].compactMap { $0?.lowercased() } }
            if said.contains(where: { text in words.allSatisfy { text.contains($0) } }) { found.append(thread.id) }
        }
        return found
    }

    func makeBusy() {
        update { threads in
            guard !threads.contains(where: { $0.id == DemoBusy.longThread }) else { return }
            threads += DemoBusy.threads
        }
    }

    func askQuestion(threadID: String) {
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            threads[index].status = .waitingForAnswer
            threads[index].pendingQuestion = AgentQuestion(
                id: "demo-question-\(threadID)",
                threadID: threadID,
                threadTitle: threads[index].title,
                text: "Which pixel font should the headings use?",
                options: ["Silkscreen (Recommended)", "Press Start 2P", "Keep the system font"],
                moreCount: 1,
                form: AnswerForm(parts: [
                    AnswerForm.Part(
                        key: "font",
                        text: "Which pixel font should the headings use?",
                        options: ["Silkscreen (Recommended)", "Press Start 2P", "Keep the system font"],
                        values: ["Silkscreen", "Press Start 2P", "Keep the system font"],
                        takesOwnWords: true
                    ),
                    AnswerForm.Part(
                        key: "pages",
                        text: "Which pages should get it?",
                        options: ["Home", "Pricing", "Blog"],
                        values: ["home", "pricing", "blog"],
                        takesOwnWords: true,
                        picksSeveral: true
                    ),
                ])
            )
        }
    }

    func environmentID() async -> String? {
        connectFails ? nil : "demo-environment"
    }

    func open(threadID: String) async throws {
        if connectFails { throw T3Error.noEnvironment }
        print("[demo] would open \(threadID) in T3")
        DispatchQueue.main.async { self.onOpen?(threadID) }
    }

    func requestApproval(threadID: String = "demo-tidy", kind: ApprovalKind = .command, summary: String = "npm run build && npm test") {
        let id = nextID()
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            threads[index].pendingApprovals.append(ApprovalRequest(
                id: id,
                threadID: threadID,
                threadTitle: threads[index].title,
                kind: kind,
                summary: summary,
                createdAt: Date()
            ))
        }
    }

    func finish(threadID: String, status: AgentStatus = .completed, waiting: Bool = false) {
        update { threads in
            guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            if threads[index].turnEnded {
                threads[index].status = status
                threads[index].turnEnded = false
                threads[index].updatedAt = Date()
                return
            }
            Self.end(&threads[index], status: waiting ? .running : status, run: opened.removeValue(forKey: threadID))
            threads[index].turnEnded = waiting
        }
    }

    func report(_ request: String) {
        let kind = request.split(separator: " ").first.map(String.init) ?? ""
        let waiting = request.hasSuffix(" waiting")
        let replies = [
            "decision": ("demo-login", "Clawde: Fix login", "\(Prompts.decisionMarker) Ship the login fix? Tests pass, and it only touches the sign-in page."),
            "shipped": ("demo-icon", "Clawde: New icon", "\(Prompts.shippedMarker) The new icon is live and healthy."),
            "shipped-note": ("demo-icon", "Clawde: New icon", "\(Prompts.noteMarker) The new icon was too dark, so the old one is back until Monday."),
            "shipped-again": ("demo-icon", "Clawde: New icon", "\(Prompts.shippedMarker) A lighter new icon is live."),
            "note": ("demo-login", "Clawde: Fix login", "\(Prompts.noteMarker) The risk is low, since nothing else uses that page."),
            "long": ("demo-login", "Clawde: Fix login", "\(Prompts.decisionMarker) \(String(repeating: "Should the sign-in page keep its old layout for now? ", count: 12))"),
            "scheduled": ("demo-morning", "Clawde: Morning check", "\(Prompts.decisionMarker) Merge the package updates? The tests pass with both."),
            "yours": ("demo-research", "Compare pixel fonts", "\(Prompts.decisionMarker) Use the round font, the square one, or one for each kind of heading?"),
            "asks": ("demo-budget", "Pepper: Tidy the budget", "\(Prompts.shippedMarker) The budget page is tidied and merged.\n\(Prompts.decisionMarker) Sign in to the bank again, since it logged me out."),
        ]
        let asks = [
            "change": ("demo-settings", "Clawde: Fix the install", "\(Prompts.noteMarker) The install's fixed, apart from two settings it can't change itself.", Demo.changeReport),
            "again": ("demo-settings", "Clawde: Fix the install", "\(Prompts.noteMarker) It asks again for the comma, and to run the tests.", Demo.againReport),
            "withdraw": ("demo-settings", "Clawde: Fix the install", "\(Prompts.noteMarker) It found another way, so it took back its request.", Demo.withdrawReport),
            "ask": ("demo-invite", "Clawde: Invite the tester", "\(Prompts.noteMarker) The tester's invite is written.", Demo.askReport),
            "choice": ("demo-rollout", "Clawde: Roll out billing fix", "\(Prompts.noteMarker) Ready to roll out the billing fix once you pick an option.", Demo.choiceReport),
            "unreadable": ("demo-release", "Clawde: Plan the release", "\(Prompts.noteMarker) The release is planned, and it asked how to roll it out.", Demo.unreadableReport),
            "ideas": ("demo-ideas", "Clawde: Weekly system check", "\(Prompts.noteMarker) Spotted four small cleanups during the weekly check.", Demo.ideasReport),
            "plain": ("demo-docs", "Steve Pawsniak: Tidy the docs", "\(Prompts.decisionMarker) Merge pull request #12, which tidies the docs? Its tests pass.", "The docs are tidied in pull request #12, and its tests pass. Should I merge it?"),
            "mac": ("demo-notes", "Steve Pawsniak: Draft the notes", "\(Prompts.noteMarker) The notes are drafted, and it needs the Mac to move them.", Demo.needsMacReport),
        ]
        if let (threadID, _, _, report) = asks[kind] {
            lock.withLock { reports[threadID] = report }
        }
        guard let (threadID, title, reply) = asks[kind].map({ ($0.0, $0.1, $0.2) }) ?? replies[kind] else { return }
        sortedReplies[title] = reply
        if kind == "choice" {
            lock.withLock {
                guard said[threadID] == nil else { return }
                said[threadID] = [Exchange(id: "demo-rollout-ask", asker: .you, askedAt: Date(), ask: "Prepare the billing fix rollout.", reply: "Ready to roll out once you pick an option.", repliedAt: Date())]
            }
        }
        if kind == "mac" {
            lock.withLock {
                guard said[threadID] == nil else { return }
                said[threadID] = [Exchange(id: "demo-notes-ask", asker: .schedule, askedAt: Date(), ask: "Draft the notes", reply: "The notes are drafted.", repliedAt: Date())]
            }
        }
        update { threads in
            guard !threads.contains(where: { $0.id == threadID }) else { return }
            threads.append(AgentThread(id: threadID, title: title, projectTitle: nil, status: .running, model: "claude-opus-5-5", updatedAt: Date(), runtimeMode: .auto))
            guard kind == "mac" else { return }
            threads[threads.count - 1].projectPath = "/demo/steve"
            threads[threads.count - 1].machine = .server
        }
        finish(threadID: threadID, waiting: waiting)
    }

    func stopEverything() {
        update { threads in
            for index in threads.indices where threads[index].status.isActive {
                Self.end(&threads[index], status: .completed)
            }
        }
    }

    private static func end(_ thread: inout AgentThread, status: AgentStatus, run: String? = nil) {
        thread.status = status
        thread.updatedAt = Date()
        thread.lastRunID = run ?? UUID().uuidString
        thread.lastRunEndedAt = thread.updatedAt
        thread.pendingQuestion = nil
    }

    private static func oneLine(_ text: String) -> String {
        String(text.split(whereSeparator: \.isNewline).joined(separator: " / ").prefix(90))
    }

    private func nextID() -> String {
        lock.lock()
        defer { lock.unlock() }
        counter += 1
        return "demo-\(counter)"
    }

    private func update(_ change: (inout [AgentThread]) -> Void) {
        lock.lock()
        change(&threads)
        let now = threads
        let targets = Array(watchers.values)
        lock.unlock()
        targets.forEach { $0.yield(now) }
    }

    private func quickTurn(threadID: String, prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        let question = prompt.text.components(separatedBy: "Their question: ").last ?? ""
        let reply = Self.reply(to: question)
        return AsyncThrowingStream { continuation in
            Task {
                if self.connectFails {
                    continuation.finish(throwing: DemoError(errorDescription: CatWords.cantReachT3Yet))
                    return
                }
                continuation.yield(.started(threadID: threadID))
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                var sent = ""
                for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
                    let piece = sent.isEmpty ? String(word) : " \(word)"
                    sent += piece
                    continuation.yield(.text(delta: piece))
                    try? await Task.sleep(nanoseconds: 35_000_000)
                }
                continuation.yield(.finished(fullText: sent))
                continuation.finish()
            }
        }
    }

    private func frontierTurn(threadID: String, prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> {
        update { threads in
            threads.insert(AgentThread(
                id: threadID,
                title: prompt.title ?? "Something for Opus",
                projectTitle: nil,
                status: .running,
                model: prompt.model.model,
                updatedAt: Date(),
                runtimeMode: .auto
            ), at: 0)
        }
        let asked = Exchange(id: "\(threadID)-1", asker: .you, askedAt: Date(), ask: Prompts.dispatched(in: prompt.text))
        lock.withLock { said[threadID] = [asked] }
        return AsyncThrowingStream { continuation in
            Task {
                continuation.yield(.started(threadID: threadID))
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                self.lock.withLock {
                    self.said[threadID]?[0].reply = "Done."
                    self.said[threadID]?[0].repliedAt = Date()
                }
                self.finish(threadID: threadID)
                continuation.yield(.finished(fullText: "Done."))
                continuation.finish()
            }
        }
    }

    private static func reply(to question: String) -> String {
        let lower = question.lowercased()
        if lower.contains("follow") || lower.contains("what you") { return "\(Prompts.routeMarker) 1" }
        if lower.contains("interview") || lower.contains("resume") { return "\(Prompts.kittenMarker) 1" }
        if lower.contains("budget") { return "\(Prompts.kittenMarker) 2" }
        if lower.contains("tighten") { return "\(Prompts.rewriteMarker) The new pricing page is live, with three plans to pick from." }
        if lower.contains("clawde") { return "\(Prompts.kittenMarker) 3" }
        if lower.hasPrefix("summarize") {
            return "It's a one-page syllabus for Intro to Statistics. Week 1 covers describing data, week 2 is probability, and the final is on December 12."
        }
        if lower.contains("where") {
            if lower.contains("logo") { return "It's at the top left.\n\(Prompts.pointMarker) 9" }
            if lower.contains("share") { return "It's in Safari's toolbar, top right.\n\(Prompts.pointMarker) 4" }
            return "It's the Start free trial button, on the right under the Pro plan.\n\(Prompts.pointMarker) 2"
        }
        if ["fix", "change", "refactor", "build", "rewrite"].contains(where: lower.contains) {
            return "\(Prompts.handoffMarker) Fix the Buy button on the pricing page so it opens checkout."
        }
        if lower.contains("long") {
            return (1...14).map { _ in
                "The pricing page has three plans, and the middle one is highlighted because it's the one they'd like you to pick."
            }.joined(separator: " ")
        }
        if lower.contains("hello") || lower.contains("hi ") {
            return "Hi. I'm a cat. What's up?"
        }
        return "That's the pricing page in Safari. The Pro plan is $12 a month, billed yearly, and the button on the right starts a free trial."
    }
}

final class DemoFacts {
    var found = HealthFacts()
    var kittensCheck = DemoFacts.kittensCheck(hoursAgo: 1, misses: "{}")

    static func kittensCheck(hoursAgo: Double, misses: String) -> Data {
        let checkedAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 3600))
        return Data(#"{"checkedAt": "\#(checkedAt)", "misses": \#(misses)}"#.utf8)
    }
}

final class DemoContext: ScreenContextProviding, @unchecked Sendable {
    var isPrivate = false
    var fails = false
    var regionCancelled = false

    func snapshot(_ options: CaptureOptions) async throws -> ScreenSnapshot {
        print("[demo] looked at the screen")
        try await Task.sleep(nanoseconds: 80_000_000)
        if fails { return ScreenSnapshot(appName: "Safari", bundleID: "com.apple.Safari", windowTitle: "Pricing") }
        if isPrivate {
            return ScreenSnapshot(isPrivate: true)
        }
        let screen = await MainActor.run { NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900) }
        return ScreenSnapshot(
            appName: "Safari",
            bundleID: "com.apple.Safari",
            windowTitle: "Pricing",
            url: URL(string: "https://example.com/pricing"),
            pageText: "Pro plan, $12 a month.",
            screenshotJPEG: Self.fakeJPEG,
            focusRegion: options.focusRegion,
            screenshotArea: screen,
            elements: options.includeElements ? Self.elements(on: screen) : []
        )
    }

    static func elements(on screen: CGRect) -> [ScreenElement] {
        func at(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: screen.minX + screen.width * x, y: screen.maxY - screen.height * y - height, width: width, height: height)
        }
        return [
            ScreenElement(role: "heading", label: "Pricing", frame: at(0.2, 0.18, 160, 40)),
            ScreenElement(role: "button", label: "Start free trial", frame: at(0.62, 0.55, 180, 44)),
            ScreenElement(role: "text", label: "Pro plan, $12 a month", frame: at(0.6, 0.45, 220, 24)),
            ScreenElement(role: "button", label: "Share", frame: at(0.9, 0.035, 28, 28)),
        ]
    }

    func pickRegion() async -> CGRect? {
        try? await Task.sleep(nanoseconds: 300_000_000)
        if regionCancelled { return nil }
        let frame = await MainActor.run { NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900) }
        return CGRect(x: frame.midX - 160, y: frame.midY - 80, width: 320, height: 160)
    }

    func saveScreenshot(of snapshot: ScreenSnapshot) throws -> String? {
        snapshot.screenshotJPEG == nil ? nil : "/tmp/shades-demo-screenshot.jpg"
    }

    private static let fakeJPEG: Data = {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        return rep.representation(using: .jpeg, properties: [:]) ?? Data()
    }()
}

final class DemoVoice: VoiceEngine {
    let partials: AsyncStream<String>
    let levels: AsyncStream<Float>
    private let partialsContinuation: AsyncStream<String>.Continuation
    private let levelsContinuation: AsyncStream<Float>.Continuation
    private var feed: Task<Void, Never>?
    private let words = ["what's", "this", "button", "for"]
    private var startedAt = Date()
    var downloading = false
    var denied = false

    init() {
        (partials, partialsContinuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
        (levels, levelsContinuation) = AsyncStream.makeStream(of: Float.self, bufferingPolicy: .bufferingNewest(1))
    }

    func prepare() async throws {}
    func setVocabulary(_ words: [String]) {}

    func begin() throws {
        if downloading { throw DemoError(errorDescription: "Still fetching my ears. Try again in a minute.") }
        if denied { throw DemoError(errorDescription: CatWords.needsMicrophone) }
        startedAt = Date()
        let words = self.words
        let partialsContinuation = self.partialsContinuation
        let levelsContinuation = self.levelsContinuation
        feed = Task {
            var heard: [String] = []
            for tick in 0..<400 where !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                levelsContinuation.yield(Float(abs(sin(Double(tick) / 3))))
                if tick % 8 == 7, heard.count < words.count {
                    heard.append(words[heard.count])
                    partialsContinuation.yield(heard.joined(separator: " "))
                }
            }
        }
    }

    func end() async throws -> Transcript {
        stop()
        return Transcript(raw: "what's this button for", cleaned: "What's this button for?", audioSeconds: Date().timeIntervalSince(startedAt), latencySeconds: 0.02)
    }

    func cancel() {
        stop()
    }

    private func stop() {
        feed?.cancel()
    }
}

final class DemoInserter: TextInserting {
    var onInsert: ((String) -> Void)?
    var selection: String?

    func insert(_ text: String) async throws {
        print("[demo] would type: \(text)")
        onInsert?(text)
    }

    func replaceSelection(_ original: String, in bundleID: String?, with text: String) async -> Bool {
        guard original == selection else {
            print("[demo] the selection moved, so nothing was replaced")
            return false
        }
        print("[demo] would replace the selection with: \(text)")
        selection = nil
        return true
    }
}

final class DemoKeys: KeyHoldMonitoring {
    var onPress: ((HoldKey) -> Void)?
    var onRelease: ((HoldKey) -> Void)?
    var onCancel: ((HoldKey) -> Void)?
    func start(keys: [HoldKey]) throws {}
    func stop() {}
}

enum Demo {
    struct Parts {
        var dependencies: AppDependencies
        var backend: DemoBackend
        var context: DemoContext
        var voice: DemoVoice
        var inserter: DemoInserter
        var keys: DemoKeys
        var facts: DemoFacts
    }

    static func samplePicture() -> Data? {
        let image = NSImage(size: NSSize(width: 800, height: 500), flipped: false) { rect in
            NSColor(srgbRed: 0.18, green: 0.44, blue: 0.37, alpha: 1).setFill()
            rect.fill()
            NSColor(srgbRed: 0.96, green: 0.94, blue: 0.9, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 80, y: 150, width: 640, height: 200), xRadius: 24, yRadius: 24).fill()
            NSColor(white: 0.15, alpha: 1).setFill()
            for row in 0..<3 {
                for key in 0..<10 {
                    NSBezierPath(roundedRect: NSRect(x: 110 + key * 60, y: 180 + row * 55, width: 48, height: 42), xRadius: 6, yRadius: 6).fill()
                }
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    static func samplePictureFile() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("keyboard.png")
        guard let data = samplePicture(), (try? data.write(to: url)) != nil else { return nil }
        return url
    }

    static func samplePDF() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("syllabus.pdf")
        var page = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let pdf = CGContext(url as CFURL, mediaBox: &page, nil) else { return nil }
        let text = NSAttributedString(
            string: "Intro to Statistics\nWeek 1: Describing data\nWeek 2: Probability\nFinal exam: December 12",
            attributes: [.font: NSFont.systemFont(ofSize: 18)]
        )
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(text), CFRange(), CGPath(rect: page.insetBy(dx: 72, dy: 72), transform: nil), nil
        )
        pdf.beginPDFPage(nil)
        CTFrameDraw(frame, pdf)
        pdf.endPDFPage()
        pdf.closePDF()
        return url
    }

    static let phone = P256.KeyAgreement.PrivateKey()
    static let phoneAuth = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
    static var phoneSubscription: WebPush.Subscription {
        WebPush.Subscription(endpoint: "https://web.push.apple.com/demo-phone", p256dh: WebPush.string(phone.publicKey.x963Representation), auth: WebPush.string(phoneAuth))
    }

    static let kittens = [
        Kitten(name: "Steve Pawsniak", role: "Professional", covers: "Their career, resume and interviews.", folder: "/demo/steve", runsOn: .server),
        Kitten(name: "Pepper", role: "Finance", covers: "Their money.", folder: "/demo/pepper", color: Opal.kittens[4], seesScreen: false),
        Kitten(name: "Clawde", role: "The system", covers: "The Kitty Litter and the other kittens.", folder: "/demo/clawde", color: Opal.kittens[3], seesScreen: false, usesInbox: true),
        Kitten(name: "Cali", role: "Scheduling", covers: "Their time.", folder: "/demo/cali", planned: true, color: Opal.kittens[1]),
        Kitten(name: "Furbit", role: "Health", covers: "Their health.", folder: "/demo/furbit", planned: true, color: Opal.kittens[7]),
    ]

    static let home: String = {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shades-demo-home", isDirectory: true)
        try? FileManager.default.removeItem(at: home)
        let worktree = home.appendingPathComponent(".t3/worktrees/app/t3-demo/.claude")
        try? FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("shades/.claude"), withIntermediateDirectories: true)
        let settings = "{\n  \"permissions\": {\n    \"allow\": [\n      \"Bash(swift build)\",\n    ]\n  }\n}\n"
        try? Data(settings.utf8).write(to: home.appendingPathComponent("shades/.claude/settings.json"))
        return home.path
    }()

    static var askReport: String {
        let json = (try? JSONSerialization.data(withJSONObject: ["ask": "Email the invite to tester@example.com.", "why": "They asked to try the app this week."], options: [.prettyPrinted, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "The tester's invite is written.\n\n```\(ChangeRequests.fence)\n\(json)\n```"
    }

    static var choiceReport: String {
        let payload: [String: Any] = [
            "choose": "How should we roll out the billing fix?",
            "options": [
                ["label": "Deploy tonight", "does": "Merge and ship the fix during the quiet window."],
                ["label": "Wait until Monday", "does": "Hold the merge until Monday morning so you can watch logs."],
                ["label": "Canary first", "does": "Ship to 10% of traffic for 24 hours before full rollout."],
            ],
            "why": "The fix touches checkout retries.",
        ]
        let json = (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "Ready to roll out once you pick an option.\n\n```\(ChangeRequests.fence)\n\(json)\n```"
    }

    static var unreadableReport: String {
        let payload: [String: Any] = [
            "choose": "How should the release go out?",
            "options": [
                ["label": "Tonight", "does": String(repeating: "Ship it during the quiet window and watch the error rate. ", count: 6)],
                ["label": "Monday", "does": "Hold it until Monday morning."],
            ],
            "why": "It changes how checkout retries.",
        ]
        let json = (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "The release is planned.\n\n```\(ChangeRequests.fence)\n\(json)\n```"
    }

    static var ideasReport: String {
        let items: [[String: Any]] = [
            ["idea": "Cache kitten icons across Activity refreshes", "why": "Avoids re-rendering unchanged icons when a run updates.", "size": "Small (~20 min)"],
            ["idea": "Prune completed demo artifacts on startup", "why": "Keeps temporary preview folders from piling up.", "size": "Small (~15 min)"],
            ["idea": "Show retry count on stalled PR checks", "why": "Makes flaky CI runs easier to spot at a glance.", "size": "Medium (~1 hr): half for the retry count, half for its tests and the docs page"],
            ["idea": "Add keyboard shortcut to jump to Ideas", "why": "Lets you scan weekly ideas without scrolling Activity.", "size": "Small (~25 min)"],
        ]
        let blocks = items.map { payload in
            let json = (try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return "```\(ChangeRequests.fence)\n\(json)\n```"
        }.joined(separator: "\n\n")
        return "Spotted four small cleanups during the weekly check.\n\n\(blocks)"
    }

    static var needsMacReport: String {
        "The notes are drafted. Moving them into your notes app takes your Mac.\n\n\(block(["needs": "mac", "why": "The notes app is only there."]))"
    }

    static var changeReport: String {
        """
        The install's fixed, apart from two settings my sandbox won't let me change.

        \(block(["file": "~/shades/.claude/settings.json", "replace": "\"Bash(swift build)\",\n", "with": "\"Bash(swift build)\"\n", "why": "The trailing comma makes the install stop."]))

        \(block(["file": "~/.t3/worktrees/app/t3-demo/.claude/settings.local.json", "create": "{\n  \"permissions\": {\n    \"allow\": [\"mcp__t3-code__device_open\", \"mcp__t3-code__device_screenshot\"]\n  }\n}\n", "why": "So the tester can drive the simulator in its worktree."]))
        """
    }

    static var againReport: String {
        """
        The comma's still there, and the tests need running too.

        \(block(["file": "~/shades/.claude/settings.json", "replace": "\"Bash(swift build)\",\n", "with": "\"Bash(swift build)\"\n", "why": "The trailing comma makes the install stop."]))

        \(block(["file": "~/shades/.claude/settings.json", "replace": "\"Bash(swift build)\",\n    ]", "with": "\"Bash(swift build)\",\n      \"Bash(swift test)\"\n    ]", "why": "So it can run the tests as well."]))
        """
    }

    static var withdrawReport: String {
        "I found another way, so I don't need the settings change any more.\n\n\(block(["withdraw": "~/shades/.claude/settings.json"]))"
    }

    private static func block(_ request: [String: String]) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: request, options: [.prettyPrinted, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return "```\(ChangeRequests.fence)\n\(json)\n```"
    }

    static func make() -> Parts {
        let backend = DemoBackend()
        let context = DemoContext()
        let voice = DemoVoice()
        let inserter = DemoInserter()
        let keys = DemoKeys()
        let facts = DemoFacts()
        let dependencies = AppDependencies(
            backend: backend,
            context: context,
            voice: voice,
            inserter: inserter,
            keys: keys,
            settings: Settings(privateFolders: PrivateFolders([])),
            saveSettings: { _ in print("[demo] settings aren't saved in demo mode") },
            kittens: { Demo.kittens },
            systemFacts: { facts.found },
            home: Demo.home,
            routerFolder: { DemoChannels.routerFolder },
            reportHealth: { findings, lockdown in
                let said = { (finding: HealthFinding) in "\(finding.check): \(finding.problem ?? "")" }
                let problems = findings.filter { !$0.ok && !$0.advice }.map(said)
                let advice = findings.filter { !$0.ok && $0.advice }.map(said)
                print("[demo] health.json would say \(problems.isEmpty ? "ok" : problems.joined(separator: " | "))\(advice.isEmpty ? "" : ", with advice \(advice.joined(separator: " | "))")\(lockdown.map { ", lockdown: \($0)" } ?? "")")
            },
            kittensCheckSummary: { facts.kittensCheck },
            usageLimits: { DemoUsage.read() },
            usageSummary: { DemoUsage.summary($0, home: Demo.home) },
            notify: { print("[demo] notified: \(CatWords.notification($0)), which opens \($0.threadID)") },
            withdrawNotifications: { print("[demo] took back \($0.count) notification\($0.count == 1 ? "" : "s")") },
            servePhone: { "http://127.0.0.1:\($0)" },
            stopServingPhone: { print("[demo] phone page off") },
            sendPush: { request in
                let opened = request.httpBody.flatMap { try? WebPush.decrypt($0, with: Demo.phone, auth: Demo.phoneAuth) }
                print("[demo] pushed to \(request.url?.host ?? "?"): \(opened.map { String(decoding: $0, as: UTF8.self) } ?? "nothing it could open")")
                return 201
            },
            recentFiles: { [Demo.samplePictureFile(), Demo.samplePDF()].compactMap { $0 } },
            webPicture: { url in
                print("[demo] would fetch the picture at \(url.absoluteString)")
                return Demo.samplePicture()
            }
        )
        return Parts(dependencies: dependencies, backend: backend, context: context, voice: voice, inserter: inserter, keys: keys, facts: facts)
    }
}
