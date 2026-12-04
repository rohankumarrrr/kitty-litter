import Foundation

actor T3Auth {
    private let machine: T3Machine
    private let store: T3CredentialStoring
    private let label: String
    private let ttl: String
    private let renewBefore: TimeInterval
    private let revokesSignInsItDidntMake: Bool
    private let http: URLSession

    private var credential: T3Credential?
    private var environment: T3Wire.Environment?
    private(set) var sessionEndsAt: Date?
    private var savedHere: Set<String> = []
    private var signInFailed: (at: Date, error: Error)?
    private var renewal: Task<Void, Never>?

    init(machine: T3Machine, store: T3CredentialStoring, label: String, ttl: String, renewBefore: TimeInterval, revokesSignInsItDidntMake: Bool = true, http: URLSession? = nil) {
        self.machine = machine
        self.store = store
        self.label = label
        self.ttl = ttl
        self.renewBefore = renewBefore
        self.revokesSignInsItDidntMake = revokesSignInsItDidntMake
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = machine.probeTimeout
        self.http = http ?? URLSession(configuration: configuration, delegate: StaysAtTheOrigin(), delegateQueue: nil)
    }

    static var defaultHome: URL {
        if let path = ProcessInfo.processInfo.environment["T3CODE_HOME"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3", isDirectory: true)
    }

    func socketRequest(forceNewSession: Bool) async throws -> URLRequest {
        let origin = try await reachableOrigin()
        let token = try await token(origin: origin, forceNew: forceNewSession)

        guard var components = URLComponents(url: origin, resolvingAgainstBaseURL: false) else {
            throw T3Error.notRunning
        }
        components.scheme = origin.scheme == "https" ? "wss" : "ws"
        components.path = T3Wire.Route.socket
        components.queryItems = [T3Wire.protocolQueryItem]
        guard let url = components.url else { throw T3Error.notRunning }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    func currentOrigin() throws -> URL { try machine.origin() }

    var serverVersion: String? { environment?.serverVersion }

    var antigravityEffortOptionID: String? { environment?.antigravityEffortOptionID }

    var environmentID: String? { environment?.environmentId ?? machine.savedEnvironmentID() }

    func signOut() async {
        let current = credential ?? (try? store.load())
        credential = nil
        guard let current else { return }
        try? store.delete(sessionID: current.sessionID)
        _ = try? await machine.run(.revokeSession(id: current.sessionID))
    }

    func reachableOrigin() async throws -> URL {
        let origin = try machine.origin()
        let url = origin.appendingPathComponent(T3Wire.Route.environment)
        guard let (data, response) = try? await http.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let environment = try? T3Wire.decoder().decode(T3Wire.Environment.self, from: data)
        else { throw T3Error.notRunning }
        if let only = machine.onlyEnvironment, environment.environmentId != only { throw T3Error.wrongServer }
        guard environment.isCompatible else {
            throw T3Error.incompatibleServer(version: environment.serverVersion)
        }
        self.environment = environment
        return origin
    }

    func forgetFailedSignIn() {
        signInFailed = nil
    }

    private func token(origin: URL, forceNew: Bool) async throws -> String {
        let saved = forceNew ? nil : try await savedSignIn(origin: origin)
        if let saved, !saved.isDueForRenewal { return saved.credential.token }
        do {
            return try await signInAgain(renewing: saved?.credential, origin: origin)
        } catch {
            guard let saved, machine.usesADueSignInUntilItEnds else { throw error }
            return saved.credential.token
        }
    }

    private func signInAgain(renewing saved: T3Credential?, origin: URL) async throws -> String {
        if let failed = signInFailed, Date().timeIntervalSince(failed.at) < machine.waitsAfterAFailedSignIn { throw failed.error }
        let previous = credential ?? (try? store.load())
        let leftByLastBuild = revokesSignInsItDidntMake ? try? store.newestUnreadableSessionID() : nil
        let (issued, endsAt): (T3Credential, Date?)
        do {
            (issued, endsAt) = try await newSession(renewing: saved, origin: origin)
        } catch {
            signInFailed = (Date(), error)
            throw error
        }
        signInFailed = nil
        if (try? store.save(issued)) != nil { savedHere.insert(issued.sessionID) }
        credential = issued
        sessionEndsAt = endsAt

        // Outside the repo: deleting a Keychain item another build saved shows a dialog and waits on it, even with prompts off.
        if let previous, savedHere.contains(previous.sessionID) { try? store.delete(sessionID: previous.sessionID) }
        let replacedHere = previous.flatMap { revokesSignInsItDidntMake || savedHere.contains($0.sessionID) ? $0.sessionID : nil }
        let replaced = [replacedHere, leftByLastBuild].compactMap { $0 }
        renewWhenDue()
        if !replaced.isEmpty {
            Task { [machine, http] in
                for sessionID in replaced {
                    if machine.renewsOverHTTPS {
                        let revoke = Self.post(T3Wire.RevokeClient(sessionId: sessionID), to: T3Wire.Route.revokeClient, at: origin, as: issued.token)
                        _ = try? await http.data(for: revoke)
                    } else {
                        _ = try? await machine.run(.revokeSession(id: sessionID))
                    }
                }
            }
        }
        return issued.token
    }

    private func savedSignIn(origin: URL) async throws -> (credential: T3Credential, isDueForRenewal: Bool)? {
        guard let candidate = credential ?? (try? store.load()) else { return nil }

        var request = URLRequest(url: origin.appendingPathComponent(T3Wire.Route.session))
        request.setValue("Bearer \(candidate.token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await http.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode else {
            throw T3Error.notRunning
        }
        if status == 401 { return nil }
        guard status == 200 else { throw T3Error.notRunning }
        guard let state = try? T3Wire.decoder().decode(T3Wire.SessionState.self, from: data), state.grants(machine.scopes) else {
            return nil
        }
        credential = candidate
        sessionEndsAt = state.expiresAt
        renewWhenDue()
        return (candidate, state.expiresAt.map { $0.timeIntervalSinceNow < renewBefore } ?? false)
    }

    private func renewWhenDue() {
        renewal?.cancel()
        guard machine.renewsOverHTTPS, let endsAt = sessionEndsAt else { return }
        let untilDue = endsAt.timeIntervalSinceNow - renewBefore
        let wait = untilDue > 0 ? untilDue : max(machine.waitsAfterAFailedSignIn, 60)
        renewal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            Task { await self?.renewNow() }
        }
    }

    private func renewNow() async {
        guard let origin = try? await reachableOrigin() else { return renewWhenDue() }
        _ = try? await token(origin: origin, forceNew: false)
    }

    private func newSession(renewing saved: T3Credential?, origin: URL) async throws -> (T3Credential, endsAt: Date?) {
        if machine.renewsOverHTTPS, let saved, let renewed = await renewOverHTTPS(saved, origin: origin) { return renewed }
        return try await issueSession()
    }

    private func renewOverHTTPS(_ saved: T3Credential, origin: URL) async -> (T3Credential, endsAt: Date?)? {
        let pairing = Self.post(T3Wire.PairingRequest(label: label, scopes: machine.scopes), to: T3Wire.Route.pairingToken, at: origin, as: saved.token)
        guard let made: T3Wire.PairingCredential = await answer(to: pairing) else { return nil }
        var exchange = URLRequest(url: origin.appendingPathComponent(T3Wire.Route.token))
        exchange.httpMethod = "POST"
        exchange.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        exchange.httpBody = T3Wire.tokenExchange(credential: made.credential, scopes: machine.scopes, label: label)
        guard let issued: T3Wire.AccessToken = await answer(to: exchange),
              let sessionID = T3Wire.sessionID(inToken: issued.access_token)
        else { return nil }
        return (T3Credential(sessionID: sessionID, token: issued.access_token), Date().addingTimeInterval(issued.expires_in))
    }

    private static func post(_ body: some Encodable, to route: String, at origin: URL, as token: String) -> URLRequest {
        var request = URLRequest(url: origin.appendingPathComponent(route))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = T3Wire.encode(body)
        return request
    }

    private func answer<Answer: Decodable>(to request: URLRequest) async -> Answer? {
        guard let (data, response) = try? await http.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? T3Wire.decoder().decode(Answer.self, from: data)
    }

    private func issueSession() async throws -> (T3Credential, endsAt: Date?) {
        let output = try await machine.run(.issueSession(ttl: ttl, label: label, scopes: machine.scopes))
        // Outside the repo: a shell on the far side of ssh can print lines of its own before the command's answer.
        guard let opens = output.firstIndex(of: UInt8(ascii: "{")), let closes = output.lastIndex(of: UInt8(ascii: "}")), opens < closes,
              let session = try? T3Wire.decoder().decode(T3Wire.IssuedSession.self, from: output[opens...closes])
        else {
            throw T3Error.signInFailed
        }
        return (T3Credential(sessionID: session.sessionId, token: session.token), session.expiresAt)
    }
}

// Outside the repo: URLSession follows a redirect by itself, to any host, and a 307 takes the request's body with it.
final class StaysAtTheOrigin: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
