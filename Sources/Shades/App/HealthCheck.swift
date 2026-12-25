import Foundation
import ShadesCore

struct HealthFinding: Codable, Equatable {
    var check: String
    var ok: Bool
    var problem: String?
    var fix: String?
    var advice = false
    var note: String?

    static func good(_ check: String) -> HealthFinding {
        HealthFinding(check: check, ok: true)
    }
}

struct HealthReport: Codable, Equatable {
    var pid: Int32
    var version: String
    var checkedAt: Date
    var ok: Bool
    var findings: [HealthFinding]
    var lockdown: String?
}

struct HealthFacts: Equatable {
    var isBundled = true
    var isSignedWithIdentity = true
    var signatureIsValid = true
    var isSignedByTeam = true
    var hasScreenRecording = true
    var hasAccessibility = true
    var hasInputMonitoring = true
    var microphoneDenied = false
    var skillsInstalled = true
    var reachedT3 = true
    var t3Silence: T3Silence?
    var kittensNotInT3: [Kitten] = []
    var kittensWithoutInstructions: [String] = []
    var kittensOffScreenInNameOnly: [String] = []
    var routinesT3CanLose: [KittenRoutines] = []
    var doingGaps: [DoingGaps] = []
    var kittensCheck = KittensCheck.found([])
    var claudeFallback: ClaudeFallbackStatus?
    var server: ServerHealth?
    var serverGetsScreen = false
    var phoneHub: PhoneHubHealth?
    var privateListUnreadable = false
    var privateFolderGone = false
    var usage: UsageHealth?
    var frontDoorProblem: FrontDoorProblem?
    var frontDoorProjectTrouble: String?
    var inboxSaves = true
    var waitingLeft = 0
    var waitingLeftWithoutYou = 0
    var missedAsks = MissedAsks()
    var t3GivesRunIDs = true
    var quickestUpdate: Duration?
    var shortcutsTaken: [String] = []
    var otherCopies: [Int32] = []
    var phoneNeedsPairingAgain = false
    var lockdownKittenGone = false
    var settingsNotRead: [String] = []
    var settingsBrokenOnDisk: [String] = []
    var unreadSettingsKept: [String] = []
    var shownName: String?
    var activityLayoutAnomalies: ActivityLayoutAnomalies?
}

struct MissedAsks: Equatable {
    var requests: [String] = []
    var unread: [String] = []
}

struct ClaudeFallbackStatus: Equatable, Sendable {
    var fallbackModel: ModelChoice
    var primaryModel: ModelChoice
    var resetAt: Date
}

enum ServerHealth: Equatable, Sendable {
    case signedIn(until: Date?, renews: Bool)
    case outOfReach(String)
}

enum UsageHealth: Equatable, Sendable {
    case readable
    case unreadable(String)
}

enum PhoneHubHealth: Equatable, Sendable {
    case connected(String)
    case disconnected(String?)
    case tokenUnreadable
    case missingToken
    case mayKnowPhones
}

struct KittenRoutines: Equatable {
    var kitten: String
    var tasks: [ScheduledTask]
}

enum T3Silence: Equatable {
    case connecting
    case stuck
}

enum HealthCheck {
    static let signature = "signature"
    static let cantReachT3 = HealthFinding(
        check: "T3 Code",
        ok: false,
        problem: "I can't reach T3 Code, so my agents can't run.",
        fix: "Open T3 Code."
    )
    static let badSignature = HealthFinding(
        check: signature,
        ok: false,
        problem: "This copy of me isn't signed properly, so macOS ignores my permissions, whatever System Settings shows.",
        fix: "Run scripts/install.sh."
    )
    static let noTeam = HealthFinding(
        check: signature,
        ok: false,
        problem: "I'm not signed by a developer team, so the next install of me can't read what I keep in the Keychain. A paired phone will need pairing again, and I'll sign in to T3 Code again.",
        fix: "Add your Apple ID in Xcode › Settings › Accounts, make an Apple Development certificate under Manage Certificates, then run scripts/install.sh."
    )

    static func findings(from facts: HealthFacts) -> [HealthFinding] {
        var results: [HealthFinding] = []

        // Outside the repo: macOS ignores a badly signed app's permissions, and a copy that isn't a bundle gets those of whatever started it.
        let signatureGood = !facts.isBundled || (facts.isSignedWithIdentity && facts.signatureIsValid)
        if signatureGood {
            results.append((!facts.isBundled || facts.isSignedByTeam) ? .good(signature) : noTeam)
            results.append(facts.hasScreenRecording ? .good("screen recording") : HealthFinding(
                check: "screen recording",
                ok: false,
                problem: "I don't have Screen Recording, so I can't see your screen.",
                fix: "Turn it on in System Settings, then choose Restart from my menu."
            ))
            results.append(facts.hasAccessibility ? .good("accessibility") : HealthFinding(
                check: "accessibility",
                ok: false,
                problem: "I don't have Accessibility, so I can't read selected text or type your dictation.",
                fix: "Turn it on in System Settings."
            ))
            results.append(facts.hasInputMonitoring ? .good("input monitoring") : HealthFinding(
                check: "input monitoring",
                ok: false,
                problem: "I don't have Input Monitoring, so I can't feel your hold keys.",
                fix: "Turn it on in System Settings, then choose Restart from my menu."
            ))
            results.append(facts.microphoneDenied ? HealthFinding(
                check: "microphone",
                ok: false,
                problem: "I'm not allowed to use the microphone, so I can't hear you.",
                fix: "Turn it on in System Settings."
            ) : .good("microphone"))
        } else {
            results.append(badSignature)
        }

        switch facts.t3Silence {
        case .connecting?:
            results.append(HealthFinding(
                check: "T3 Code",
                ok: false,
                problem: "I'm still connecting to T3 Code, so my agents can't run yet.",
                fix: "Give it a minute. I'll check again by myself once it answers."
            ))
        case .stuck?:
            results.append(HealthFinding(
                check: "T3 Code",
                ok: false,
                problem: "T3 Code still hasn't answered me, so my agents can't run.",
                fix: "If macOS is showing a Keychain dialog, answer it. If not, quit and reopen T3 Code."
            ))
        case nil:
            results.append(facts.reachedT3 ? .good("T3 Code") : cantReachT3)
        }
        for kitten in facts.kittensNotInT3 {
            results.append(HealthFinding(
                check: "kitten: \(kitten.name)",
                ok: false,
                problem: "\(kitten.name) isn't a T3 project, so nothing can reach them.",
                fix: "Add \(kitten.workspace) as a project in T3."
            ))
        }
        for name in facts.kittensWithoutInstructions {
            results.append(HealthFinding(
                check: "kitten: \(name)",
                ok: false,
                problem: "\(name) has no instructions.",
                fix: "Write a CLAUDE.md in their folder, or mark them as planned."
            ))
        }
        for name in facts.kittensOffScreenInNameOnly {
            results.append(HealthFinding(
                check: "kitten: \(name)",
                ok: false,
                problem: "\(name) isn't meant to see your screen, but nothing stops them.",
                fix: "Put the screen block from docs/kittens.md in their folder, and run them on a Claude model."
            ))
        }
        results += facts.routinesT3CanLose.map(routinesFinding)
        results += facts.doingGaps.map(\.finding)
        if let finding = kittensCheckFinding(facts.kittensCheck) { results.append(finding) }
        if let fallback = facts.claudeFallback { results.append(claudeFallbackFinding(fallback)) }
        if let server = facts.server { results.append(serverFinding(server, getsScreen: facts.serverGetsScreen)) }
        if let hub = facts.phoneHub { results.append(phoneHubFinding(hub)) }
        if facts.privateListUnreadable { results.append(privateListUnreadable) }
        if facts.privateFolderGone { results.append(privateFolderGone) }
        if let usage = facts.usage { results.append(usageFinding(usage)) }
        if let took = facts.quickestUpdate, took > slowUpdate { results.append(keepingUpFinding(took)) }
        if facts.lockdownKittenGone {
            results.append(HealthFinding(
                check: "lockdown",
                ok: false,
                problem: "Lockdown is on for a kitten that isn't set up any more, so I'm holding on to everything you ask.",
                fix: "Turn Lockdown off in my menu, or pick another kitten there."
            ))
        }
        if let finding = settingsFinding(facts) { results.append(finding) }
        switch (facts.frontDoorProblem, facts.frontDoorProjectTrouble) {
        case (.noFolder?, _):
            results.append(HealthFinding(
                check: "front door",
                ok: false,
                problem: "I can't get the folder I answer from ready, so I won't take questions.",
                fix: "Check that I can write to my folder in Application Support."
            ))
        case (.notClaude?, _):
            results.append(HealthFinding(
                check: "front door",
                ok: false,
                problem: "My front door model doesn't read Claude's settings, so I won't take questions, since nothing would stop it passing your screen to another thread.",
                fix: "Choose a Claude model for Front door model in my settings."
            ))
        case (nil, let trouble?):
            results.append(HealthFinding(
                check: "front door",
                ok: false,
                problem: "T3 won't give me the project I answer from, so I won't take questions. \(trouble)",
                fix: "Open T3 Code, and check it still has a project called Shades router."
            ))
        case (nil, nil):
            results.append(.good("front door"))
        }
        results.append(facts.skillsInstalled ? .good("kitten skills") : HealthFinding(
            check: "kitten skills",
            ok: false,
            problem: "The skills kittens work by aren't installed.",
            fix: "Run scripts/install-kitten-skills.sh."
        ))
        results.append(facts.inboxSaves ? .good("inbox") : HealthFinding(
            check: "inbox",
            ok: false,
            problem: "I can't save your inbox, so a restart would lose what's in it.",
            fix: "Check that I can write to my folder in Application Support."
        ))
        results.append(waitingFinding(facts))
        results.append(asksFinding(facts.missedAsks))
        results.append(facts.t3GivesRunIDs ? .good("T3 run IDs") : HealthFinding(
            check: "T3 run IDs",
            ok: false,
            problem: "T3 Code has stopped saying which run a thread last finished, so reports go to the bubble instead of the inbox, and a restart can lose them.",
            fix: "Run swift run probe-t3 to see what changed."
        ))
        results.append(shortcutsFinding(facts))
        if facts.isBundled, let shown = facts.shownName, shown != CatWords.appName {
            results.append(HealthFinding(
                check: "name",
                ok: false,
                problem: "The Dock and ⌘Tab call me \(shown), not \(CatWords.appName).",
                fix: "Run scripts/install.sh."
            ))
        } else {
            results.append(.good("name"))
        }
        if facts.phoneNeedsPairingAgain {
            results.append(HealthFinding(
                check: "phone",
                ok: false,
                problem: "Your phone needs pairing again, since this build of me can't read its pairing.",
                fix: "Choose \(CatWords.pairItem) from my menu, then scan the code or type it on your phone."
            ))
        }
        if let anomalies = facts.activityLayoutAnomalies, anomalies.count > 0 {
            results.append(activityLayoutFinding(anomalies))
        }
        return results
    }

    static let activityLayout = "activity layout"

    private static func activityLayoutFinding(_ anomalies: ActivityLayoutAnomalies) -> HealthFinding {
        let kinds = anomalies.kinds.joined(separator: ", ")
        let times = anomalies.count == 1 ? "1 time" : "\(anomalies.count) times"
        return HealthFinding(
            check: activityLayout,
            ok: false,
            problem: "Activity laid out a row's buttons wrong \(times) (\(kinds)).",
            fix: "Inspect Shades logs with scripts/triage.sh logs --process Shades.",
            advice: true
        )
    }

    private static func routinesFinding(_ lost: KittenRoutines) -> HealthFinding {
        let name = lost.kitten
        let atSetTime = lost.tasks.filter(\.runsAtSetTime).map(\.title)
        let unbound = lost.tasks.filter { $0.threadID == nil }.map(\.title)
        var problems = ["\(name) has routines T3 can lose."]
        if !atSetTime.isEmpty {
            problems.append("It skips \(quoted(atSetTime)) if your Mac is asleep at \(atSetTime.count == 1 ? "its set time" : "their set times").")
        }
        if !unbound.isEmpty {
            let one = unbound.count == 1
            problems.append("\(quoted(unbound)) \(one ? "has" : "have") no thread, so T3 runs \(one ? "it" : "them") in a new worktree from main, away from \(name)'s folder.")
        }
        return HealthFinding(
            check: "routines: \(name)",
            ok: false,
            problem: problems.joined(separator: " "),
            fix: "Make \(lost.tasks.count == 1 ? "it" : "each") an interval that every run re-aims at its next time, bound to a thread in \(name)'s own folder."
        )
    }

    static let asks = "asks"
    static let settings = "settings"

    private static func settingsFinding(_ facts: HealthFacts) -> HealthFinding? {
        func finding(_ problem: String, _ fix: String) -> HealthFinding {
            HealthFinding(check: settings, ok: false, problem: problem, fix: fix, advice: true)
        }
        let file = Settings.wholeFile
        let unread = facts.settingsNotRead
        let broken = facts.settingsBrokenOnDisk
        if !unread.isEmpty {
            let problem = unread == [file]
                ? "I couldn't read \(file) when I started, so I'm on my strictest choices: I look at no app, Lockdown holds what you ask, no report goes to the model that sums them up, and agents ask before they act, except on Antigravity, which can't."
                : "I couldn't read \(listed(unread)) in \(file) when I started, so I'm using my usual choice there, or the strictest one for what sees your screen, what's private, who comes through Lockdown and what agents may do."
            guard !broken.isEmpty else { return finding(problem, "The file reads fine now. Quit me and open me again, and I'll use it.") }
            return finding(problem, "\(chooseAgain(unread)) I keep the file as it was, in one named settings.broken.")
        }
        if !broken.isEmpty {
            let what = broken == [file] ? file : "\(listed(broken)) in \(file)"
            return finding(
                "I can't read \(what) any more. I'm still using what you chose, but from my next start I'd use my usual choice there, or the strictest one for anything private.",
                "\(chooseAgain(broken)) I keep the file as it was, in one named settings.broken."
            )
        }
        let kept = facts.unreadSettingsKept
        guard !kept.isEmpty else { return nil }
        return finding(
            "Some of my settings couldn't be read, so they changed when I last saved them. What they were is in \(listed(kept)).",
            "Go through my settings, then delete \(listed(kept)) from my folder in Application Support."
        )
    }

    private static func chooseAgain(_ names: [String]) -> String {
        let flags = Settings.onlyFlagsSet.filter { names == [Settings.wholeFile] || names.contains($0.key) }.values.sorted()
        let byFlag = flags.isEmpty ? "" : " Only \(listed(flags)) can set the rest."
        let byHand = names.contains("fallbackModel") ? " fallbackModel is only in the file." : ""
        return "Go through my settings and choose them again.\(byFlag)\(byHand)"
    }

    static let kittensCheck = "kittens check"
    static let claudeFallback = "Claude fallback"

    private static func claudeFallbackFinding(_ status: ClaudeFallbackStatus) -> HealthFinding {
        let fallbackName = ModelNames.friendly(status.fallbackModel)
        let primaryName = ModelNames.friendly(status.primaryModel)
        let when = status.resetAt.formatted(date: .abbreviated, time: .shortened)
        return HealthFinding(
            check: claudeFallback,
            ok: false,
            problem: "Claude hit its usage limit until \(when). Until then the front door, new work, kittens' scheduled routines and stopped Claude threads on this Mac and your server go to \(fallbackName), with the front door asking before tools. A kitten kept off your screen waits for Claude unless its kitten.json has usesFallback, and so does a routine no kitten owns.",
            fix: "When it resets I'll switch them back to \(primaryName) and start whatever waited, on my own.",
            advice: true
        )
    }

    static let keepingUp = "keeping up"
    static let slowUpdate = Duration.milliseconds(100)

    private static func keepingUpFinding(_ took: Duration) -> HealthFinding {
        HealthFinding(
            check: keepingUp,
            ok: false,
            problem: "Each update from T3 Code holds me up for at least \(took.formatted(.units(allowed: [.seconds, .milliseconds], width: .wide))), so my window and your phone stop answering while agents work.",
            fix: "Ask Clawde to find out what's slow.",
            advice: true
        )
    }

    static let server = "server"
    static let usage = "usage"

    static func usageFinding(_ health: UsageHealth) -> HealthFinding {
        switch health {
        case .readable:
            return HealthFinding(check: usage, ok: true, advice: true, note: "The usage page can read what T3 Code adds up.")
        case .unreadable(let why):
            return HealthFinding(
                check: usage,
                ok: false,
                problem: "The usage page can't read what T3 Code adds up. \(why)",
                fix: "Update T3 Code, then choose Restart from my menu so I sign in to it again.",
                advice: true
            )
        }
    }

    static let privateListUnreadable = HealthFinding(
        check: "private folders",
        ok: false,
        problem: "I can't read your list of private folders, so no model reads what any thread says until I can. Reports aren't sorted or summed up, and I can't tell you what a session last said.",
        fix: "Run shades --private-folders with the full path of each one, or with none, then choose Restart from my menu.",
        advice: true
    )

    static let privateFolderGone = HealthFinding(
        check: privateListUnreadable.check,
        ok: false,
        problem: "A folder on your list of private folders is missing, or I can't open it. Until I can, no model reads what a thread on your server says in a folder this Mac has no copy of.",
        fix: "Put it back, or run shades --private-folders with the full path of each one to keep private, then choose Restart from my menu.",
        advice: true
    )

    static let phoneHub = "phone hub"

    static func phoneHubFinding(_ health: PhoneHubHealth) -> HealthFinding {
        switch health {
        case .connected(let address):
            return HealthFinding(check: phoneHub, ok: true, advice: true, note: "Connected to your phone hub at \(address).")
        case .disconnected(let why):
            let detail = why.map { " \($0)" } ?? ""
            return HealthFinding(
                check: phoneHub,
                ok: false,
                problem: "I can't reach your phone hub right now, so your phone falls back to standby when this Mac sleeps.\(detail)",
                fix: "I'll keep trying by myself.",
                advice: true
            )
        case .tokenUnreadable:
            return HealthFinding(
                check: phoneHub,
                ok: false,
                problem: "This build of me can't read your phone hub bridge token from the Keychain.",
                fix: "Run shades --phone-hub with your hub address and bridge token file.",
                advice: true
            )
        case .mayKnowPhones:
            return HealthFinding(
                check: phoneHub,
                ok: false,
                problem: "You turned the phone page off, and your phone hub hasn't said it's forgotten your phones and what your threads say.",
                fix: "I'll keep asking while I'm running. If this stays, your hub needs updating.",
                advice: true
            )
        case .missingToken:
            return HealthFinding(
                check: phoneHub,
                ok: false,
                problem: "Your phone hub address is set, but its bridge token isn't in the Keychain.",
                fix: "Run shades --phone-hub with your hub address and bridge token file.",
                advice: true
            )
        }
    }

    static let serverGetsScreen = " Your screen goes there with what you ask a kitten that runs there, and T3 Code keeps those pictures on it."

    private static func serverFinding(_ health: ServerHealth, getsScreen: Bool) -> HealthFinding {
        switch health {
        case .signedIn(let until?, false):
            let when = until.formatted(date: .abbreviated, time: .shortened)
            return HealthFinding(
                check: server,
                ok: false,
                problem: "My sign-in to your server ends \(when), and I couldn't renew it. After that, kittens set to run there run on this Mac.",
                fix: "I'll keep trying by myself.",
                advice: true
            )
        case .signedIn(let until, _):
            let ends = until.map { " My sign-in there ends \($0.formatted(date: .abbreviated, time: .shortened)), and I renew it a week before." } ?? ""
            return HealthFinding(check: server, ok: true, advice: true, note: "Your server answers, and I'm signed in to it.\(ends)\(getsScreen ? serverGetsScreen : "")")
        case .outOfReach(let why):
            return HealthFinding(
                check: server,
                ok: false,
                problem: "I can't use your server right now, so kittens set to run there run on this Mac. \(why)",
                fix: "I'll try again by myself, and Check Myself tries at once.",
                advice: true
            )
        }
    }

    private static func kittensCheckFinding(_ check: KittensCheck) -> HealthFinding? {
        let problem: String
        switch check {
        case .notSetUp:
            return nil
        case .found(let misses) where misses.isEmpty:
            return HealthFinding(check: kittensCheck, ok: true, advice: true)
        case .found(let misses):
            let counts = misses.enumerated().map { index, miss in
                index > 0 ? "\(miss.count) for \(miss.kitten)" : "\(miss.count) \(miss.count == 1 ? "problem" : "problems") for \(miss.kitten)"
            }
            problem = "The kittens check finds \(listed(counts))."
        case .stale(let since):
            problem = "The kittens check hasn't run since \(since.formatted(date: .abbreviated, time: .shortened))."
        case .unreadable:
            problem = "I can't tell when the kittens check last ran, since I can't read what it found."
        }
        return HealthFinding(check: kittensCheck, ok: false, problem: problem, fix: "Ask Clawde to run tools/check-kittens.py.", advice: true)
    }

    private static func quoted(_ titles: [String]) -> String {
        listed(titles.map { "“\($0)”" })
    }

    private static func listed(_ all: [String]) -> String {
        guard let last = all.last, all.count > 1 else { return all.joined() }
        return all.dropLast().joined(separator: ", ") + " and " + last
    }

    static let waitingRowsToJudge = 4

    private static func waitingFinding(_ facts: HealthFacts) -> HealthFinding {
        let (all, withoutYou) = (facts.waitingLeft, facts.waitingLeftWithoutYou)
        guard all >= waitingRowsToJudge, withoutYou * 2 > all else { return .good("waiting on you") }
        return HealthFinding(
            check: "waiting on you",
            ok: false,
            problem: "\(withoutYou) of the \(all) things that left Waiting on you this week went with no answer from you, so it's asking you about things that sort themselves out.",
            fix: "Ask Clawde to read \(WaitingRecord.fileName), next to inbox.json, which says where each one came from and how it left."
        )
    }

    private static func asksFinding(_ missed: MissedAsks) -> HealthFinding {
        var problems: [String] = []
        if !missed.requests.isEmpty { problems.append("\(quoted(missed.requests)) asked you for something, and I never showed you.") }
        if !missed.unread.isEmpty { problems.append("I haven't managed to read what \(quoted(missed.unread)) last said, so I can't tell what's waiting on you there.") }
        guard !problems.isEmpty else { return .good(asks) }
        return HealthFinding(
            check: asks,
            ok: false,
            problem: problems.joined(separator: " "),
            fix: missed.requests.isEmpty
                ? "I'll keep trying. Until then, look there yourself."
                : "I've gone back for it, so look in Waiting on you. Then ask Clawde how I missed it."
        )
    }

    private static func shortcutsFinding(_ facts: HealthFacts) -> HealthFinding {
        guard !facts.shortcutsTaken.isEmpty else { return .good("shortcuts") }
        let taken = facts.shortcutsTaken.joined(separator: " and ")
        let them = facts.shortcutsTaken.count == 1 ? "it" : "them"
        guard !facts.otherCopies.isEmpty else {
            return HealthFinding(
                check: "shortcuts",
                ok: false,
                problem: "Another app has \(taken), so pressing \(them) does nothing here.",
                fix: "Use my menu for \(them), or change the other app's shortcut and choose Restart from my menu."
            )
        }
        let one = facts.otherCopies.count == 1
        let copies = facts.otherCopies.map(String.init).joined(separator: " and ")
        return HealthFinding(
            check: "shortcuts",
            ok: false,
            problem: one
                ? "Another copy of me, process \(copies), probably has \(taken), so pressing \(them) does nothing here."
                : "Other copies of me, processes \(copies), probably have \(taken), so pressing \(them) does nothing here.",
            fix: "Quit \(one ? "that copy" : "those copies"), then choose Restart from my menu."
        )
    }

    static func report(_ findings: [HealthFinding], pid: Int32, version: String, at date: Date, lockdown: String? = nil) -> HealthReport {
        HealthReport(pid: pid, version: version, checkedAt: date, ok: findings.allSatisfy { $0.ok || $0.advice }, findings: findings, lockdown: lockdown)
    }
}
