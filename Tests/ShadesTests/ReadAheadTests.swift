import Foundation
@testable import Shades
import ShadesCore
import TestSupport
import XCTest

private final class HeldT3: AgentBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _threads: [AgentThread]?
    private var _asked: [String] = []
    private var _askedWhole: [String] = []
    private var _held: [(id: String, answer: CheckedContinuation<Bool, Never>)] = []
    private var _mostAtOnce = 0
    private var _readTwiceAtOnce: Set<String> = []

    init(_ threads: [AgentThread]) {
        _threads = threads
    }

    var threads: [AgentThread]? {
        get { lock.withLock { _threads } }
        set { lock.withLock { _threads = newValue } }
    }
    var asked: [String] { lock.withLock { _asked } }
    var askedWhole: [String] { lock.withLock { _askedWhole } }
    var held: [String] { lock.withLock { _held.map(\.id) } }
    var mostAtOnce: Int { lock.withLock { _mostAtOnce } }
    var readTwiceAtOnce: Set<String> { lock.withLock { _readTwiceAtOnce } }

    func answer(_ id: String, fails: Bool = false) {
        let answer = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            guard let index = _held.firstIndex(where: { $0.id == id }) else { return nil }
            return _held.remove(at: index).answer
        }
        answer?.resume(returning: !fails)
    }

    func answerAll(fails: Bool = false) {
        held.forEach { answer($0, fails: fails) }
    }

    func allThreads() async -> [AgentThread]? { threads }

    func transcript(threadID: String) async -> ThreadTranscript? {
        lock.withLock { _askedWhole.append(threadID) }
        return await latestTranscript(threadID: threadID)
    }

    func latestTranscript(threadID: String) async -> ThreadTranscript? {
        await exchanges(threadID: threadID).map { ThreadTranscript(exchanges: $0) }
    }

    func exchanges(threadID: String) async -> [Exchange]? {
        let isAnswered = await withCheckedContinuation { answer in
            lock.withLock {
                _asked.append(threadID)
                if _held.contains(where: { $0.id == threadID }) { _readTwiceAtOnce.insert(threadID) }
                _held.append((threadID, answer))
                _mostAtOnce = max(_mostAtOnce, _held.count)
            }
        }
        guard isAnswered else { return nil }
        return [Exchange(id: "e-\(threadID)", asker: .you, askedAt: Date(timeIntervalSince1970: 1), ask: "Words of \(threadID)")]
    }

    func connect() async throws { fatalError("Reading ahead never connects by itself") }
    func start(_ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { fatalError("Reading ahead never sends") }
    func followUp(threadID: String, _ prompt: AgentPrompt) -> AsyncThrowingStream<AgentReplyEvent, Error> { fatalError("Reading ahead never sends") }
    func watchThreads() -> AsyncStream<[AgentThread]> { fatalError("Reading ahead is told about changes") }
    func respond(to request: ApprovalRequest, with decision: ApprovalDecision) async throws { fatalError("Reading ahead never answers") }
    func open(threadID: String) async throws { fatalError("Reading ahead never opens T3") }
}

private struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}

@MainActor
final class ReadAheadTests: XCTestCase {
    private let ash = Kitten(name: "Ash", role: "Plans", covers: "", folder: "/k/ash")
    private let birch = Kitten(name: "Birch", role: "Notes", covers: "", folder: "/k/birch")
    private let cedar = Kitten(name: "Cedar", role: "Drawings", covers: "", folder: "/k/cedar")
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let each = 30
    private var t3: HeldT3!
    private var feed: ChannelFeed!
    private var latest: ChannelBook?

    override func setUp() async throws {
        makeFeed()
    }

    override func tearDown() async throws {
        feed.close()
        await letEverythingFinish()
    }

    private func makeFeed(each: Int = 30, gap: Duration = .seconds(60)) {
        latest = nil
        let kittens = [ash, birch, cedar]
        t3 = HeldT3(kittens.enumerated().flatMap { place, kitten in
            (0..<each).map { index in
                AgentThread(
                    id: "\(kitten.id)-\(index)",
                    title: "Work \(index)",
                    projectTitle: kitten.name,
                    status: .completed,
                    model: "m",
                    updatedAt: start.addingTimeInterval(-TimeInterval(index * kittens.count + place)),
                    projectPath: kitten.folder
                )
            }
        })
        feed = ChannelFeed(backend: t3, kittens: { kittens }, gap: gap)
        feed.onChange = { [weak self] in self?.latest = $0 }
    }

    private func letEverythingFinish() async {
        let passes = feed.passes
        await until(seconds: 10) {
            t3.answerAll()
            return t3.held.isEmpty && (passes > 0 || feed.passes > 0 || t3.asked.isEmpty)
        }
    }

    private func isOf(_ kitten: Kitten) -> (String) -> Bool {
        { $0.hasPrefix("\(kitten.id)-") }
    }

    private func posts(of kitten: Kitten) -> Int {
        latest?.channel(.of(kitten))?.posts.count ?? 0
    }

    private func openWindow() {
        _ = feed.open(threads: t3.threads ?? [])
    }

    private func startReadingAhead() async {
        feed.warm(threads: t3.threads ?? [])
        let started = await until { t3.held.count == 1 }
        XCTAssertTrue(started, "with nobody looking, it reads one at a time")
    }

    func testOpeningWhileItReadsAheadReadsWhatYoureLookingAtRightAway() async {
        await startReadingAhead()
        openWindow()
        feed.lookingAt = .channel(.of(cedar))
        let sped = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(sped, "with you looking, it still read \(t3.held.count) at a time, as if nobody was")
        XCTAssertEqual(t3.asked.dropFirst().filter { !isOf(cedar)($0) }, [], "read before the kitten on the screen")

        while t3.asked.filter(isOf(cedar)).count < each || t3.held.contains(where: isOf(cedar)) {
            guard let next = t3.held.first(where: isOf(cedar)) else { break }
            let asked = t3.asked.count
            t3.answer(next)
            let moved = await until { t3.asked.count == asked + 1 }
            guard moved else { return XCTFail("it stopped after \(asked) reads") }
        }
        XCTAssertLessThanOrEqual(t3.asked.count, each + ChannelFeed.readsAtOnce, "reads before all of the kitten on the screen was in")

        await letEverythingFinish()
        let finished = await until { self.latest?.isReading == false }
        XCTAssertTrue(finished)
        XCTAssertEqual(posts(of: cedar), each)
        XCTAssertEqual(t3.asked.count, each * 3, "each thread is read once")
        XCTAssertEqual(Set(t3.asked).count, each * 3)
        XCTAssertEqual(t3.mostAtOnce, ChannelFeed.readsAtOnce)
    }

    func testOpeningAKittenOnYourPhoneWhileItReadsAheadReadsThatKittenRightAway() async throws {
        await startReadingAhead()
        let link = PhoneLink(
            keys: MemoryPhoneKeys(),
            grace: 60,
            hold: { [feed, t3] in feed?.open(threads: t3?.threads ?? []) },
            release: { [feed] in feed?.close() },
            act: { _ in },
            sendPush: { _ in 201 },
            now: { [start] in start }
        )
        defer { link.stop() }
        link.onWatching = { [feed] in feed?.phoneLookingAt($0) }
        let code = link.door.openPairing(now: start).code
        let key = try XCTUnwrap(link.door.pair(code, now: start))
        let response = link.respond(to: PhoneServer.Request(
            method: "GET",
            path: "/events",
            query: ["key": PhonePlace.key(.channel(.of(cedar))), "page": "p1"],
            headers: ["authorization": "Bearer \(key)"],
            body: Data()
        ))
        guard case .stream(let stream) = response else { return XCTFail("the phone didn't get its stream") }
        defer { stream.close() }
        let sped = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(sped, "with your phone looking, it still read \(t3.held.count) at a time")
        XCTAssertEqual(t3.asked.dropFirst().filter { !isOf(cedar)($0) }, [], "read before the kitten on your phone")
    }

    func testTheWindowAndAPhoneOnDifferentKittensBothComeBeforeTheRest() async {
        await startReadingAhead()
        openWindow()
        openWindow()
        feed.lookingAt = .channel(.of(cedar))
        feed.phoneLookingAt([.channel(.of(birch))])
        let sped = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(sped)
        let next = t3.asked.dropFirst()
        XCTAssertEqual(next.filter(isOf(ash)), [], "nobody's looking at Ash")
        XCTAssertTrue(next.contains(where: isOf(cedar)) && next.contains(where: isOf(birch)), "\(next)")
    }

    func testSwitchingKittensPartWayReadsTheNewOneNext() async {
        feed.lookingAt = .channel(.of(ash))
        openWindow()
        let started = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(started)
        XCTAssertEqual(t3.asked.filter { !isOf(ash)($0) }, [])

        feed.lookingAt = .channel(.of(cedar))
        t3.answerAll()
        let moved = await until { t3.asked.count == ChannelFeed.readsAtOnce * 2 }
        XCTAssertTrue(moved)
        XCTAssertEqual(t3.asked.dropFirst(ChannelFeed.readsAtOnce).filter { !isOf(cedar)($0) }, [], "read before the kitten you switched to")
        XCTAssertEqual(t3.held.sorted(), (0..<ChannelFeed.readsAtOnce).map { "\(cedar.id)-\($0)" }.sorted(), "its newest first")
    }

    func testClosingPartWayGoesBackToOneAtATimeAndOpeningAgainSpeedsUp() async {
        openWindow()
        let started = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(started)
        feed.close()
        for landed in 1..<ChannelFeed.readsAtOnce {
            t3.answer(t3.held[0])
            let kept = await until { feed.threadsHeld == landed }
            XCTAssertTrue(kept)
            XCTAssertEqual(t3.asked.count, ChannelFeed.readsAtOnce, "nothing new while more than one is still going")
        }
        for more in 1...3 {
            t3.answer(t3.held[0])
            let next = await until { t3.asked.count == ChannelFeed.readsAtOnce + more }
            XCTAssertTrue(next, "it carries on by itself")
            XCTAssertEqual(t3.held.count, 1, "with nobody looking, T3 keeps room for everything else")
        }
        openWindow()
        let sped = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(sped)
        XCTAssertEqual(t3.mostAtOnce, ChannelFeed.readsAtOnce)
    }

    func testAReadThatNeverAnswersDoesntKeepTheRestFromYou() async {
        await startReadingAhead()
        let stuck = t3.held[0]
        openWindow()
        feed.lookingAt = .channel(.of(cedar))
        let everythingElse = await until(seconds: 10) {
            for id in t3.held where id != stuck { t3.answer(id) }
            return feed.threadsHeld == each * 3 - 1
        }
        XCTAssertTrue(everythingElse, "only \(feed.threadsHeld) came in behind one that never answered")
        XCTAssertEqual(t3.held, [stuck])
    }

    func testLosingT3PartWayStillEndsAndWhatWasMissedIsReadOnceItsBack() async {
        makeFeed(gap: .milliseconds(20))
        await startReadingAhead()
        openWindow()
        feed.lookingAt = .channel(.of(cedar))
        let sped = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(sped)
        let threads = t3.threads
        t3.answerAll()
        let some = await until { feed.threadsHeld == ChannelFeed.readsAtOnce }
        XCTAssertTrue(some)
        t3.threads = nil
        let ended = await until(seconds: 10) {
            t3.answerAll(fails: true)
            return feed.passes == 1 && latest?.cantReachT3 == true
        }
        XCTAssertTrue(ended)
        XCTAssertEqual(feed.threadsHeld, ChannelFeed.readsAtOnce, "what came in stays")
        XCTAssertEqual(latest?.unreadable, each * 3 - ChannelFeed.readsAtOnce)

        t3.threads = threads
        let back = await until(seconds: 10) {
            t3.answerAll()
            return feed.threadsHeld == each * 3 && latest?.unreadable == 0 && latest?.cantReachT3 == false
        }
        XCTAssertTrue(back)
        XCTAssertEqual(posts(of: cedar), each)
        XCTAssertLessThanOrEqual(t3.mostAtOnce, ChannelFeed.readsAtOnce)
    }

    func testAThreadYouOpenWhileActivityIsBusyIsReadOnceAndNotAgainFromItsQueue() async throws {
        let work = (0..<ChannelFeed.readsAtOnce).map { index in
            AgentThread(id: "work-\(index)", title: "Work", projectTitle: "Site", status: .running, model: "m", updatedAt: start, projectPath: "/code/site")
        }
        t3.threads = try XCTUnwrap(t3.threads) + work
        feed.waiting = { Waiting(shadesWork: work) }
        openWindow()
        let busy = await until { t3.held.count == ChannelFeed.readsAtOnce * 2 }
        XCTAssertTrue(busy, "\(t3.held)")

        let opened = "\(ash.id)-\(each - 1)"
        feed.lookingAt = .thread(opened, in: .channel(.of(ash)))
        XCTAssertFalse(t3.asked.contains(opened), "Activity has no room for it yet")
        let landing = try XCTUnwrap(t3.held.first { !$0.hasPrefix("work-") })
        t3.answer(landing)
        let isNext = await until { t3.held.contains(opened) }
        XCTAssertTrue(isNext, "what you opened comes before everything else")

        t3.answer(work[0].id)
        t3.answer(work[1].id)
        let landed = await until { feed.threadsHeld == 3 }
        XCTAssertTrue(landed)
        await letEverythingFinish()
        XCTAssertEqual(t3.readTwiceAtOnce, [])
        XCTAssertEqual(t3.asked.filter { $0 == opened }.count, 1)
    }

    func testAThreadYouOpenDuringItsShortReadGetsTheRestAsSoonAsThatLands() async throws {
        feed.lookingAt = .channel(.of(ash))
        openWindow()
        let started = await until { t3.held.count == ChannelFeed.readsAtOnce }
        XCTAssertTrue(started)
        let opened = try XCTUnwrap(t3.held.first)
        XCTAssertFalse(t3.askedWhole.contains(opened), "its newest messages are enough for a kitten's page")

        feed.lookingAt = .thread(opened, in: .channel(.of(ash)))
        XCTAssertEqual(t3.asked.filter { $0 == opened }.count, 1, "never twice at once")
        t3.answer(opened)
        let gotTheRest = await until { t3.askedWhole.contains(opened) }
        XCTAssertTrue(gotTheRest, "its older messages waited for every other thread to be read")
        XCTAssertEqual(feed.passes, 0, "with everything else still to come")

        await letEverythingFinish()
        XCTAssertEqual(t3.asked.filter { $0 == opened }.count, 2)
        XCTAssertEqual(t3.readTwiceAtOnce, [])
    }

    func testHoweverYouMoveAroundEveryThreadIsReadAndNeverTwiceAtOnce() async throws {
        for seed in 0..<60 {
            makeFeed(each: 8)
            var dice = Dice(state: UInt64(seed))
            let all = try XCTUnwrap(t3.threads).map(\.id)
            let kittens = [ash, birch, cedar]
            feed.warm(threads: t3.threads ?? [])
            var steps: [String] = []
            for _ in 0..<60 where feed.passes == 0 {
                let kitten = kittens.randomElement(using: &dice)!
                let thread = all.randomElement(using: &dice)!
                switch Int.random(in: 0..<10, using: &dice) {
                case 0:
                    steps.append("open")
                    openWindow()
                case 1:
                    steps.append("close")
                    feed.close()
                case 2:
                    steps.append("look at \(kitten.id)")
                    feed.lookingAt = .channel(.of(kitten))
                case 3:
                    steps.append("open \(thread)")
                    feed.lookingAt = .thread(thread, in: .channel(.of(kitten)))
                case 4:
                    steps.append("phone looks at \(kitten.id) and \(thread)")
                    feed.phoneLookingAt([.channel(.of(kitten)), .thread(thread, in: .activity)])
                case 5:
                    steps.append("phone stops looking")
                    feed.phoneLookingAt([])
                default:
                    await until { !t3.held.isEmpty || feed.passes > 0 }
                    guard let id = t3.held.randomElement(using: &dice) else { continue }
                    steps.append("T3 answers \(id)")
                    t3.answer(id)
                }
            }
            openWindow()
            let done = await until(seconds: 20) {
                t3.answerAll()
                return feed.threadsHeld == all.count && latest?.isReading == false && latest?.readingThreads.isEmpty == true
            }
            XCTAssertTrue(done, "seed \(seed) kept \(feed.threadsHeld) of \(all.count) after \(steps)")
            XCTAssertEqual(t3.readTwiceAtOnce, [], "seed \(seed) read these twice at once after \(steps)")
            XCTAssertEqual(latest?.unreadable, 0, "seed \(seed) counted a thread as unread after \(steps)")
            feed.close()
            await letEverythingFinish()
        }
    }
}
