import Foundation
import ShadesCore

enum DemoChannels {
    private static let now = Date()

    private static func ago(minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    private static func thread(
        _ id: String,
        _ title: String,
        project: String?,
        status: AgentStatus = .completed,
        settled: Bool = true,
        minutes: Double,
        pullRequest: ThreadPullRequest? = nil,
        lastRunID: String? = nil
    ) -> AgentThread {
        AgentThread(
            id: id,
            title: title,
            projectTitle: project,
            status: status,
            model: "claude-opus-5-5",
            updatedAt: ago(minutes: minutes),
            isSettled: settled,
            pullRequest: pullRequest,
            projectPath: Demo.kittens.first { $0.name == project }?.folder,
            lastRunID: lastRunID,
            lastRunEndedAt: lastRunID != nil ? ago(minutes: minutes) : nil
        )
    }

    static let routerFolder = "demo-router"

    private static func talk(_ id: String, _ title: String, minutes: Double) -> AgentThread {
        AgentThread(id: id, title: title, projectTitle: "Shades router", status: .completed, model: "claude-opus-5-5", updatedAt: ago(minutes: minutes), isSettled: true, projectPath: routerFolder)
    }

    private static let clawdeMain = thread("demo-clawde-main", "Tidy the settings panel", project: "Clawde", minutes: 95, pullRequest: ThreadPullRequest(number: 31, state: "merged", url: "https://github.com/example/kittens/pull/31"))
    private static let steveFonts = thread("demo-steve-fonts", "Choose the heading font", project: "Steve Pawsniak", settled: false, minutes: 200)
    private static let pepperPlans = thread("demo-pepper-plans", "Compare the plan names", project: "Pepper", status: .waitingForAnswer, settled: false, minutes: 18)
    private static let clawdeAsksSteve = thread("demo-steve-from-clawde", "Check the button labels", project: "Steve Pawsniak", minutes: 60)
    private static let steveAsksClawde = thread("demo-clawde-from-steve", "Steve Pawsniak asked about fonts", project: "Clawde", minutes: 40)
    private static let pepperAsksSteve = thread("demo-steve-from-pepper", "Plan names for the pricing page", project: "Steve Pawsniak", minutes: 25)

    static let threads: [AgentThread] = [
        clawdeMain,
        steveFonts,
        pepperPlans,
        clawdeAsksSteve,
        steveAsksClawde,
        pepperAsksSteve,
        thread("demo-steve-copy", "Steve Pawsniak: Rewrite the pricing copy", project: "site", settled: false, minutes: 12, pullRequest: ThreadPullRequest(number: 12, state: "open")),
        thread("demo-steve-yesterday", "Shrink the logo on small screens", project: "Steve Pawsniak", minutes: 1_500, pullRequest: ThreadPullRequest(number: 9, state: "merged")),
        thread("demo-clawde-menu", "Clawde: Add a menu item for the new window", project: "site", status: .waitingForApproval, settled: false, minutes: 8),
        thread("demo-clawde-failed", "Clawde: Redraw the app icon", project: "Clawde", status: .failed, settled: false, minutes: 130, lastRunID: "demo-clawde-failed-run"),
        thread("demo-pepper-unknown", "Sum up the plan comparison", project: "Pepper", minutes: 300),
        talk("demo-shades-plans", "Which plan is cheapest here?", minutes: 30),
        talk("demo-shades-fonts", "Can you compare pixel fonts for the site?", minutes: 70),
    ]

    static let schedules = [
        ScheduledTask(
            id: "demo-routine-copy",
            title: "Check the pricing copy",
            projectID: "demo-steve",
            projectPath: Demo.kittens[0].folder,
            enabled: true,
            schedule: .interval(everyMs: 4 * 3_600_000),
            threadID: "demo-steve-copy",
            nextRunAt: now.addingTimeInterval(40 * 60),
            lastRunAt: ago(minutes: 200),
            lastRunStatus: .succeeded,
            machine: .mac
        ),
        ScheduledTask(
            id: "demo-routine-picks",
            title: "Morning design review",
            projectID: "demo-steve-server",
            projectPath: Demo.kittens[0].folder,
            enabled: true,
            schedule: .fixedTime(timeOfDay: "08:30", weekdays: [1, 2, 3, 4, 5]),
            threadID: "demo-steve-fonts",
            nextRunAt: now.addingTimeInterval(3 * 3_600),
            lastRunAt: ago(minutes: 600),
            lastRunStatus: .succeeded,
            machine: .server
        ),
        ScheduledTask(
            id: "demo-routine-pepper",
            title: "Daily plan check",
            projectID: "demo-pepper",
            projectPath: Demo.kittens[1].folder,
            enabled: false,
            schedule: .fixedTime(timeOfDay: "09:00", weekdays: nil),
            threadID: "demo-pepper-unknown",
            nextRunAt: nil,
            lastRunAt: ago(minutes: 6 * 24 * 60),
            lastRunStatus: .succeeded,
            machine: .mac
        ),
        ScheduledTask(
            id: "demo-routine-clawde",
            title: "Check icon build",
            projectID: "demo-clawde",
            projectPath: Demo.kittens[2].folder,
            enabled: true,
            schedule: .interval(everyMs: 6 * 3_600_000),
            threadID: "demo-clawde-failed",
            nextRunAt: now.addingTimeInterval(2 * 3_600),
            lastRunAt: ago(minutes: 130),
            lastRunStatus: .succeeded,
            machine: .server
        ),
    ]

    static let talks: Set<String> = Set(threads.filter { $0.projectPath == routerFolder }.map(\.id))

    static let shadesRoutes: [ShadesRoute] = [
        ShadesRoute(
            id: "demo-route-1",
            asked: "Which plan is cheapest here?",
            at: ago(minutes: 34),
            updatedAt: ago(minutes: 34),
            kind: .answered,
            answer: "Starter, at $8 a month. It leaves out the shared projects that Pro has.",
            talkThreadID: "demo-shades-plans"
        ),
        ShadesRoute(
            id: "demo-route-2",
            asked: "Rewrite the pricing copy so the starter tier feels clearer",
            at: ago(minutes: 14),
            updatedAt: ago(minutes: 13),
            kind: .kitten,
            kittenID: Demo.kittens[0].id,
            kittenName: Demo.kittens[0].name,
            threadID: "demo-steve-copy",
            threadTitle: "Rewrite the pricing copy"
        ),
        ShadesRoute(
            id: "demo-route-3",
            asked: "Compare the plan names before we publish",
            at: ago(minutes: 6),
            updatedAt: ago(minutes: 6),
            kind: .session,
            kittenID: Demo.kittens[1].id,
            kittenName: Demo.kittens[1].name,
            threadID: pepperPlans.id,
            threadTitle: pepperPlans.title
        ),
    ]

    static func priorities(for kittens: [Kitten]) -> Priorities {
        let files = [
            Demo.kittens[0].id: """
            # Backlog

            ## Doing

            ## Next
            - 2026-11-10 · Lighter heading font · "the headings feel heavy, try something lighter when there's time" · thread demo-steve-fonts
            - 2026-11-11 · A dark pricing page · "could the pricing page have a dark version too" · thread demo-steve-dark

            ## Later
            - 2026-11-12 · Lift the plan cards on hover · "nice to have, not urgent" · thread demo-steve-cards
            """,
            Demo.kittens[1].id: """
            ## Doing
            - 2026-11-12 · Sum up the plan comparison · "which plan is the better deal" · thread demo-pepper-unknown
            """,
            Demo.kittens[2].id: """
            ## Doing
            - 2026-11-12 · Tidy the settings panel · "the settings panel is getting long" · thread demo-clawde-main

            ## Next
            Only lines starting with a dash are items.
            - Sort out the menu items
            """,
        ]
        let listed = Set(kittens.map(\.id))
        return Priorities(
            focus: Priorities.focus(in: "## Right now\n\n**Focus: the pricing page launch, until Friday, 3 PM**\n"),
            backlogs: files.filter { listed.contains($0.key) }.mapValues(Backlog.init(reading:))
        )
    }

    static let waiting = Waiting(
        approvals: [ApprovalRequest(id: "demo-approve", threadID: "demo-clawde-menu", threadTitle: "Clawde: Add a menu item for the new window", kind: .command, summary: "Run: swift test", createdAt: ago(minutes: 3))],
        questions: [AgentQuestion(
            id: "demo-ask",
            threadID: pepperPlans.id,
            threadTitle: pepperPlans.title,
            text: "Which plan name should lead the page?",
            options: ["Starter", "Basic", "Keep both"],
            form: AnswerForm(parts: [AnswerForm.Part(key: "plan", text: "Which plan name should lead the page?", options: ["Starter", "Basic", "Keep both"], values: ["Starter", "Basic", "Keep both"], takesOwnWords: true)])
        )],
        owners: ["demo-approve": "/demo/clawde", "demo-ask": "/demo/pepper"],
        reports: [
            InboxEntry(id: "demo-decision", kind: .decision, text: "The settings panel change is merged. Say ship it to install it.", threadID: clawdeMain.id, threadTitle: clawdeMain.title, at: ago(minutes: 90)),
            InboxEntry(id: "demo-shipped", kind: .shipped, text: "Shipped the smaller logo on small screens.", threadID: "demo-steve-yesterday", threadTitle: "Shrink the logo on small screens", at: ago(minutes: 1_400)),
        ],
        shadesWork: [thread("demo-shades-font", "Find a free pixel font for the logo", project: nil, status: .running, settled: false, minutes: 4)]
    )

    private static func exchange(
        _ id: String,
        asker: Exchange.Asker = .you,
        minutes: Double,
        ask: String? = nil,
        reply: String? = nil,
        repliedMinutes: Double? = nil,
        notes: Int = 0,
        failure: String? = nil,
        files: [ExchangeFile] = []
    ) -> Exchange {
        Exchange(
            id: id,
            asker: asker,
            askedAt: ago(minutes: minutes),
            ask: ask,
            reply: reply,
            repliedAt: repliedMinutes.map(ago(minutes:)),
            earlierNotes: notes,
            failure: failure,
            files: files
        )
    }

    static let runs: [String: [RunWork]] = [
        "demo-tidy": [RunWork(
            id: "demo-tidy-run",
            exchangeID: "tidy-1",
            startedAt: ago(minutes: 41),
            movedAt: now,
            taken: [.command: 18, .edit: 7, .read: 9, .search: 3],
            latest: RunWork.Latest(kind: .command, since: ago(minutes: 2)),
            checklist: [
                RunWork.ListedStep("Read the pricing page", state: .done),
                RunWork.ListedStep("Move the plans onto the new grid", state: .done),
                RunWork.ListedStep("Check the checkout button on small screens", state: .underWay, since: ago(minutes: 12)),
                RunWork.ListedStep("Shorten the FAQ", state: .waiting),
                RunWork.ListedStep("Run the tests", state: .waiting),
                RunWork.ListedStep("Open a pull request", state: .waiting),
            ]
        )],
        "demo-research": [RunWork(
            id: "demo-research-run",
            exchangeID: "demo-research-ask",
            startedAt: ago(minutes: 9),
            movedAt: now,
            taken: [.search: 6, .read: 4],
            latest: RunWork.Latest(kind: .search, inARow: 3, since: ago(minutes: 4))
        )],
    ]

    static let sentPicture = "demo-attachment-logo"
    static let sentJSON = "demo-attachment-tokens"
    static let folderPicture = (thread: "demo-steve-yesterday", path: "screenshots/logo-480.png")

    static let alsoSent = "Keep the FAQ as it is for now."

    static var alsoSentEcho: ChannelMessage {
        ChannelMessage(exchangeID: "demo-also-sent", kind: .ask, speaker: .you, text: alsoSent, at: ago(minutes: 8), threadID: "demo-steve-copy", threadTitle: "Rewrite the pricing copy")
    }

    static let transcripts: [String: [Exchange]] = [
        "demo-morning": [
            exchange(
                "morning-1",
                asker: .schedule,
                minutes: 1,
                ask: "Check the app's packages for updates, as you do every morning.",
                reply: "Two packages have updates, and the tests pass with both. They're on a branch. Should I merge it?",
                repliedMinutes: 0
            ),
        ],
        "demo-tidy": [
            exchange(
                "tidy-1",
                minutes: 6,
                ask: "The pricing page feels cramped on a laptop. Can you tidy it up?",
                reply: "Moved the plans onto the new grid. Now checking the checkout button on small screens.",
                repliedMinutes: 2,
                notes: 1
            ),
        ],
        "demo-steve-yesterday": [
            exchange(
                "logo-1",
                minutes: 1_520,
                ask: "The logo wraps onto two lines on my phone.",
                reply: """
                Fixed. The logo now shrinks below 480 points, and it's in pull request 9.

                ![The logo at 480 points](screenshots/logo-480.png)

                ![How it looked before](https://example.com/logo-before.png)
                """,
                repliedMinutes: 1_500,
                files: [ExchangeFile(name: "logo on my phone.png", attachmentID: sentPicture)]
            ),
        ],
        "demo-steve-fonts": [
            exchange(
                "fonts-1",
                minutes: 220,
                ask: "Which pixel font should the headings use?",
                reply: "I'd use **Silkscreen**. It stays readable at 12 points, and it has a bold cut. *Press Start 2P* is wider than the column.",
                repliedMinutes: 200,
                files: [ExchangeFile(name: "theme-tokens.json", attachmentID: sentJSON, mimeType: "application/json", byteCount: 256)]
            ),
            exchange(
                "fonts-2",
                minutes: 198,
                ask: "What about the body text?",
                reply: """
                Keep the system font there. Pixel fonts are hard to read in paragraphs.

                Saved the full specimen in [font-spec.pdf](outputs/font-spec.pdf), the metrics table in `outputs/metrics.csv`, and the rationale in `outputs/notes.md`.
                """,
                repliedMinutes: 196
            ),
        ],
        "demo-steve-copy": [
            exchange(
                "copy-1",
                minutes: 30,
                ask: "Rewrite the pricing copy so it sounds like a person wrote it.",
                reply: """
                Done. I went through each plan and rewrote it in plain words. Here's what changed.

                **Free** now says what you get, instead of what you don't. The line about "limited seats" is gone.

                **Pro** leads with the thing most people buy it for, which is sharing a project with someone else. The old heading was `Unlock collaboration`, and the new one is `Work on it together`.

                **Team** no longer has a paragraph on billing. That moved to [the billing page](https://example.com/billing), where people actually look for it.

                I also shortened the comparison table. It had eleven rows, and four of them said the same thing in different words.

                The button labels all say what happens next now, so Start free trial replaces Get started.

                Nothing else on the page changed, and I checked it at every width the site supports.

                The headings still use the system font, because the font question hasn't been settled. Once it has, that's a one line change.

                I left the testimonials alone. They're real quotes, so rewriting them isn't my call.

                The tests pass, and the preview looks right in both light and dark.

                It's in pull request 12, waiting for you to say "ship it". There's nothing else I need from you.

                One thing for later: the FAQ repeats some of the same promises, and it could use the same treatment.

                If you'd like that done too, say so and I'll start a new thread for it.

                I also noticed the page takes a while to load on a slow connection, which comes from the large hero image. That's a separate change, so I haven't touched it.
                """,
                repliedMinutes: 12,
                notes: 2
            ),
            exchange(
                "copy-2",
                asker: .agent(threadID: clawdeMain.id),
                minutes: 10,
                ask: "Does the new copy still match the settings panel's wording?",
                reply: "It does. Both say Start free trial now.",
                repliedMinutes: 9
            ),
            exchange("copy-3", minutes: 8, ask: alsoSent, reply: "Will do. I've left the FAQ alone.", repliedMinutes: 7),
        ],
        "demo-steve-from-clawde": [
            exchange(
                "labels-1",
                asker: .agent(threadID: clawdeMain.id),
                minutes: 70,
                ask: "Could you check that the button labels on the pricing page still fit after the font change?",
                reply: "They fit. The longest is Start free trial, and it has 12 points to spare.",
                repliedMinutes: 60
            ),
        ],
        "demo-clawde-from-steve": [
            exchange(
                "fonts-question",
                asker: .agent(threadID: steveFonts.id),
                minutes: 45,
                ask: "Is there a rule about which fonts can ship with the app?",
                reply: "Only that they're permissively licensed. Silkscreen is fine.",
                repliedMinutes: 40
            ),
        ],
        "demo-steve-from-pepper": [
            exchange(
                "plans-1",
                asker: .agent(threadID: pepperPlans.id),
                minutes: 28,
                ask: "Are the plan names on the pricing page final?",
                reply: "Yes. Free, Pro and Team.",
                repliedMinutes: 25
            ),
        ],
        "demo-pepper-plans": [
            exchange(
                "plans-2",
                minutes: 20,
                ask: "Compare our plan names with what other sites call theirs.",
                reply: "Nearly everyone uses Free and Pro. Should I look at the top tier as well?",
                repliedMinutes: 18
            ),
        ],
        "demo-pepper-unknown": [
            exchange(
                "unknown-1",
                asker: .agent(threadID: nil),
                minutes: 310,
                ask: "Please sum up the plan comparison in two lines.",
                reply: "Free and Pro are standard. Team is called Business about half the time.",
                repliedMinutes: 300
            ),
        ],
        "demo-clawde-menu": [
            exchange(
                "menu-1",
                asker: .agent(threadID: clawdeMain.id),
                minutes: 20,
                ask: "A long brief that only matters to Clawde itself, so it never gets a row.",
                reply: "The menu item is in, after Kittens. It's on a branch, with the tests passing.",
                repliedMinutes: 8
            ),
        ],
        "demo-clawde-main": [
            exchange(
                "settings-1",
                minutes: 100,
                ask: "The settings panel looks crowded. Can you space it out?",
                reply: """
                Spaced it out and lined up the labels. That one's merged: https://github.com/example/kittens/pull/31

                - Each group has more room above it
                - The labels line up on one edge
                  - including the ones beside a switch

                | Setting | Before | After |
                | --- | --- | --- |
                | Gap between groups | 4 pt | 12 pt |
                | Label width | ragged | 140 pt |

                To see it in the demo:

                ```
                swift run shades --demo
                ```
                """,
                repliedMinutes: 95
            ),
        ],
        "demo-shades-plans": [
            exchange("plans-1", minutes: 34, ask: "Which plan is cheapest here?", reply: "Starter, at $8 a month. It leaves out the shared projects that Pro has.", repliedMinutes: 34),
            exchange("plans-2", minutes: 31, ask: "Can the headings on this page use a pixel font?", reply: "\(Prompts.kittenMarker) 1", repliedMinutes: 30),
        ],
        "demo-shades-fonts": [
            exchange("fonts-1", minutes: 72, ask: "Can you compare pixel fonts for the site?", reply: "\(Prompts.handoffMarker) Compare pixel fonts for the site's headings", repliedMinutes: 70),
        ],
        "demo-clawde-failed": [
            exchange(
                "icon-1",
                minutes: 135,
                ask: "Redraw the app icon from the cat's art.",
                failure: "The script stopped because the image folder wasn't there."
            ),
        ],
    ]
}
