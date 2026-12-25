import Foundation

public struct ThreadReadCounts: Sendable, Equatable {
    public var whole = 0
    public var wholeBytes = 0
    public var onlyWhatsNew = 0
    public var onlyWhatsNewBytes = 0
}

actor T3ThreadReader {
    struct Limits: Sendable {
        var threads = 4
        var bytes = 32 * 1024 * 1024
        var letsGoAfter: Duration = .seconds(60)
        var readsWholeAgainAfter: Duration = .seconds(300)
        var endsWithin: Duration = .seconds(5)
        var triesAgainAfter: Duration = .seconds(300)
        var givesUpAfter: Duration = .seconds(30)
    }

    private struct Held {
        var copy: T3ThreadCopy
        var usedAt: ContinuousClock.Instant
    }

    private enum Answer: Sendable {
        case read(T3Wire.Projection, T3ThreadCopy?)
        case startAgain
        case neverEnded(connection: Int)
        case nothing
    }

    private let socket: T3Socket
    private let limits: Limits
    private var held: [String: Held] = [:]
    private var wholeReads: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var neverEnded: (connection: Int, at: ContinuousClock.Instant)?
    private var sweep: Task<Void, Never>?
    private(set) var counts = ThreadReadCounts()

    init(socket: T3Socket, limits: Limits = Limits()) {
        self.socket = socket
        self.limits = limits
    }

    var threadsHeld: Set<String> { Set(held.keys) }
    var bytesHeld: Int { held.values.reduce(0) { $0 + $1.copy.bytes } }

    func read(_ threadID: String) async -> T3Wire.Projection? {
        guard (try? await socket.connect()) != nil else { return nil }
        var connection = await socket.connection
        if usable(threadID, on: connection) == nil, wholeReads[threadID] != nil {
            await wholeReadUnderWay(of: threadID)
            connection = await socket.connection
        }
        guard let copy = usable(threadID, on: connection) else { return await readAll(of: threadID) }

        switch await ask(for: threadID, after: copy) {
        case .read(let projection, let newer):
            if newer?.readWholeAt != copy.readWholeAt { held[threadID] = nil }
            keep(newer, of: threadID)
            return projection
        case .startAgain:
            held[threadID] = nil
        case .neverEnded(let connection):
            neverEnded = (connection, ContinuousClock.now)
            held[threadID] = nil
        case .nothing:
            return nil
        }
        return await readAll(of: threadID)
    }

    func readWhole(_ threadID: String) async -> T3Wire.Projection? {
        guard (try? await socket.connect()) != nil else { return nil }
        return await readAll(of: threadID)
    }

    private func readAll(of threadID: String) async -> T3Wire.Projection? {
        let isFirst = wholeReads[threadID] == nil
        if isFirst { wholeReads[threadID] = [] }
        defer {
            if isFirst { wholeReads.removeValue(forKey: threadID)?.forEach { $0.resume() } }
        }
        guard case .read(let projection, let copy) = await ask(for: threadID, after: nil) else { return nil }
        keep(copy, of: threadID)
        return projection
    }

    func letGo() {
        held = [:]
        sweep?.cancel()
        sweep = nil
    }

    private func wholeReadUnderWay(of threadID: String) async {
        await withCheckedContinuation { waiting in
            if wholeReads[threadID]?.append(waiting) == nil { waiting.resume() }
        }
    }

    private func usable(_ threadID: String, on connection: Int) -> T3ThreadCopy? {
        held = held.filter { $0.value.copy.connection == connection }
        if let neverEnded, neverEnded.connection == connection, ContinuousClock.now - neverEnded.at < limits.triesAgainAfter { return nil }
        guard let copy = held[threadID]?.copy else { return nil }
        guard ContinuousClock.now - copy.readWholeAt < limits.readsWholeAgainAfter else {
            held[threadID] = nil
            return nil
        }
        held[threadID]?.usedAt = .now
        return copy
    }

    private func keep(_ copy: T3ThreadCopy?, of threadID: String) {
        guard let copy else {
            held[threadID] = nil
            return
        }
        if let known = held[threadID]?.copy, known.connection == copy.connection, known.sequence > copy.sequence { return }
        held[threadID] = Held(copy: copy, usedAt: .now)
        while held.count > limits.threads || bytesHeld > limits.bytes {
            guard let oldest = held.min(by: { $0.value.usedAt < $1.value.usedAt }) else { break }
            held[oldest.key] = nil
        }
        letGoOnceNobodyLooks()
    }

    private func letGoOnceNobodyLooks() {
        guard sweep == nil, !held.isEmpty else { return }
        let wait = limits.letsGoAfter
        sweep = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled, await self?.dropUnused() == true else { return }
            }
        }
    }

    private func dropUnused() -> Bool {
        held = held.filter { ContinuousClock.now - $0.value.usedAt < limits.letsGoAfter }
        if held.isEmpty { sweep = nil }
        return !held.isEmpty
    }

    private func ask(for threadID: String, after copy: T3ThreadCopy?) async -> Answer {
        let reading = Reading(threadID: threadID, copy: copy)
        let answers = AsyncStream<Answer>.makeStream()
        let giveUp = OutageTimer(limit: limits.givesUpAfter) { answers.continuation.yield(.nothing) }
        let end = OutageTimer(limit: limits.endsWithin) {
            if let connection = reading.waitsForTheEndOn { answers.continuation.yield(.neverEnded(connection: connection)) }
        }
        giveUp.start()
        if copy != nil { end.start() }
        defer {
            giveUp.cancel()
            end.cancel()
        }

        let subscription = await socket.subscribe(
            T3Wire.Method.subscribeThread,
            payload: { reading.payload(on: $0) },
            onConnectionChange: { isOpen in
                if !isOpen { answers.continuation.yield(.nothing) }
            },
            onEnd: { _ in answers.continuation.yield(.nothing) },
            onChunk: { frame in
                if let answer = reading.take(frame) {
                    answers.continuation.yield(answer)
                } else if reading.waitsForTheEndOn != nil {
                    end.cancel()
                    end.start()
                }
            }
        )

        var answer = Answer.nothing
        await withTaskCancellationHandler {
            for await next in answers.stream {
                answer = next
                break
            }
        } onCancel: {
            answers.continuation.finish()
        }
        await socket.unsubscribe(subscription)
        count(reading)
        return answer
    }

    private func count(_ reading: Reading) {
        if reading.isWhole {
            counts.whole += 1
            counts.wholeBytes += reading.bytes
        } else {
            counts.onlyWhatsNew += 1
            counts.onlyWhatsNewBytes += reading.bytes
        }
    }

    private final class Reading: @unchecked Sendable {
        private let lock = NSLock()
        private let threadID: String
        private var copy: T3ThreadCopy?
        private var connection = 0
        private var taken = (bytes: 0, isWhole: false)

        init(threadID: String, copy: T3ThreadCopy?) {
            self.threadID = threadID
            self.copy = copy
        }

        var bytes: Int { lock.withLock { taken.bytes } }
        var isWhole: Bool { lock.withLock { taken.isWhole } }
        var waitsForTheEndOn: Int? { lock.withLock { copy == nil ? nil : connection } }

        func payload(on connection: Int) -> Data {
            lock.withLock {
                self.connection = connection
                if copy?.connection != connection { copy = nil }
                taken.isWhole = copy == nil
                return T3Wire.encode(copy.map { T3Wire.SubscribeThread.rest(of: threadID, after: $0.sequence) } ?? .whole(threadID: threadID))
            }
        }

        func take(_ frame: Data) -> Answer? {
            let chunks = (try? T3Wire.frames(T3Wire.ChunkFrame<T3Wire.ThreadNews>.self, in: frame)) ?? []
            return lock.withLock {
                copy?.count(frame.count)
                taken.bytes += frame.count
                if copy != nil, chunks.isEmpty { return .startAgain }
                for news in chunks.flatMap({ $0.values ?? [] }).map(\.value) {
                    if case .snapshot(let projection, let sequence)? = news {
                        taken.isWhole = true
                        return .read(projection, T3ThreadCopy(of: threadID, projection, sequence: sequence, connection: connection, bytes: frame.count))
                    }
                    guard copy != nil else { continue }
                    switch news {
                    case .change(let change, let sequence)?:
                        guard copy?.take(change, sequence: sequence) == true else { return .startAgain }
                    case .caughtUp?:
                        return copy.map { .read($0.projection, $0) }
                    default:
                        return .startAgain
                    }
                }
                return nil
            }
        }
    }
}
