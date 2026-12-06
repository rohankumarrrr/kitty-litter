import AppKit
import Foundation
@testable import Shades
import ShadesCore
import XCTest

@MainActor
final class Wave2PerfBenchTests: XCTestCase {
    private func bench(_ name: String, rounds: Int = 7, _ body: () -> Int) {
        var samples: [Double] = []
        var work = 0
        for _ in 0..<rounds {
            let start = DispatchTime.now().uptimeNanoseconds
            work = body()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        }
        let sorted = samples.sorted()
        print(String(format: "BENCH %@ median=%.2fms min=%.2fms max=%.2fms n=%d work=%d", name, sorted[sorted.count / 2], sorted.first ?? 0, sorted.last ?? 0, sorted.count, work))
        XCTAssertGreaterThan(work, 0)
    }

    private func settle(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }

    private func realisticBook() -> ChannelBook {
        var threads = DemoBusy.threads
        let now = Date()
        let kittens = Demo.kittens
        let extraCount = max(0, 1200 - threads.count)
        for index in 0..<extraCount {
            let kitten = kittens[index % kittens.count]
            threads.append(AgentThread(
                id: "w2-extra-\(index)",
                title: "Extra thread \(index) on feature \(index % 20)",
                projectTitle: kitten.name,
                status: index % 40 == 0 ? .running : .completed,
                model: "claude-opus-5-5",
                updatedAt: now.addingTimeInterval(-Double(index) * 600),
                isSettled: index % 40 != 0,
                projectPath: kitten.folder
            ))
        }
        let talks = Set(threads.filter { $0.projectPath == DemoChannels.routerFolder }.map(\.id))
        var schedules: [ScheduledTask] = []
        for (kIndex, kitten) in kittens.enumerated() {
            for rIndex in 0..<4 {
                schedules.append(ScheduledTask(
                    id: "sched-\(kIndex)-\(rIndex)",
                    title: "\(kitten.name): Routine \(rIndex)",
                    projectID: "proj-\(kIndex)",
                    projectPath: kitten.folder,
                    enabled: true,
                    schedule: .interval(everyMs: 3_600_000),
                    threadID: nil,
                    nextRunAt: now.addingTimeInterval(1800),
                    lastRunAt: now.addingTimeInterval(-1800),
                    lastRunStatus: .succeeded
                ))
            }
        }
        let record = WorkRecord(schedules: schedules)
        var waiting = Waiting()
        waiting.approvals = (0..<4).map { index in
            let kitten = kittens[index % kittens.count]
            let threadID = threads.first(where: { $0.projectPath == kitten.folder })?.id ?? "t-\(index)"
            return ApprovalRequest(id: "appr-\(index)", threadID: threadID, threadTitle: "Approval \(index)", kind: .command, summary: "swift test --filter Suite\(index)", createdAt: now.addingTimeInterval(-Double(index + 1) * 120))
        }
        waiting.reports = (0..<6).map { index in
            let kitten = kittens[index % kittens.count]
            let threadID = threads.first(where: { $0.projectPath == kitten.folder })?.id ?? "t-\(index)"
            return InboxEntry(id: "rep-\(index)", kind: index < 3 ? .decision : .shipped, text: "Finished step **\(index)** and checked `swift test`.", threadID: threadID, threadTitle: "Report \(index)", at: now.addingTimeInterval(-Double(index + 1) * 300))
        }
        waiting.ideas = (0..<8).map { index in
            let kitten = kittens[index % kittens.count]
            let threadID = threads.first(where: { $0.projectPath == kitten.folder })?.id ?? "t-\(index)"
            return IdeaEntry(
                id: "idea-\(index)",
                idea: IdeaRequest(idea: "Optimize step \(index)", why: "Cuts latency on desktop.", size: "small"),
                threadID: threadID,
                threadTitle: "Idea thread \(index)",
                kittenID: kitten.id,
                at: now.addingTimeInterval(-Double(index + 1) * 600)
            )
        }
        return ChannelBook.build(
            kittens: kittens,
            threads: threads,
            transcripts: DemoBusy.transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: waiting,
            withShades: talks,
            record: record,
            now: now,
            said: { $0 }
        )
    }

    func testBenchmarkDesktopSwitchingAndRendering() {
        let book = realisticBook()
        let kittens = Demo.kittens
        let steve = kittens[0]
        let clawde = kittens.first(where: { $0.name == "Clawde" }) ?? kittens[1]
        let frame = NSRect(x: 0, y: 0, width: 1120, height: 860)

        bench("channels_view_init", rounds: 5) {
            let v = ChannelsView(frame: frame)
            return v.subviews.count
        }

        let window = ChannelsPanel()
        let view = ChannelsView(frame: frame)
        window.contentView = view
        window.setFrame(frame, display: false)
        view.show(book)
        settle(window)

        let settingsForm = SettingsForm(settings: Settings(), channels: kittens.map { SettingsForm.Channel(id: .of($0), title: $0.name) })
        let steveThreads = book.threads(in: .of(steve))
        let longThread = DemoBusy.longThread
        let otherThread = steveThreads.first(where: { $0 != longThread }) ?? longThread

        bench("switch_activity_from_kitten", rounds: 7) {
            view.select(.channel(.of(steve)))
            settle(window)
            let start = DispatchTime.now().uptimeNanoseconds
            view.select(.activity)
            settle(window)
            let _ = start
            return view.activityPage.boardViews.count + view.activityPage.progressRows.count
        }

        var activitySamples: [Double] = []
        var kittenSamples: [Double] = []
        var shadesSamples: [Double] = []
        var threadsPanelSamples: [Double] = []
        var threadSwitchSamples: [Double] = []
        var routinesSamples: [Double] = []
        var settingsSamples: [Double] = []
        var activityTickSamples: [Double] = []
        var kittenTickSamples: [Double] = []
        var threadsPanelTickSamples: [Double] = []

        for _ in 0..<7 {
            view.select(.channel(.of(steve)))
            settle(window)
            let t0 = DispatchTime.now().uptimeNanoseconds
            view.select(.activity)
            settle(window)
            activitySamples.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)

            let t1 = DispatchTime.now().uptimeNanoseconds
            view.select(.channel(.of(clawde)))
            settle(window)
            kittenSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t1) / 1_000_000)

            let t2 = DispatchTime.now().uptimeNanoseconds
            view.select(.channel(.shades))
            settle(window)
            shadesSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t2) / 1_000_000)

            let t3 = DispatchTime.now().uptimeNanoseconds
            view.select(.threads)
            settle(window)
            threadsPanelSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t3) / 1_000_000)

            view.open(thread: longThread, from: .channel(.of(steve)))
            settle(window)
            let t4 = DispatchTime.now().uptimeNanoseconds
            view.open(thread: otherThread, from: .channel(.of(steve)))
            settle(window)
            threadSwitchSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t4) / 1_000_000)
            view.closeThread()

            let t5 = DispatchTime.now().uptimeNanoseconds
            view.selectCustomSection(ChannelsView.routinesSectionID)
            settle(window)
            routinesSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t5) / 1_000_000)

            let t6 = DispatchTime.now().uptimeNanoseconds
            view.openSettings(settingsForm)
            settle(window)
            settingsSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t6) / 1_000_000)
            view.closeSettings()
            settle(window)

            view.select(.activity)
            settle(window)
            let t7 = DispatchTime.now().uptimeNanoseconds
            view.show(book)
            settle(window)
            activityTickSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t7) / 1_000_000)

            view.select(.channel(.of(steve)))
            settle(window)
            let t8 = DispatchTime.now().uptimeNanoseconds
            view.show(book)
            settle(window)
            kittenTickSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t8) / 1_000_000)

            view.select(.threads)
            settle(window)
            let t9 = DispatchTime.now().uptimeNanoseconds
            view.show(book)
            settle(window)
            threadsPanelTickSamples.append(Double(DispatchTime.now().uptimeNanoseconds - t9) / 1_000_000)
        }

        func report(_ name: String, _ samples: [Double]) {
            let s = samples.sorted()
            print(String(format: "BENCH %@ median=%.2fms min=%.2fms max=%.2fms n=%d", name, s[s.count / 2], s.first ?? 0, s.last ?? 0, s.count))
        }
        report("desktop_switch_activity", activitySamples)
        report("desktop_switch_kitten", kittenSamples)
        report("desktop_switch_shades", shadesSamples)
        report("desktop_switch_threads_panel", threadsPanelSamples)
        report("desktop_switch_thread_pane", threadSwitchSamples)
        report("desktop_switch_routines", routinesSamples)
        report("desktop_open_settings", settingsSamples)
        report("desktop_tick_activity_unchanged", activityTickSamples)
        report("desktop_tick_kitten_unchanged", kittenTickSamples)
        report("desktop_tick_threads_unchanged", threadsPanelTickSamples)

        let textSamples = (0..<40).map { index -> NSAttributedString in
            if index % 2 == 0 {
                return ChannelMarkdown.attributed("Summary \(index): checked **layout** and `ChannelTextBlock.fit` across widths.\n\n```swift\nlet x = \(index)\nprint(x)\n```", as: .reply)
            }
            return ChannelMarkdown.attributed("Short message \(index) with a couple of sentences to wrap cleanly across the reading column.", as: .reply)
        }
        bench("channel_text_block_fit_40", rounds: 7) {
            var total = 0
            for text in textSamples {
                let block = ChannelTextBlock(text)
                total += Int(block.fit(width: 680, maxLines: 30))
            }
            return total
        }

        let bubble = BubbleView(frame: .zero)
        let answer = DemoBench.longAnswer
        bench("bubble_view_long_update", rounds: 7) {
            _ = bubble.update(.reply(text: answer, done: true, threadID: nil, note: nil), keepingWidth: false, limitHeight: 400)
            return Int(bubble.frame.height)
        }

        let jump = JumpBoxView(frame: frame)
        jump.show(book, mode: .jump)
        bench("jump_box_filter_steve", rounds: 7) {
            jump.query = "steve"
            jump.layoutSubtreeIfNeeded()
            return jump.items.count
        }
    }

    func testProfileScrollAndSwitchBreakdown() {
        let now = Date()
        let steve = Kitten(name: "Steve", role: "Design", covers: "Design", folder: "/k/steve", project: "/p/app", color: 0x3b82f6)
        let clawde = Kitten(name: "Clawde", role: "Code", covers: "Code", folder: "/k/clawde", project: "/p/shades", color: 0x8b5cf6)
        let rich = DemoBench.longAnswer
        var threads: [AgentThread] = []
        var transcripts: [String: [Exchange]] = [:]
        let longID = "long-thread"
        threads.append(AgentThread(id: longID, title: "Long thread", projectTitle: "Steve", status: .completed, model: "m", updatedAt: now, projectPath: "/k/steve"))
        transcripts[longID] = (0..<150).map { i in
            let at = now.addingTimeInterval(Double(-1500 + i * 10))
            return Exchange(id: "l\(i)", asker: .you, askedAt: at, ask: "Question \(i) about the layout and rendering pipeline.", reply: i % 3 == 0 ? rich : "Checked item \(i) with **bold** and `inline code` details.\n\n- First point\n- Second point", repliedAt: at.addingTimeInterval(3))
        }
        for i in 0..<10 {
            let id = "rich-\(i)"
            let at = now.addingTimeInterval(Double(-200 - i * 10))
            threads.append(AgentThread(id: id, title: "Rich \(i)", projectTitle: "Steve", status: .completed, model: "m", updatedAt: at, projectPath: "/k/steve"))
            transcripts[id] = (0..<10).map { j in
                Exchange(id: "r\(i)-\(j)", asker: .you, askedAt: at.addingTimeInterval(Double(j)), ask: "Ask \(i)-\(j)", reply: rich, repliedAt: at.addingTimeInterval(Double(j) + 1))
            }
        }
        let book = ChannelBook.build(kittens: [steve, clawde], threads: threads, transcripts: transcripts, isReading: false, unreadable: 0, cantReachT3: false)
        let frame = NSRect(x: 0, y: 0, width: 1120, height: 860)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let view = ChannelsView(frame: frame)
        window.contentView = view
        view.show(book)
        view.select(.channel(.of(steve)))
        view.open(thread: longID, from: .channel(.of(steve)))
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()

        func breakdown(_ name: String, steps: Int, _ body: (Int) -> Void) {
            var workTimes: [Double] = []
            var layoutTimes: [Double] = []
            var displayTimes: [Double] = []
            var flushTimes: [Double] = []
            var totalTimes: [Double] = []
            for step in 0..<steps {
                let t0 = DispatchTime.now().uptimeNanoseconds
                body(step)
                let t1 = DispatchTime.now().uptimeNanoseconds
                window.contentView?.layoutSubtreeIfNeeded()
                let t2 = DispatchTime.now().uptimeNanoseconds
                window.displayIfNeeded()
                let t3 = DispatchTime.now().uptimeNanoseconds
                CATransaction.flush()
                let t4 = DispatchTime.now().uptimeNanoseconds
                workTimes.append(Double(t1 - t0) / 1_000_000)
                layoutTimes.append(Double(t2 - t1) / 1_000_000)
                displayTimes.append(Double(t3 - t2) / 1_000_000)
                flushTimes.append(Double(t4 - t3) / 1_000_000)
                totalTimes.append(Double(t4 - t0) / 1_000_000)
            }
            func med(_ a: [Double]) -> Double { let s = a.sorted(); return s[s.count / 2] }
            func p95(_ a: [Double]) -> Double { let s = a.sorted(); return s[min(s.count - 1, Int(Double(s.count) * 0.95))] }
            print(String(
                format: "PROFILE %@ total=%.2f(p95=%.2f) work=%.2f(p95=%.2f) layout=%.2f display=%.2f(p95=%.2f) flush=%.2f",
                name, med(totalTimes), p95(totalTimes), med(workTimes), p95(workTimes), med(layoutTimes), med(displayTimes), p95(displayTimes), med(flushTimes)
            ))
        }

        let pane = view.threadPane
        breakdown("scroll_up", steps: 120) { _ in
            pane.scrollOffset = max(pane.scrollOffset - 40, 0)
        }
        breakdown("scroll_down", steps: 120) { _ in
            pane.scrollOffset = min(pane.scrollOffset + 40, pane.bottomOffset)
        }
        breakdown("cold_switch_thread", steps: 10) { i in
            view.open(thread: "rich-\(i)", from: .channel(.of(steve)))
        }
        view.closeThread()
        view.select(.channel(.of(steve)))
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        view.viewWillStartLiveResize()
        let baseFrame = window.frame
        breakdown("resize_kitten_page", steps: 10) { i in
            var f = baseFrame
            f.size.width += CGFloat((i + 1) * 8)
            window.setFrame(f, display: false)
        }
        view.viewDidEndLiveResize()
    }
}
