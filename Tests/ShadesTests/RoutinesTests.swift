import AppKit
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class RoutinesTests: XCTestCase {
    private let steve = Kitten(name: "Steve Pawsniak", role: "Jobs", covers: "", folder: "/Users/someone/kittens/steve", runsOn: .server)
    private let pepper = Kitten(name: "Pepper", role: "Money", covers: "", folder: "/Users/someone/kittens/pepper")
    private let clawde = Kitten(name: "Clawde", role: "Code", covers: "", folder: "/Users/someone/kittens/clawde")
    private let now = Date(timeIntervalSince1970: 1_795_723_200)

    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    private func host(_ book: ChannelBook, size: NSSize = ChannelsWindow.size) -> (KeyWindow, ChannelsView) {
        let window = KeyWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = ChannelsView(frame: NSRect(origin: .zero, size: size))
        view.routinesPage.now = { [now] in now }
        view.kittenPage.now = { [now] in now }
        window.contentView = view
        window.setContentSize(size)
        view.show(book)
        view.layoutSubtreeIfNeeded()
        return (window, view)
    }

    private func press(_ control: NSView, in view: NSView, file: StaticString = #filePath, line: UInt = #line) throws {
        view.layoutSubtreeIfNeeded()
        let hit = try Press.hit(control, file: file, line: line)
        XCTAssertTrue(hit === control || hit.isDescendant(of: control), "hit lands on \(type(of: control))", file: file, line: line)
        try Press.click(control, file: file, line: line)
        view.layoutSubtreeIfNeeded()
    }

    private func makeBook(
        threads: [AgentThread],
        schedules: [ScheduledTask],
        withShades: Set<String> = [],
        catsWork: Set<String> = []
    ) -> ChannelBook {
        let transcripts = Dictionary(uniqueKeysWithValues: threads.map { thread in
            (thread.id, [Exchange(id: "\(thread.id)-e", asker: .schedule, askedAt: thread.updatedAt, ask: "Run", reply: "Report", repliedAt: thread.updatedAt)])
        })
        return ChannelBook.build(
            kittens: [steve, pepper, clawde],
            threads: threads,
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            withShades: withShades,
            catsWork: catsWork,
            record: WorkRecord(schedules: schedules),
            now: now
        )
    }

    func testBothMachinesResolvesServerPathsAndRoutesToggleAndRunNowByMachine() async throws {
        let mac = FakeBackend()
        mac.projects = [steve.folder: "mac-steve", pepper.folder: "mac-pepper"]
        mac.repositories = [steve.folder: "github.com/someone/kitten-steve"]
        let server = FakeBackend()
        server.projects = ["/home/someone/kittens/steve": "server-steve"]
        server.repositories = ["/home/someone/kittens/steve": "github.com/someone/kitten-steve"]
        let both = BothMachines(mac: mac, server: server)

        let macTask = ScheduledTask(
            id: "mac-1",
            title: "Pepper check",
            projectID: "mac-pepper",
            projectPath: pepper.folder,
            enabled: true,
            schedule: .interval(everyMs: 3_600_000),
            threadID: "t-mac",
            machine: .mac
        )
        let serverTask = ScheduledTask(
            id: "srv-1",
            title: "Steve picks",
            projectID: "server-steve",
            projectPath: "/home/someone/kittens/steve",
            enabled: true,
            schedule: .fixedTime(timeOfDay: "08:30", weekdays: [1, 2, 3, 4, 5]),
            threadID: "t-srv",
            machine: .mac
        )
        mac.scheduled = [macTask]
        server.scheduled = [serverTask]

        _ = await both.scheduledTasks()
        await until { both.hasServerScheduledTasks }
        let mergedList = await both.scheduledTasks()
        let merged = try XCTUnwrap(mergedList)
        XCTAssertEqual(merged.count, 2)
        let mergedServer = try XCTUnwrap(merged.first { $0.id == "srv-1" })
        XCTAssertEqual(mergedServer.machine, .server)
        XCTAssertEqual(mergedServer.projectPath, steve.folder)

        let toggledServer = try await both.setScheduledTaskEnabled(id: "srv-1", enabled: false, on: .server)
        XCTAssertFalse(toggledServer.enabled)
        XCTAssertEqual(toggledServer.machine, .server)
        XCTAssertEqual(toggledServer.projectPath, steve.folder)
        XCTAssertEqual(server.scheduledToggled.map(\.id), ["srv-1"])
        XCTAssertEqual(server.scheduledToggled.map(\.enabled), [false])
        XCTAssertTrue(mac.scheduledToggled.isEmpty)

        let ranMac = try await both.runScheduledTaskNow(id: "mac-1", on: .mac)
        XCTAssertEqual(ranMac.machine, .mac)
        XCTAssertEqual(mac.scheduledRan.map(\.id), ["mac-1"])
        XCTAssertTrue(server.scheduledRan.isEmpty)

        let ranServer = try await both.runScheduledTaskNow(id: "srv-1", on: .server)
        XCTAssertEqual(ranServer.machine, .server)
        XCTAssertEqual(server.scheduledRan.map(\.id), ["srv-1"])

        server.scheduledActionError = URLError(.cannotConnectToHost)
        do {
            _ = try await both.setScheduledTaskEnabled(id: "srv-1", enabled: true, on: .server)
            XCTFail("expected server error")
        } catch {
            XCTAssertEqual(error.localizedDescription, CatWords.serverOutOfReach)
        }
        XCTAssertTrue(mac.scheduledToggled.isEmpty)
    }

    func testRoutineBoardDerivesRealStatusFromBoundThreadAndGroupsAcrossMachines() throws {
        let runningThread = AgentThread(id: "t-run", title: "Steve Pawsniak: Job picks", projectTitle: "Steve", status: .running, model: "m", updatedAt: now, projectPath: steve.folder)
        let failedThread = AgentThread(id: "t-fail", title: "Clawde: Nightly check", projectTitle: "Clawde", status: .failed, model: "m", updatedAt: now.addingTimeInterval(-7_200), projectPath: clawde.folder, lastRunEndedAt: now.addingTimeInterval(-7_200))
        let pausedThread = AgentThread(id: "t-paused", title: "Pepper: Weekly review", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: now.addingTimeInterval(-6 * 86_400), projectPath: pepper.folder, lastRunEndedAt: now.addingTimeInterval(-6 * 86_400))

        let schedules = [
            ScheduledTask(id: "r-run", title: "Job picks", projectID: "p-s", projectPath: steve.folder, enabled: true, schedule: .fixedTime(timeOfDay: "08:30", weekdays: [1, 2, 3, 4, 5]), threadID: "t-run", nextRunAt: now.addingTimeInterval(3_600), lastRunStatus: .succeeded, machine: .server),
            ScheduledTask(id: "r-fail", title: "Nightly check", projectID: "p-c", projectPath: clawde.folder, enabled: true, schedule: .interval(everyMs: 14_400_000), threadID: "t-fail", nextRunAt: now.addingTimeInterval(3_600), lastRunStatus: .succeeded, machine: .mac),
            ScheduledTask(id: "r-paused", title: "Weekly review", projectID: "p-p", projectPath: pepper.folder, enabled: false, schedule: .fixedTime(timeOfDay: "09:00", weekdays: nil), threadID: "t-paused", nextRunAt: nil, lastRunAt: now.addingTimeInterval(-6 * 86_400), lastRunStatus: .succeeded, machine: .mac),
            ScheduledTask(id: "r-other", title: "Personal timer", projectID: "p-private", projectPath: "/Users/someone/private", enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: nil, nextRunAt: now.addingTimeInterval(1_800), machine: .mac),
        ]

        let book = makeBook(threads: [runningThread, failedThread, pausedThread], schedules: schedules)
        let groups = RoutineBoard.groups(in: book, now: now)
        XCTAssertEqual(groups.map(\.title), ["Steve Pawsniak", "Pepper", "Clawde", CatWords.routinesOther])

        let runEntry = try XCTUnwrap(groups[0].entries.first)
        XCTAssertEqual(runEntry.state, .running)
        XCTAssertTrue(runEntry.statusLine.contains("Running now"))
        XCTAssertTrue(runEntry.statusLine.contains("server"))
        XCTAssertFalse(runEntry.canRunNow)

        let pausedEntry = try XCTUnwrap(groups[1].entries.first)
        XCTAssertEqual(pausedEntry.state, .paused)
        XCTAssertTrue(pausedEntry.statusLine.contains("Paused"))
        XCTAssertTrue(pausedEntry.statusLine.contains("last ran 6d ago"))
        XCTAssertTrue(pausedEntry.statusLine.contains("Mac"))

        let failEntry = try XCTUnwrap(groups[2].entries.first)
        XCTAssertEqual(failEntry.state, .warning, "bound thread failed status overrides T3 lastRunStatus succeeded")
        XCTAssertTrue(failEntry.statusLine.contains("Last run failed"))
        XCTAssertTrue(failEntry.statusLine.contains("2h ago"))

        let phoneGroups = RoutineBoard.forPhone(in: book, now: now)
        XCTAssertEqual(phoneGroups.map(\.title), ["Steve Pawsniak", "Pepper", "Clawde"], "non-kitten / private folder routines never reach the phone")
    }

    func testRoutinesPageHitTestClickAndKeyboardControlsRouteToRightMachineAndOpenThread() throws {
        let steveThread = AgentThread(id: "t-steve", title: "Steve Pawsniak: Morning picks", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: steve.folder)
        let pepperThread = AgentThread(id: "t-pepper", title: "Pepper: Budget check", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: now, projectPath: pepper.folder)
        let schedules = [
            ScheduledTask(id: "srv-routine", title: "Morning picks", projectID: "p-s", projectPath: steve.folder, enabled: true, schedule: .fixedTime(timeOfDay: "08:30", weekdays: [1, 2, 3, 4, 5]), threadID: "t-steve", nextRunAt: now.addingTimeInterval(7_200), machine: .server),
            ScheduledTask(id: "mac-routine", title: "Budget check", projectID: "p-p", projectPath: pepper.folder, enabled: false, schedule: .interval(everyMs: 3_600_000), threadID: "t-pepper", nextRunAt: nil, lastRunAt: now.addingTimeInterval(-86_400), machine: .mac),
        ]
        let book = makeBook(threads: [steveThread, pepperThread], schedules: schedules)
        let (window, view) = host(book)
        Press.keyWindow = window
        defer { Press.keyWindow = nil }

        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }

        let stripBtn = try XCTUnwrap(view.strip.customButtons[ChannelsView.routinesSectionID])
        try press(stripBtn, in: view)
        XCTAssertEqual(view.activeCustomSection, ChannelsView.routinesSectionID)
        XCTAssertTrue(view.customPage === view.routinesPage)
        XCTAssertEqual(view.routinesPage.groupHeaders.map(\.group.title), ["Steve Pawsniak", "Pepper"])
        XCTAssertEqual(view.routinesPage.routineRows.count, 2)

        let serverRow = view.routinesPage.routineRows[0]
        let macRow = view.routinesPage.routineRows[1]

        try press(serverRow.toggleSwitch, in: view)
        XCTAssertTrue(actions.contains(.setRoutineEnabled(id: "srv-routine", enabled: false, machine: .server)))

        try press(serverRow.runNowButton, in: view)
        XCTAssertTrue(actions.contains(.runRoutineNow(id: "srv-routine", machine: .server)))

        try Press.key(" ", keyCode: 49, on: macRow.toggleSwitch)
        XCTAssertTrue(actions.contains(.setRoutineEnabled(id: "mac-routine", enabled: true, machine: .mac)))

        try Press.key(" ", keyCode: 49, on: macRow.runNowButton)
        XCTAssertTrue(actions.contains(.runRoutineNow(id: "mac-routine", machine: .mac)))

        try press(serverRow.linkControl, in: view)
        XCTAssertNil(view.activeCustomSection)
        XCTAssertNil(view.customPage)
        XCTAssertEqual(view.selection, .thread("t-steve", in: .channel(.of(steve))))

        try press(stripBtn, in: view)
        let macLink = try XCTUnwrap(view.routinesPage.routineRows.first { $0.entry.task.id == "mac-routine" }?.linkControl)
        try Press.key(" ", keyCode: 49, on: macLink)
        XCTAssertEqual(view.selection, .thread("t-pepper", in: .channel(.of(pepper))))
    }

    func testKittenPageShowsUpToFiveRoutinesWithControlsAndAllRoutinesLink() throws {
        let threads = (1...6).map { index in
            AgentThread(id: "t-\(index)", title: "Routine \(index)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: steve.folder)
        }
        let schedules = (1...6).map { index in
            ScheduledTask(id: "r-\(index)", title: "Routine \(index)", projectID: "p-s", projectPath: steve.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: "t-\(index)", nextRunAt: now.addingTimeInterval(Double(index) * 600), machine: .server)
        }
        let book = makeBook(threads: threads, schedules: schedules)
        let (window, view) = host(book)
        Press.keyWindow = window
        defer { Press.keyWindow = nil }

        var actions: [MessagesAction] = []
        view.onAction = { actions.append($0) }
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.kittenPage.routineRows.count, RoutineBoard.kittenPageLimit)
        let firstRow = try XCTUnwrap(view.kittenPage.routineRows.first)
        try press(firstRow.toggleSwitch, in: view)
        XCTAssertTrue(actions.contains(.setRoutineEnabled(id: "r-1", enabled: false, machine: .server)))

        try press(firstRow.runNowButton, in: view)
        XCTAssertTrue(actions.contains(.runRoutineNow(id: "r-1", machine: .server)))

        let allButton = try XCTUnwrap(view.kittenPage.allRoutinesButton)
        XCTAssertEqual(allButton.accessibilityLabel(), CatWords.allRoutines(6))
        try press(allButton, in: view)
        XCTAssertEqual(view.activeCustomSection, ChannelsView.routinesSectionID)
        XCTAssertTrue(view.customPage === view.routinesPage)
        XCTAssertEqual(view.routinesPage.routineRows.count, 6)
    }

    func testANewAgeOnAKittensPageLeavesTheKeyboardWhereItIs() throws {
        QuietFocus.fullKeyboardAccess = { true }
        defer { QuietFocus.fullKeyboardAccess = { NSApplication.shared.isFullKeyboardAccessEnabled } }
        let picks = AgentThread(id: "t-picks", title: "Morning picks", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: steve.folder)
        let task = ScheduledTask(id: "r-picks", title: "Morning picks", projectID: "p-s", projectPath: steve.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: picks.id, nextRunAt: now.addingTimeInterval(1800), machine: .server)
        let (window, view) = host(makeBook(threads: [picks], schedules: [task]))
        let page = view.kittenPage
        var clock = now
        page.now = { clock }
        view.select(.channel(.of(steve)))
        view.layoutSubtreeIfNeeded()

        let routine = try XCTUnwrap(page.routineRows.first)
        let recent = try XCTUnwrap(page.recentRows.first)
        let steps: [(control: NSView, next: String, age: String)] = [
            (routine.toggleSwitch, "next in 25m", "5m"),
            (routine.linkControl, "next in 20m", "10m"),
            (recent, "next in 15m", "15m"),
        ]
        for step in steps {
            XCTAssertTrue(window.makeFirstResponder(step.control))
            clock += 300
            page.refreshTimes()
            let line = page.routineRows.first?.entry.statusLine ?? ""
            XCTAssertTrue(line.contains(step.next), line)
            XCTAssertEqual(page.routineRows.first?.linkControl.accessibilityLabel(), "Morning picks, \(line)")
            XCTAssertEqual(page.recentRows.first?.content.age, step.age)
            XCTAssertTrue(window.firstResponder === step.control, "the keyboard stays on \(type(of: step.control))")
        }

        routine.toggleSwitch.isOn = false
        clock += 300
        page.refreshTimes()
        XCTAssertEqual(page.routineRows.first?.toggleSwitch.isOn, true, "a pause T3 never took doesn't stay on the switch")
    }

    func testAppControllerEndToEndRoutineToggleAndRunNowHitFakeBackendAndUpdateBook() async throws {
        let mac = FakeBackend()
        let server = FakeBackend()
        let both = BothMachines(mac: mac, server: server)
        mac.projects = [steve.folder: "mac-steve", pepper.folder: "mac-pepper"]
        mac.repositories = [steve.folder: "github.com/someone/kitten-steve"]
        server.projects = ["/home/someone/kittens/steve": "server-steve"]
        server.repositories = ["/home/someone/kittens/steve": "github.com/someone/kitten-steve"]

        let macTask = ScheduledTask(id: "mac-1", title: "Budget check", projectID: "mac-pepper", projectPath: pepper.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: .mac)
        let srvTask = ScheduledTask(id: "srv-1", title: "Morning picks", projectID: "server-steve", projectPath: "/home/someone/kittens/steve", enabled: true, schedule: .fixedTime(timeOfDay: "08:30", weekdays: nil), threadID: nil, machine: .mac)
        mac.scheduled = [macTask]
        server.scheduled = [srvTask]
        mac.listed = []
        server.listed = []

        let log = Log()
        let stage = FakeStage(log: log)
        let controller = AppController(
            dependencies: AppDependencies(
                backend: both,
                server: both,
                context: FakeContext(log: log),
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: Settings(),
                saveSettings: { _ in },
                kittens: { [self.steve, self.pepper] }
            ),
            stage: stage,
            now: { self.now }
        )
        controller.channelsPressed()
        await until { both.hasServerScheduledTasks }
        controller.messagesAction(.setRoutineEnabled(id: "srv-1", enabled: false, machine: .server))
        await until { server.scheduledToggled.count == 1 }
        XCTAssertEqual(server.scheduledToggled.first?.id, "srv-1")
        XCTAssertEqual(server.scheduledToggled.first?.enabled, false)
        XCTAssertTrue(mac.scheduledToggled.isEmpty)

        controller.messagesAction(.runRoutineNow(id: "mac-1", machine: .mac))
        await until { mac.scheduledRan.count == 1 }
        XCTAssertEqual(mac.scheduledRan.first?.id, "mac-1")
        XCTAssertTrue(server.scheduledRan.isEmpty)
    }

    func testPhoneViewAndScriptRenderReadOnlyRoutinesAndNeverLeakPrivateOrCatFolders() throws {
        let steveThread = AgentThread(id: "t-steve", title: "Steve Pawsniak: Morning picks", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: steve.folder)
        let talkThread = AgentThread(id: "t-talk", title: "Shades talk", projectTitle: "Router", status: .completed, model: "m", updatedAt: now, projectPath: "/router")
        let schedules = [
            ScheduledTask(id: "srv-1", title: "Morning picks", projectID: "p-s", projectPath: steve.folder, enabled: true, schedule: .fixedTime(timeOfDay: "08:30", weekdays: [1, 2, 3, 4, 5]), threadID: "t-steve", nextRunAt: now.addingTimeInterval(3_600), machine: .server),
            ScheduledTask(id: "private-1", title: "Private sync", projectID: "p-priv", projectPath: "/Users/someone/private", enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: nil, machine: .mac),
            ScheduledTask(id: "talk-1", title: "Steve Pawsniak: Screen talk", projectID: "p-s", projectPath: steve.folder, enabled: true, schedule: .interval(everyMs: 3_600_000), threadID: "t-talk", machine: .mac),
        ]
        let book = makeBook(threads: [steveThread, talkThread], schedules: schedules, withShades: ["t-talk"])

        let homeView = PhoneView(PhonePlace(PhonePlace.home, in: book), in: book, now: now)
        XCTAssertTrue(homeView.places.contains { $0.key == PhonePlace.allRoutines && $0.title == CatWords.routinesTitle })

        let steveView = PhoneView(PhonePlace(PhonePlace.key(.channel(.of(steve))), in: book), in: book, now: now)
        XCTAssertEqual(steveView.routines?.label, "1 routine")
        XCTAssertEqual(steveView.routines?.open, PhonePlace.routines(of: steve.id))

        let routinesView = PhoneView(PhonePlace(PhonePlace.allRoutines, in: book), in: book, now: now)
        let routineRows = routinesView.rows.filter { $0.kind == "routine" }
        XCTAssertEqual(routineRows.map(\.title), ["Morning picks"], "private and router-talk routines are excluded")
        XCTAssertEqual(routineRows.first?.open, PhonePlace.key(.thread("t-steve", in: .channel(.of(steve)))))

        let phone = PhoneScript(at: PhonePlace.allRoutines)
        phone.mac = { request in
            switch request.path {
            case "/hello":
                return .status(204)
            case "/events":
                let requestedKey = request.query["key"] ?? PhonePlace.home
                let pv = PhoneView(PhonePlace(requestedKey, in: book), in: book, now: self.now)
                let data = (try? JSONEncoder().encode(pv)) ?? Data()
                return .stream(String(decoding: data, as: UTF8.self))
            default:
                return nil
            }
        }
        phone.settle()

        XCTAssertEqual(phone.read("document.querySelectorAll('.routine').length") as? Int, 1)
        XCTAssertEqual(phone.read("document.querySelector('.routine .name').textContent") as? String, "Morning picks")
        XCTAssertEqual(phone.read("document.querySelectorAll('.routine input, .routine [role=switch]').length") as? Int, 0, "phone routines view is strictly read-only")
        XCTAssertEqual(phone.read("document.body.innerText.includes('Private sync')") as? Bool, false)
        XCTAssertEqual(phone.read("document.body.innerText.includes('System timers')") as? Bool, true)

        _ = phone.read("document.querySelector('button.routine').click()")
        phone.settle()
        XCTAssertEqual(phone.read("key") as? String, PhonePlace.key(.thread("t-steve", in: .channel(.of(steve)))))
    }
}
