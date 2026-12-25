import Foundation
import ShadesCore

enum CatWords {
    enum Doing {
        case agents, seeing, listening, typing, keys
    }

    static let askPlaceholder = "Ask me anything"
    static let listening = "listening"
    static let cantReachT3 = "Can't reach T3 Code"
    static let privateApp = "This app is private, so I didn't look."
    static let needsScreenRecording = "I can't see your screen. Turn on Screen Recording for me in System Settings."
    static let needsMicrophone = "I can't hear you. Turn on the Microphone for me in System Settings."
    static let needsAccessibility = "I couldn't type that here. Turn on Accessibility for me in System Settings."
    static let needsInputMonitoring = "I can't feel your hold keys. Turn on Input Monitoring for me in System Settings."
    static let openSystemSettings = "Open System Settings"
    static let noReply = "Hm, nothing came back. Try again?"
    static let rewriteCopied = "I couldn't swap it in, so it's copied. Paste it where you want it."
    static let didntCatch = "I didn't catch that."
    static let noBoxToTypeIn = "Click into a box first, and I'll type there."
    static let tellMeWhatsWrong = "I can't see this one, so tell me what's wrong."
    static let cantSeeScreen = "I can't see your screen just now, but ask away."
    static let overHere = "Over here."
    static let cantPoint = "I couldn't find it on screen to point at."
    static let changedSince = "That's changed since. Have another look."
    static let cantTellIfItWaits = "I can't tell if that thread is still waiting for this answer, so I sent nothing. Open it to tell it yourself."
    static let approvalFailed = "That answer didn't go through. It's still waiting."
    static let frontDoorNoFolder = "I can't get the folder I answer from ready, so I can't take questions. Choose Check Myself from my menu."
    static func claudeIsOut(until reset: Date) -> String {
        "Claude's out until \(reset.formatted(date: .abbreviated, time: .shortened)), and there's no other fallback model to answer with. You can still message a kitten yourself."
    }
    static func waitsForClaude(_ name: String, until reset: Date, startsThen: Bool) -> String {
        "\(name) only works on Claude, and Claude's out until \(reset.formatted(date: .abbreviated, time: .shortened)). \(startsThen ? "\(name) will start on this then." : "Send it again then.")"
    }
    static let frontDoorNotClaude = "My front door model isn't Claude, so nothing would stop it passing your screen on. Pick a Claude one in my settings."

    static let setUp = "Turn those on in System Settings, then choose Restart from my menu."
    static let globeTip = "To dictate with Fn, set Press 🌐 key to Do Nothing in Keyboard Settings."

    static func fetchingEars(_ fraction: Double) -> String { "Fetching my ears: \(Int(fraction * 100))%" }
    static func shortcutTaken(_ label: String) -> String { "Another app has \(label), so use the menu bar for that one." }

    static func looking(at snapshot: ScreenSnapshot) -> String? {
        if let dropped = snapshot.droppedNames.first { return "Looking at \(dropped)" }
        if snapshot.isViewingAppWindow { return "Looking at \(appName)" }
        guard let app = snapshot.appName else { return nil }
        return "Looking at \(app)"
    }

    static let askAboutDrop = "Ask about it, or just press Return"
    static let summarize = "Summarize this."
    static func moreFiles(_ count: Int) -> String { count == 1 ? "And 1 more file for that." : "And \(count) more files for that." }
    static let cantReadThat = "I couldn't read that file."
    static let answersTakeNoFiles = "An answer to a question can only be words."
    static func remove(_ name: String) -> String { "Remove \(name)" }
    static let attach = "Attach"
    static let attachRecent = "Attach files, photos, or videos"
    static let chooseFiles = "Choose Files\u{2026}"
    static let chooseMedia = "Photos & Videos\u{2026}"
    static let recentSection = "Recent"
    static let noRecentFiles = "No recent files"
    static let dropAFile = "Or drop a file onto the box"
    static let aFile = "a file"
    static let openFile = "Open"
    static let openingFile = "Opening\u{2026}"
    static let couldntOpenFile = "Couldn't open that file."
    static let previewLoading = "Loading preview\u{2026}"
    static let couldntPreviewFile = "Couldn't load that file."
    static let previewUnsupported = "This file can't be previewed here."
    static let previewTruncated = "Showing the start of a large file."
    static let invalidJSONNotice = "Not valid JSON \u{00b7} showing raw text"
    static let largeJSONNotice = "Too large to format \u{00b7} showing raw text"
    static let openExternally = "Open in App"
    static let openInBrowser = "Open in Browser"
    static let openInDefaultApp = "Open in default app"
    static let copy = "Copy"
    static let copied = "Copied"
    static let renderedMode = "Rendered"
    static let prettyMode = "Pretty"
    static let tableMode = "Table"
    static let rawMode = "Raw"
    static func pageOf(_ current: Int, _ total: Int) -> String { "Page \(current) of \(total)" }
    static func attached(_ name: String) -> String { "Attached: \(name)" }
    static func cantTakeFiles(_ name: String) -> String {
        "\(name) can't take files. Put a link or the text in your message instead."
    }

    static let speak = "Speak"
    static let doneSpeaking = "Done speaking"
    static func speakTip(talkKey: HoldKey) -> String {
        talkKey == .off ? "Speak instead of typing" : "Speak instead of typing, or hold \(keyName(talkKey))"
    }

    static func keyName(_ key: HoldKey) -> String {
        switch key {
        case .fn: return "fn"
        case .rightOption: return "Right Option"
        case .rightCommand: return "Right Command"
        case .rightControl: return "Right Control"
        case .off: return "Off"
        }
    }

    static func fixPlaceholder(talkKey: HoldKey) -> String {
        talkKey == .off ? "What's wrong? Or just press Return" : "What's wrong? Say it, or just press Return"
    }

    static func fixCaption(modelName: String) -> String { "\(modelName) will take a look." }
    static func handingOff(modelName: String) -> String { "Passing it to \(modelName)…" }
    static func onIt(modelName: String) -> String { "\(modelName) has this." }
    static let serverOutOfReach = "I can't reach your server, where that thread lives, so this didn't go through. Try again once it's back."
    static let screenStaysOnThisMac = "That thread is on your server, and your screen doesn't go to it, so I sent nothing."
    static let changeIsOnTheServer = "This file is on your server, and I only change files on this Mac."
    static func needsThisMac(_ name: String) -> String { "\(name) needs this Mac for that, so it's carrying on here." }
    static func onThisMacInstead(_ name: String, since reason: ServerNotStarted.Reason) -> String {
        switch reason {
        case .noAnswer: "\(name) has this, on this Mac, since I couldn't reach your server."
        case .tooSlowToSend: "\(name) has this, on this Mac, since what you showed me took too long to send to your server."
        case .refused: "\(name) has this, on this Mac, since your server turned it down."
        }
    }
    static func sentToServerUnheard(_ name: String) -> String { "I sent this to \(name) on your server and didn't hear back, so I didn't start it here too." }
    static func finishedCaption(_ thread: AgentThread, kitten: Kitten? = nil) -> String {
        guard let kitten else { return "Done: \(thread.title)" }
        let prefix = "\(kitten.name):"
        return thread.title.hasPrefix(prefix) ? thread.title : "\(prefix) \(thread.title)"
    }
    static func failedCaption(_ thread: AgentThread) -> String { "Hit a snag: \(thread.title)" }
    static func questionCaption(_ question: AgentQuestion) -> String { "Asking: \(question.threadTitle)" }
    static func notification(_ alert: NeedsYouAlert) -> String {
        "\(alert.who ?? "An agent") \(notificationWhat(alert.kind))"
    }
    static func notificationWhat(_ kind: NeedsYouAlert.Kind) -> String {
        switch kind {
        case .approval: "needs an approval"
        case .question: "has a question"
        case .decision: "needs a decision"
        case .finished: "finished"
        }
    }
    static let kittensTitle = "Kittens"
    static func kittenState(_ state: KittenStatus.State) -> String {
        switch state {
        case .working(let sessions): return sessions == 1 ? "Working" : "Working on \(sessions) things"
        case .needsYou: return "Needs you"
        case .idle: return "Idle"
        case .notSetUp: return "Not set up yet"
        }
    }

    static let pairTitle = "Pair your phone"
    static let pairPicture = "QR code to pair your phone"
    static func pairHow(_ address: String?) -> String {
        let open = address.map { "Scan this with your phone's camera, or open \($0) and type the code." } ?? "Open the page on your phone and type the code."
        return open + " It works once, for the next 10 minutes. Your phone needs Tailscale on, and your Mac awake with me running."
    }
    static let pairItem = "Pair Phone…"
    static let pairCancel = "Cancel"
    static let pairingRanOut = "That pairing code ran out after 10 minutes. Choose \(pairItem) from my menu for a new one."
    static let phonePaired = "Your phone's paired. \(appName) is there now."
    static func phoneProblem(_ error: Error) -> String { "\(appName) on your phone isn't working. \(error.localizedDescription)" }

    static let appName = "The Kitty Litter"
    static let activityTitle = "Activity"
    static let activitySubtitle = "What's waiting on you, and what each kitten is on"
    static let waitingOnYou = "Waiting on you"
    static let nothingNeedsYou = "Nothing needs you."
    static let inProgress = "In progress"
    static let threadsTitle = "Threads"
    static let threadsSubtitle = "Every thread you've written in"
    static let threadsEmpty = "Threads you write in show up here."
    static let routinesTitle = "Routines"
    static let routinesSubtitle = "Scheduled tasks across this Mac and your server"
    static let routinesNote = "System timers such as cron, systemd timers, and git sync aren't T3 tasks and don't appear here. Pausing and resuming an interval routine can shift its next run until it re-aims itself."
    static let routinesEmptyTitle = "No routines yet"
    static let routinesEmptyMessage = "Ask a kitten to set up a scheduled task and it will appear here."
    static let routinesOther = "Other"
    static let routineRunNow = "Run now"
    static let routineMac = "Mac"
    static let routineServer = "server"
    static let routineActionFailed = "Couldn't update that routine."
    static func routineCount(_ count: Int) -> String { count == 1 ? "1 routine" : "\(count) routines" }
    static func allRoutines(_ count: Int) -> String { "All routines (\(count))" }
    static let kittensHeading = "Kittens"
    static let shadesSubtitle = "Ask anything, and I'll answer or route to the right kitten"
    static let shadesSidebarSubtitle = "Routes to the right kitten"
    static let shadesOnPhone = "Ask anything, and I'll answer or route to the right kitten"
    static let shadesEmpty = "Ask Shades anything — it answers quickly or routes to the right kitten."
    static let routing = "Routing…"
    static let routeQueuedNote = "Queued behind current work."
    static let routeFileLeftOutNote = "Your file was left out."
    static let routeOpenThread = "Open thread"
    static let routeOnMacNote = "Saved on your Mac."
    static func routeAction(_ route: ShadesRoute, kittenName: String?) -> String {
        switch route.kind {
        case .routing: return routing
        case .answered: return shades
        case .kitten: return kittenName.map { "Routed to \($0)" } ?? "Routed to a kitten"
        case .directMention: return kittenName.map { "Sent to \($0)" } ?? "Sent to a kitten"
        case .session, .busySession: return kittenName.map { "Forwarded to \($0)" } ?? "Forwarded to thread"
        case .correction: return kittenName.map { "Correction to \($0)" } ?? "Sent correction"
        case .handoff: return "Started work"
        case .lockdown: return kittenName.map { "Locked to \($0)" } ?? "Sent in lockdown"
        case .failed: return "Couldn't route"
        }
    }
    static func routeNote(_ route: ShadesRoute) -> String? {
        let said = [route.fileLeftOut ? routeFileLeftOutNote : nil, route.kind == .busySession ? routeQueuedNote : nil, route.note].compactMap { $0 }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }
    static func handedOff(_ task: String) -> String { "I started on that: \(task)" }
    static let passedOnToSession = "I passed that on to the work it carries on from."
    static let passedOnToBusySession = "I passed that on to the work it carries on from. It'll get to it once it's done with what it's on."
    static let passedOnToKitten = "I passed that to the kitten it's for."
    static let passedOnCorrection = "I passed that correction on."
    static let shades = "Shades"
    static let catLabel = "Ask \(shades)"
    static let catHelp = "A cat in sunglasses. Pressing it takes one look at your screen and opens the Ask box. Its menu has everything else."
    static let shadesRole = "Work I started for you"
    static let threadTitle = "Thread"
    static let newThread = "New thread"
    static let openInT3 = "Open in T3"
    static let showOnPhone = "Show on phone"
    static let hideFromPhone = "Hide from phone"
    static let viewThread = "View thread"
    static let closeThread = "Close"
    static let stop = "Stop"
    static let stopped = "Stopped"
    static let carryOn = "Carry on"
    static func carryOnAll(_ count: Int) -> String { "Carry on all (\(count))" }
    static let couldntStop = "Couldn't stop that thread."
    static let couldntCarryOn = "Couldn't carry on that thread."
    static func stoppedChildrenNotice(_ count: Int) -> String {
        count == 1 ? "1 thread it started is still working." : "\(count) threads it started are still working."
    }
    static func stopChildren(_ count: Int) -> String {
        count == 1 ? "Stop it too" : "Stop them too"
    }
    static let quietThread = "Its messages are in T3."
    static let threadNotListed = "It's archived or deleted in T3, so I can't read it here."
    static func threadDetails(_ thread: AgentThread, hidingProject home: String? = nil) -> String {
        let project = thread.projectTitle.flatMap { title in
            home.map { $0.caseInsensitiveCompare(title) == .orderedSame } == true ? nil : title
        }
        return [project, status(thread), thread.pullRequest.map(pullRequest)].compactMap { $0 }.joined(separator: " · ")
    }
    static func replies(_ count: Int) -> String { count == 1 ? "1 reply" : "\(count) replies" }
    static func lastReply(_ date: Date, now: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDate(date, inSameDayAs: now) ? "Last reply \(time)" : "Last reply \(day(date, now: now)) at \(time)"
    }
    static let workingOnIt = "Working on it"
    static let needsYouLabel = "Needs you"
    static func repliedToThread(_ parent: String) -> String { "replied to a thread: \(parent)" }
    static func moreReplies(_ count: Int) -> String { count == 1 ? "1 more reply" : "\(count) more replies" }
    static let new = "New"
    static func newMessages(_ count: Int) -> String { count == 1 ? "1 new message" : "\(count) new messages" }
    static func jumpToNew(_ count: Int) -> String { "↑  \(newMessages(count))" }
    static let markUnread = "Mark unread"
    static let markRead = "Mark as read"
    static let markAllRead = "Mark all as read"
    static func unread(_ count: Int) -> String { "\(count) unread" }
    static let unreadLabel = "unread"
    static func alsoSendTo(_ channel: String) -> String { "Also send to \(channel)" }
    static let answerInWords = "Type an answer"
    static let didntStart = "That didn't start. Try again?"
    static let sending = "Sending…"
    static let answerInT3 = "This one's answered in T3."
    static let picksSeveral = "Pick as many as you like."
    static let sendPicked = "Send"
    static let yourAnswers = "Your answers"
    static func answered(_ answers: [String]) -> String { "Answered: " + answers.joined(separator: " · ") }
    static func answer(_ values: [String], to part: AnswerForm.Part) -> String {
        let options = Dictionary(zip(part.values, part.options), uniquingKeysWith: { first, _ in first })
        let said = values.map { options[$0] ?? $0 }.joined(separator: ", ")
        return said.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static let nextPart = "Next"
    static let heldDraft = "That question was answered meanwhile, so this won't send"
    static func part(_ index: Int, of count: Int, _ text: String) -> String { count > 1 ? "\(index + 1) of \(count): \(text)" : text }
    static let unreadableQuestion = "They asked something I couldn't read."
    static let shortcutsButton = "⌘/ Shortcuts"
    static let settingsButton = "Settings"
    static let allFonts = "All Fonts"
    static let shortcutsTitle = "Keyboard shortcuts"
    static let jumpTitle = "Jump to"
    static let jumpPlaceholder = "Jump to a place or thread"
    static let jumpNothing = "Nothing by that name."
    static let searchTitle = "Search"
    static let searchPlaceholder = "Search messages"
    static let searchHint = "Type a word or two from the message."
    static let searchNothing = "No messages with those words."
    static let searchingT3 = "Looking through older threads in T3…"
    static func searchMore(_ count: Int) -> String { "The newest \(count). Add a word to narrow it down." }
    static let shortcutGroups: [(title: String, rows: [(keys: String, does: String)])] = [
        ("Moving around", [
            ("⌥↑  ⌥↓", "Place above or below"),
            ("⌥⇧↑  ⌥⇧↓", "Unread channel above or below"),
            ("⌘1 … ⌘9", "That row of the sidebar"),
            ("⌘[  ⌘]", "Back and forward"),
            ("⌘K", "Jump to a place or thread"),
            ("⌘F", "Search messages"),
            ("⌘⇧T", "Threads"),
            ("⌘⇧M", "Activity"),
            ("⌘B", "Hide or show the sidebar"),
        ]),
        ("Threads", [
            ("⌘⇧[  ⌘⇧]", "Thread above or below"),
            ("⌘↩", "Steer or queue, the other way from Settings"),
            ("Esc  ⇧Esc", "Close the thread, or mark all as read"),
        ]),
        (appName, [
            ("⌘N", "Write here"),
            ("⌘W", "Close \(appName)"),
            ("⌘,", "Settings"),
            ("⌘/", "These shortcuts"),
        ]),
    ]
    static let you = "You"
    static let someoneElse = "Someone else"
    static let readingMessages = "Reading their messages…"
    static let nothingOpen = "Nothing open."
    static let loadOlder = "Load older messages"
    static let loadingOlder = "Loading older messages…"
    static let olderReplies = "Older replies are in T3."
    static let cantReachT3Yet = "I can't reach T3 Code. Open it and try again."
    static let answerTurnedDown = "T3 Code turned down the answer you gave earlier, so this thread never heard it. Tell it yourself."
    static let willTellItLater = "I can't reach T3 Code, so I'll pass your answer on as soon as I can."
    static let stillGoing = "Still working on it…"
    static func noThreadsYet(_ name: String) -> String { "You and \(name) haven't started a thread yet." }
    static func notSetUpYet(_ kitten: Kitten) -> String {
        "\(kitten.name) isn't set up yet. Once it's ready for work, take planned: true out of its kitten.json."
    }
    static func couldntRead(_ count: Int) -> String { "Couldn't read \(count) \(count == 1 ? "thread" : "threads"). I'll try again." }
    static func reportText(_ entry: InboxEntry) -> String {
        entry.saysSomethingNewerThanItsText ? earlier(entry.text) : entry.text
    }

    static func reportAnswer(_ entry: InboxEntry) -> String? {
        entry.answer.map { answer in
            ([entry.isEarlier == true ? earlier(answer) : answer] + (entry.earlierAnswers ?? []).map(earlier)).joined(separator: "\n\n")
        }
    }

    private static func earlier(_ words: String) -> String { "Earlier: \(words)" }

    static func earlierNotes(_ count: Int) -> String { "\(count) earlier \(count == 1 ? "note" : "notes")" }
    static let seeEarlierNotes = "Open in T3 to see them"
    static func issues(_ count: Int) -> String { "\(count) in progress" }
    static func backlog(_ count: Int) -> String { "\(count) in backlog" }
    static let backlogTitle = "Backlog"
    static func backlogKeeper(_ name: String) -> String { "\(name) keeps this. To change it, ask \(name)." }
    static let backlogEmpty = "Nothing waiting."
    static func reportsTitle(_ kind: InboxEntry.Kind) -> String { kind == .shipped ? "Shipped" : "Also" }

    static func target(_ target: MessageTarget) -> String {
        switch target {
        case .router: return "To me, without looking at your screen"
        case .newThread(let kitten): return "Starts a new thread with \(kitten.name)"
        case .thread(_, let title, _): return title.isEmpty ? "Replies in this thread" : "Replies in \(title)"
        case .starting(let kitten): return "Starting a new thread with \(kitten.name)…"
        case .question(let question): return answering(question.text)
        }
    }

    static func answering(_ text: String) -> String { "Answering: \(text.isEmpty ? "their question" : text)" }
    static func mentioning(_ kitten: Kitten) -> String { "Straight to \(kitten.name), in a new thread" }
    static let react = "React"

    static func placeholder(_ target: MessageTarget) -> String {
        switch target {
        case .router: return "Message \(shades)"
        case .newThread(let kitten): return "Message \(kitten.name)"
        case .thread, .starting: return "Reply…"
        case .question: return "Your answer"
        }
    }
    static func pullRequest(_ pullRequest: ThreadPullRequest) -> String { "PR #\(pullRequest.number) \(pullRequest.state)" }
    static func openLink(to host: String) -> String { "Open a link to \(host)?" }
    static let openLink = "Open"
    static let previewLink = "Preview"
    static func showPicture(from host: String) -> String { "Show a picture from \(host)?" }
    static let showPicture = "Show"
    static func pictureFrom(_ host: String) -> String { "Picture from \(host)" }
    static let couldntShow = "Couldn't show it"

    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let style = Date.FormatStyle(calendar: calendar).weekday(.wide).month(.abbreviated).day()
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    static func age(of date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        switch minutes {
        case ..<1: return "just now"
        case ..<60: return "\(minutes)m ago"
        case ..<1440: return "\(minutes / 60)h ago"
        default: return "\(minutes / 1440)d ago"
        }
    }

    static let allGood = "All good. I checked my signature, permissions, T3 Code and the kittens."
    static let selfCheckCaption = "Self-check"
    static func finding(_ finding: HealthFinding) -> String {
        [finding.problem, finding.fix].compactMap { $0 }.joined(separator: " ")
    }

    static func notSetUp(_ kitten: Kitten) -> String {
        "\(kitten.name) isn't a T3 project yet. Add \(kitten.workspace) in T3 and try again."
    }
    static func stood(_ button: PressedButton?) -> String {
        guard let button else { return "The thread already has your answer to that one, so the first one stands." }
        return "The thread had already heard “\(button.label)” from you, so that one stands."
    }
    static func stood(_ button: PressedButton?, on title: String) -> String {
        "\(button.map { "“\($0.label)” stands" } ?? "Your first answer stands"): \(title)"
    }
    static let cantAllowYet = "I can't check that with T3 yet. Try Allow again in a moment."
    static let allowNeedsYourWords = "An Allow can't answer that one. Reply in your own words instead."
    static let lostTheSession = "I lost track of which session that was for. Try asking again?"
    static let correctionCaption = "Your correction"
    static func correctionSent(to name: String) -> String { "\(name) has it." }
    static let lostTheCorrection = "I spotted a correction, but lost track of whose it was. Mind saying it again?"
    static let earlierMessageCaption = "An earlier message"
    static let earlierMessageFailed = "It didn't get through. Mind saying it again?"
    static func sentTo(_ thread: AgentThread) -> String { sentTo(thread.title) }
    static func sentTo(_ title: String) -> String { "Sent that to \(title)." }
    static func cantSeeYourScreen(_ name: String) -> String { "\(name) can't see your screen, so tell me what's wrong." }
    static let passedOnWithoutFile = "I passed your words on to the work it carries on from, but not the file, since it can't see your screen."
    static func sentWithoutFile(_ thread: AgentThread) -> String { "Sent your words to \(thread.title), but not the file, since it can't see your screen." }
    static func sentToBusy(_ thread: AgentThread) -> String { "Sent that to \(thread.title). It'll get to it once it's done with what it's on." }
    static let sendTheLink = "It can't see your screen, so send the link or paste the text."
    static func passedOn(to title: String?) -> String {
        title.map { "Work's started in a new session: \($0)." } ?? "Work's started in a new session."
    }

    static func sessionStatus(_ thread: AgentThread, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(thread.updatedAt) / 60)
        let when: String
        switch minutes {
        case ..<1: when = "just now"
        case 1: when = "1 minute ago"
        case ..<60: when = "\(minutes) minutes ago"
        case 60..<120: when = "1 hour ago"
        default: when = "\(minutes / 60) hours ago"
        }
        return "\(status(thread)), \(when)"
    }

    static let finishedWithoutReport = "It's finished, but didn't leave a report."
    static let failedWithoutReport = "It stopped before it could say why."
    static func failedRow(_ opening: String) -> String { "Hit a snag: \(opening)" }

    static let inboxCaption = appName
    static let inboxSent = "Sent. Waiting to hear back."
    static let openThePageAgain = "Close this page and open it again to answer."
    static let answerDidntGo = "Your answer may not have got there. Press the same one again."

    static func whereYourAnswerIs(_ entry: InboxEntry) -> String? {
        if entry.repliedAt != nil { return inboxSent }
        return entry.answerFailedAt == nil ? nil : answerDidntGo
    }

    static let doNotDisturb = "Do Not Disturb"
    static let doNotDisturbOn = "Do Not Disturb is on"
    static let whileAwayTitle = "While you were away"
    static let lockdown = "Lockdown"
    static func lockdownOn(_ name: String) -> String { "Lockdown: \(name)" }
    static let lockdownNewThread = "Start a New Thread"
    static let lockdownOff = "Turn Off"
    static let lockdownHoldsEverything = "Lockdown is holding everything"
    static let lockdownUnreadable = "I couldn't read which kitten Lockdown is for, so I held on to that. Turn Lockdown off in my menu, or pick a kitten."
    static let lockdownKittenGone = "Lockdown's kitten isn't set up any more, so I held on to that. Turn Lockdown off in my menu, or pick another kitten."
    static let fixThis = "Fix what I pointed at. It's marked in red in the screenshot."

    static let notifications = "Notifications"
    static let muted = "Muted"
    static let mute = "Mute"

    static func notifyOn(_ device: NotifyDevice) -> String {
        device == .mac ? "On this Mac" : "On your phone"
    }

    static func notifyLevel(_ level: NotifyLevel) -> String {
        switch level {
        case .everything: "Everything"
        case .needsYou: "Only when it needs you"
        case .nothing: "Nothing"
        }
    }

    static func whileAway(_ missed: [Missed]) -> String {
        var threads = 0, approvals = 0, questions = 0, lines = 0
        for item in missed {
            switch item {
            case .thread: threads += 1
            case .approval: approvals += 1
            case .question: questions += 1
            case .line: lines += 1
            }
        }
        let parts = [
            threads == 0 ? nil : replies(threads),
            approvals == 0 ? nil : approvals == 1 ? "1 approval" : "\(approvals) approvals",
            questions == 0 ? nil : questions == 1 ? "1 question" : "\(questions) questions",
            lines == 0 ? nil : lines == 1 ? "1 note from me" : "\(lines) notes from me",
        ]
        return "\(whileAwayTitle): \(parts.compactMap { $0 }.joined(separator: ", "))."
    }

    static func inboxBubble(_ entries: [InboxEntry], who: (InboxEntry) -> String?) -> String {
        let decisions = entries.filter(\.needsYou)
        let shipped = entries.filter { $0.kind == .shipped }
        let notes = decisions.isEmpty && shipped.isEmpty ? entries.filter { $0.kind == .note } : []
        return [
            inboxLine(decisions, who: who, one: "needs a decision on", many: "decisions from"),
            inboxLine(shipped, who: who, one: "shipped", many: "shipped by"),
            inboxLine(notes, who: who, one: "left a note on", many: "notes from"),
        ].compactMap { $0 }.joined(separator: " ")
    }

    private static func inboxLine(_ entries: [InboxEntry], who: (InboxEntry) -> String?, one: String, many: String) -> String? {
        let names = entries.map { who($0) ?? "an agent" }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard let name = names.first else { return nil }
        guard entries.count == 1 else { return "\(entries.count) \(many) \(names.formatted(.list(type: .and)))." }
        let title = entries[0].threadTitle.hasPrefix("\(name): ") ? String(entries[0].threadTitle.dropFirst(name.count + 2)) : entries[0].threadTitle
        return "\(name.prefix(1).uppercased())\(name.dropFirst()) \(one) “\(title.isEmpty ? newThread : title)”."
    }

    static func inboxSummary(_ entries: [InboxEntry]) -> String? {
        let decisions = entries.filter(\.needsYou).count
        if decisions > 0 { return decisions == 1 ? "1 needs you" : "\(decisions) need you" }
        let shipped = entries.filter { $0.kind == .shipped }.count
        return shipped > 0 ? "\(shipped) shipped" : nil
    }


    static func question(_ question: AgentQuestion) -> String {
        guard !question.text.isEmpty else { return "It has a question for you." }
        var parts = [question.text]
        if !question.options.isEmpty { parts.append(question.options.map { "• \($0)" }.joined(separator: "\n")) }
        if question.moreCount == 1 { parts.append("And 1 more question.") }
        if question.moreCount > 1 { parts.append("And \(question.moreCount) more questions.") }
        return parts.joined(separator: "\n\n")
    }

    static func asks(_ kind: ApprovalKind) -> String {
        switch kind {
        case .command: return "Wants to run this:"
        case .fileRead: return "Wants to read this:"
        case .fileChange: return "Wants to change this:"
        case .mcpElicitation: return "Wants to ask you:"
        case .permission: return "Wants permission:"
        }
    }

    static func workingOn(_ working: WorkingOn?, sayingItsWords: Bool, now: Date) -> String {
        guard let working else { return workingOnIt }
        let what: String
        switch working.what {
        case .step(let number, let count, let words): what = "Step \(number) of \(count)" + (sayingItsWords && !words.isEmpty ? ": \(words)" : "")
        case .kind(let kind, let isOne): what = step(kind, isOne: isOne)
        case .thinking: what = thinking
        case nil: what = workingOnIt
        }
        switch working.time {
        case .on(let since):
            return [what, since.flatMap { lasted(since: $0, now: now) }].compactMap { $0 }.joined(separator: ", ")
        case .quiet(let since):
            let forHowLong = lasted(since: since, now: now).map { " for \($0)" } ?? ""
            if case .step = working.what { return "\(what), nothing new\(forHowLong)" }
            return "Nothing new\(forHowLong)"
        }
    }

    static let thinking = "Thinking"

    static func step(_ kind: RunWork.Kind, isOne: Bool) -> String {
        switch kind {
        case .command: return isOne ? "Running a command" : "Running commands"
        case .edit: return isOne ? "Editing a file" : "Editing files"
        case .search: return "Searching"
        case .read: return isOne ? "Reading a file" : "Reading files"
        case .subtask: return isOne ? "Running a subtask" : "Running subtasks"
        case .tool: return isOne ? "Using a tool" : "Using its tools"
        }
    }

    private static func lasted(since: Date, now: Date) -> String? {
        let minutes = Int(now.timeIntervalSince(since) / 60)
        guard minutes > 0 else { return nil }
        let parts = [(minutes / 60, "hour"), (minutes % 60, "minute")].filter { $0.0 > 0 }
        return parts.map { $0.0 == 1 ? "1 \($0.1)" : "\($0.0) \($0.1)s" }.joined(separator: " ")
    }

    static func waitingOn(_ waiting: WaitingOn, sayingItsWords: Bool = false, now: Date) -> String {
        switch waiting {
        case .working(let on): return workingOn(on, sayingItsWords: sayingItsWords, now: now)
        case .you: return "Waiting on you, above"
        case .claude(let reset): return "Waiting for Claude until \(clock(reset, now: now))"
        case .pullRequest(let number, checking: true): return "Waiting on CI for PR #\(number)"
        case .pullRequest(let number, checking: false): return "Watching PR #\(number)"
        case .worker(let title): return "Waiting on “\(title)”"
        case .backgroundTask: return "Waiting on a background task"
        case .schedule(let next?): return "Next check \(clock(next, now: now))"
        case .schedule(nil): return "Waiting on its schedule"
        case .nothing: return "Nothing will wake this"
        }
    }

    private static func clock(_ date: Date, now: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDate(date, inSameDayAs: now) ? time : "\(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())), \(time)"
    }

    static func details(_ thread: AgentThread, _ waiting: WaitingOn?, now: Date) -> [String] {
        let betweenSteps = waiting != nil && (thread.status == .completed || thread.turnEnded)
        return [age(of: thread.updatedAt, now: now), betweenSteps ? nil : status(thread), thread.pullRequest.map(pullRequest)].compactMap { $0 }
    }

    static func status(_ thread: AgentThread) -> String {
        if !thread.pendingApprovals.isEmpty { return "Needs you" }
        switch thread.status {
        case .idle: return "Idle"
        case .starting: return "Starting"
        case .running: return "Working"
        case .waitingForApproval: return "Needs you"
        case .waitingForAnswer: return "Has a question"
        case .completed: return "Done"
        case .failed: return "Failed"
        case .interrupted: return "Stopped"
        }
    }

    static func problem(_ error: Error, while doing: Doing) -> String {
        if let own = (error as? LocalizedError)?.errorDescription, !own.isEmpty, own.count <= 120 {
            return own
        }
        let words = String(describing: error).lowercased()
        switch doing {
        case .agents:
            return cantReachT3Yet
        case .seeing:
            return needsScreenRecording
        case .listening:
            if words.contains("download") || words.contains("model") || words.contains("preparing") {
                return "Still fetching my ears. Try again in a minute."
            }
            if words.contains("permission") || words.contains("denied") || words.contains("microphone") {
                return needsMicrophone
            }
            return "My ears aren't working just now. Try again?"
        case .typing:
            return needsAccessibility
        case .keys:
            return needsInputMonitoring
        }
    }
}

enum ModelNames {
    static func friendly(_ choice: ModelChoice) -> String {
        friendly(model: choice.model)
    }

    static func friendly(model: String) -> String {
        let parts = model.split(separator: "-").map(String.init)
        guard let first = parts.first?.lowercased() else { return model }
        if first == "claude", parts.count > 1 { return parts[1].capitalized }
        if first == "gpt", parts.count > 1 {
            let rest = parts.dropFirst(2).map(\.capitalized).joined(separator: " ")
            return "GPT-\(parts[1])" + (rest.isEmpty ? "" : " \(rest)")
        }
        if first == "gemini", parts.count > 1 {
            return parts.map(\.capitalized).joined(separator: " ")
        }
        return model
    }
}
