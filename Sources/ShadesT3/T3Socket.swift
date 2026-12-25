import Foundation

actor T3Socket {
    typealias ChunkHandler = @Sendable (Data) async -> Void
    typealias EpochChunkHandler = @Sendable (Data, Int) async -> Void

    private enum Delivery: Sendable {
        case chunk(Data, requestID: String, socket: URLSessionWebSocketTask, epoch: Int)
        case exit(Data, requestID: String, socket: URLSessionWebSocketTask, epoch: Int)
    }

    private struct Subscription {
        let method: String
        let payload: @Sendable (Int) -> Data
        let onChunk: EpochChunkHandler
        let onEnd: @Sendable (Error?) -> Void
        let onConnectionChange: (@Sendable (Bool) -> Void)?
        let onEpochReset: (@Sendable (Int) -> Void)?
        let retriesOnFailure: Bool
        let delivery: AsyncStream<Delivery>.Continuation
        let deliveryTask: Task<Void, Never>
        var requestID: String?
        var epoch = 0
    }

    private struct OpenWaiter {
        let continuation: CheckedContinuation<Void, Error>
        let firstTryThatCounts: Int
    }

    private static let callTimeout: Duration = .seconds(30)
    private static let pingInterval: Duration = .seconds(10)
    private static let silenceLimit: TimeInterval = 25
    private static let maxFrameBytes = 64 * 1024 * 1024

    private let requestProvider: @Sendable (Bool) async throws -> URLRequest
    private let session: URLSession
    private let quickestRetry: Double
    private let slowestRetry: Double

    private var runner: Task<Void, Never>?
    private var retryDelay: Task<Void, Never>?
    private var isShutDown = false
    private var socket: URLSessionWebSocketTask?
    private(set) var connection = 0
    private var lastFrameAt = Date()
    private var lastFailure: Error?
    private var tries = 0
    private var lastTryFailed = false
    private var nextRequestID = 0
    private var calls: [String: CheckedContinuation<Data, Error>] = [:]
    private var subscriptions: [UUID: Subscription] = [:]
    private var subscriptionByRequest: [String: UUID] = [:]
    private var openWaiters: [OpenWaiter] = []

    init(quickestRetry: Double = 0.2, slowestRetry: Double = 5, requestProvider: @escaping @Sendable (Bool) async throws -> URLRequest) {
        self.quickestRetry = quickestRetry
        self.slowestRetry = slowestRetry
        self.requestProvider = requestProvider
        session = URLSession(configuration: .ephemeral)
    }

    func connect(isSomeoneWaiting: Bool = false) async throws {
        if socket != nil { return }
        if isShutDown { throw T3Error.connectionLost }
        if !isSomeoneWaiting, lastTryFailed, let lastFailure { throw lastFailure }
        startRunning()
        if isSomeoneWaiting { retryDelay?.cancel() }
        let firstTryThatCounts = isSomeoneWaiting ? tries + 1 : 0
        try await withCheckedThrowingContinuation { openWaiters.append(OpenWaiter(continuation: $0, firstTryThatCounts: firstTryThatCounts)) }
    }

    func call<Result: Decodable>(_ method: String, _ payload: some Encodable, as type: Result.Type = Result.self) async throws -> Result {
        try await connect()
        guard let socket else { throw T3Error.connectionLost }

        let id = makeRequestID()
        let timeout = Task { [weak self] in
            try await Task.sleep(for: Self.callTimeout)
            await self?.expireCall(id)
        }
        defer { timeout.cancel() }

        let frame: Data = try await withCheckedThrowingContinuation { continuation in
            calls[id] = continuation
            send(T3Wire.request(id: id, method: method, payload: T3Wire.encode(payload)), on: socket)
        }

        return try await Task.detached {
            guard let frames = try? T3Wire.frames(T3Wire.ExitFrame<Result>.self, in: frame),
                  let exit = frames.first(where: { $0.requestId == id })?.exit
            else { throw T3Error.incompatibleServer(version: nil) }
            if exit.isSuccess, let value = exit.value { return value }
            if exit.isProtocolMismatch || exit.isSuccess { throw T3Error.incompatibleServer(version: nil) }
            if exit.isInterruptOnly { throw T3Error.connectionLost }
            throw T3Error.rejected(exit.failureMessage)
        }.value
    }

    @discardableResult
    func subscribe(
        _ method: String,
        retriesOnFailure: Bool = false,
        payload: @escaping @Sendable (_ connection: Int) -> Data,
        onConnectionChange: (@Sendable (Bool) -> Void)? = nil,
        onEnd: @escaping @Sendable (Error?) -> Void,
        onChunk: @escaping ChunkHandler
    ) -> UUID {
        subscribe(
            method,
            retriesOnFailure: retriesOnFailure,
            payload: payload,
            onConnectionChange: onConnectionChange,
            onEpochReset: nil,
            onEnd: onEnd
        ) { data, _ in
            await onChunk(data)
        }
    }

    @discardableResult
    func subscribe(
        _ method: String,
        retriesOnFailure: Bool = false,
        payload: @escaping @Sendable (_ connection: Int) -> Data,
        onConnectionChange: (@Sendable (Bool) -> Void)? = nil,
        onEpochReset: (@Sendable (Int) -> Void)? = nil,
        onEnd: @escaping @Sendable (Error?) -> Void,
        onChunk: @escaping EpochChunkHandler
    ) -> UUID {
        let id = UUID()
        let (stream, delivery) = AsyncStream<Delivery>.makeStream()
        let deliveryTask = Task.detached { [weak self] in
            for await item in stream {
                if Task.isCancelled { break }
                switch item {
                case let .chunk(data, requestID, socket, epoch):
                    guard await self?.isCurrent(socket: socket, subscription: id, epoch: epoch) == true else { continue }
                    await onChunk(data, epoch)
                    await self?.acknowledge(requestID, on: socket)
                case let .exit(data, requestID, socket, epoch):
                    await self?.streamEnded(id, frame: data, requestID: requestID, on: socket, epoch: epoch)
                }
            }
        }
        subscriptions[id] = Subscription(
            method: method,
            payload: payload,
            onChunk: onChunk,
            onEnd: onEnd,
            onConnectionChange: onConnectionChange,
            onEpochReset: onEpochReset,
            retriesOnFailure: retriesOnFailure,
            delivery: delivery,
            deliveryTask: deliveryTask
        )
        startRunning()
        if socket != nil { open(subscription: id) }
        return id
    }

    func unsubscribe(_ id: UUID) {
        guard let subscription = subscriptions.removeValue(forKey: id) else { return }
        subscription.delivery.finish()
        subscription.deliveryTask.cancel()
        guard let requestID = subscription.requestID else { return }
        subscriptionByRequest[requestID] = nil
        if let socket { send(T3Wire.interrupt(requestID: requestID), on: socket) }
    }

    func shutdown() {
        isShutDown = true
        runner?.cancel()
        retryDelay?.cancel()
        runner = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        failCalls(T3Error.connectionLost)
        for waiter in openWaiters { waiter.continuation.resume(throwing: T3Error.connectionLost) }
        openWaiters = []
        let ended = subscriptions.values
        subscriptions = [:]
        subscriptionByRequest = [:]
        for subscription in ended {
            subscription.delivery.finish()
            subscription.deliveryTask.cancel()
            subscription.onEnd(nil)
        }
        session.invalidateAndCancel()
    }

    private func startRunning() {
        guard runner == nil, !isShutDown else { return }
        runner = Task { [weak self] in await self?.run() }
    }

    private func run() async {
        var delay = quickestRetry
        var forceNewSession = false

        while !Task.isCancelled {
            do {
                let socket = try await tryToOpen(forceNewSession: forceNewSession)
                forceNewSession = false
                delay = quickestRetry
                didOpen(socket)
                let keepAlive = Task { [weak self] in await self?.keepAlive(socket) }
                defer { keepAlive.cancel() }
                try await pump(socket)
            } catch T3Error.unauthorized {
                forceNewSession = true
                didFail(T3Error.unauthorized)
            } catch {
                didFail(error)
            }

            didClose()
            if Task.isCancelled { return }
            await waitBeforeRetrying(delay)
            delay = min(delay * 2, slowestRetry)
        }
    }

    private func waitBeforeRetrying(_ delay: Double) async {
        guard openWaiters.isEmpty else { return }
        let wait = Task<Void, Never> { try? await Task.sleep(for: .seconds(delay)) }
        retryDelay = wait
        await wait.value
        retryDelay = nil
    }

    private func tryToOpen(forceNewSession: Bool) async throws -> URLSessionWebSocketTask {
        tries += 1
        do {
            return try await open(forceNewSession: forceNewSession)
        } catch {
            lastTryFailed = true
            throw error
        }
    }

    private func open(forceNewSession: Bool) async throws -> URLSessionWebSocketTask {
        let request = try await requestProvider(forceNewSession)
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = Self.maxFrameBytes
        socket.resume()

        // Outside the repo: URLSession only shows how a WebSocket handshake went once the first exchange is tried.
        do {
            try await socket.send(.data(T3Wire.ping))
            _ = try await socket.receive()
            return socket
        } catch {
            let status = (socket.response as? HTTPURLResponse)?.statusCode
            socket.cancel()
            switch status {
            case 401: throw T3Error.unauthorized
            case 426: throw T3Error.incompatibleServer(version: nil)
            default: throw T3Error.notRunning
            }
        }
    }

    private func didOpen(_ socket: URLSessionWebSocketTask) {
        self.socket = socket
        connection += 1
        lastFailure = nil
        lastTryFailed = false
        lastFrameAt = Date()
        for waiter in openWaiters { waiter.continuation.resume() }
        openWaiters = []
        for id in subscriptions.keys {
            subscriptions[id]?.onConnectionChange?(true)
            open(subscription: id)
        }
    }

    private func didFail(_ error: Error) {
        lastFailure = error
        let answered = openWaiters.filter { $0.firstTryThatCounts <= tries }
        openWaiters.removeAll { $0.firstTryThatCounts <= tries }
        for waiter in answered { waiter.continuation.resume(throwing: error) }
    }

    private func didClose() {
        socket = nil
        failCalls(T3Error.connectionLost)
        subscriptionByRequest = [:]
        for id in subscriptions.keys {
            subscriptions[id]?.requestID = nil
            bumpEpoch(for: id)
            subscriptions[id]?.onConnectionChange?(false)
        }
    }

    private func keepAlive(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.pingInterval)
            if Task.isCancelled { return }
            if Date().timeIntervalSince(lastFrameAt) > Self.silenceLimit {
                socket.cancel()
                return
            }
            send(T3Wire.ping, on: socket)
        }
    }

    private nonisolated func pump(_ socket: URLSessionWebSocketTask) async throws {
        while true {
            let data: Data
            switch try await socket.receive() {
            case let .data(frame): data = frame
            case let .string(text): data = Data(text.utf8)
            @unknown default: continue
            }

            guard let headers = T3Wire.frameHeaders(in: data) else { continue }
            await route(headers, data, on: socket)
        }
    }

    private func route(_ headers: [T3Wire.FrameHeader], _ data: Data, on socket: URLSessionWebSocketTask) {
        guard self.socket === socket else { return }
        lastFrameAt = Date()
        for header in headers {
            guard let requestID = header.requestId else { continue }
            if header.isChunk {
                if let id = subscriptionByRequest[requestID], let subscription = subscriptions[id] {
                    subscription.delivery.yield(.chunk(data, requestID: requestID, socket: socket, epoch: subscription.epoch))
                }
                continue
            }
            guard header.isExit else { continue }
            if let call = calls.removeValue(forKey: requestID) {
                call.resume(returning: data)
            } else if let id = subscriptionByRequest.removeValue(forKey: requestID) {
                subscriptions[id]?.requestID = nil
                let exitEpoch = bumpEpoch(for: id)
                subscriptions[id]?.delivery.yield(.exit(data, requestID: requestID, socket: socket, epoch: exitEpoch))
            }
        }
    }

    private func streamEnded(_ id: UUID, frame: Data, requestID: String, on socket: URLSessionWebSocketTask, epoch: Int) {
        guard self.socket === socket, let subscription = subscriptions[id], subscription.requestID == nil, subscription.epoch == epoch else { return }
        let exit = (try? T3Wire.frames(T3Wire.ExitFrame<T3Wire.Ignored>.self, in: frame))?
            .first { $0.requestId == requestID }?.exit

        if exit?.isInterruptOnly == true || (subscription.retriesOnFailure && exit?.isSuccess != true) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                await self?.reopen(id)
            }
            return
        }
        subscriptions[id] = nil
        subscription.delivery.finish()
        subscription.onEnd(exit?.isSuccess == false ? T3Error.rejected(exit?.failureMessage ?? "") : nil)
    }

    private func reopen(_ id: UUID) {
        if socket != nil, subscriptions[id]?.requestID == nil { open(subscription: id) }
    }

    private func open(subscription id: UUID) {
        guard let socket, let subscription = subscriptions[id], subscription.requestID == nil else { return }
        let requestID = makeRequestID()
        bumpEpoch(for: id)
        subscriptions[id]?.requestID = requestID
        subscriptionByRequest[requestID] = id
        send(T3Wire.request(id: requestID, method: subscription.method, payload: subscription.payload(connection)), on: socket)
    }

    @discardableResult
    private func bumpEpoch(for id: UUID) -> Int {
        guard var subscription = subscriptions[id] else { return 0 }
        subscription.epoch += 1
        subscriptions[id] = subscription
        subscription.onEpochReset?(subscription.epoch)
        return subscription.epoch
    }

    private func isCurrent(socket candidate: URLSessionWebSocketTask, subscription id: UUID, epoch: Int) -> Bool {
        socket === candidate && subscriptions[id]?.epoch == epoch
    }

    private func acknowledge(_ requestID: String, on socket: URLSessionWebSocketTask) {
        guard self.socket === socket else { return }
        send(T3Wire.ack(requestID: requestID), on: socket)
    }

    private func send(_ frame: Data, on socket: URLSessionWebSocketTask) {
        socket.send(.data(frame)) { _ in
        }
    }

    private func makeRequestID() -> String {
        nextRequestID += 1
        return String(nextRequestID)
    }

    private func expireCall(_ id: String) {
        calls.removeValue(forKey: id)?.resume(throwing: T3Error.timedOut)
    }

    private func failCalls(_ error: Error) {
        let waiting = calls.values
        calls = [:]
        for call in waiting { call.resume(throwing: error) }
    }
}
