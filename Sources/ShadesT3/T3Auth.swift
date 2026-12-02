import Foundation

actor T3Auth {
    private let machine: T3Machine
    private let store: T3CredentialStoring
    private let label: String
    private let ttl: String
    private let renewBefore: TimeInterval
    private let revokesWhatItCantRead: Bool
    private let http: URLSession

    private var credential: T3Credential?
    private var environment: T3Wire.Environment?
    private(set) var sessionEndsAt: Date?
    private var savedHere: Set<String> = []
    private var signInFailed: (at: Date, error: Error)?

    init(machine: T3Machine, store: T3CredentialStoring, label: String, ttl: String, renewBefore: TimeInterval, revokesWhatItCantRead: Bool = true, http: URLSession? = nil) {
        self.machine = machine
        self.store = store
        self.label = label
        self.ttl = ttl
        self.renewBefore = renewBefore
        self.revokesWhatItCantRead = revokesWhatItCantRead
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = machine.probeTimeout
        self.http = http ?? URLSession(configuration: configuration)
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
            return try await signInAgain()
        } catch {
            guard let saved else { throw error }
            return saved.credential.token
        }
    }

    private func signInAgain() async throws -> String {
        if let failed = signInFailed, Date().timeIntervalSince(failed.at) < machine.waitsAfterAFailedSignIn { throw failed.error }
        let previous = credential ?? (try? store.load())
        let leftByLastBuild = revokesWhatItCantRead ? try? store.newestUnreadableSessionID() : nil
        let (issued, endsAt): (T3Credential, Date?)
        do {
            (issued, endsAt) = try await issueSession()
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
        let replaced = [previous?.sessionID, leftByLastBuild].compactMap { $0 }
        if !replaced.isEmpty {
            Task { [machine] in
                for sessionID in replaced {
                    _ = try? await machine.run(.revokeSession(id: sessionID))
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
        guard let state = try? T3Wire.decoder().decode(T3Wire.SessionState.self, from: data), state.isUsable else {
            return nil
        }
        credential = candidate
        sessionEndsAt = state.expiresAt
        return (candidate, state.expiresAt.map { $0.timeIntervalSinceNow < renewBefore } ?? false)
    }

    private func issueSession() async throws -> (T3Credential, endsAt: Date?) {
        let output = try await machine.run(.issueSession(ttl: ttl, label: label))
        guard let session = try? T3Wire.decoder().decode(T3Wire.IssuedSession.self, from: output) else {
            throw T3Error.signInFailed
        }
        return (T3Credential(sessionID: session.sessionId, token: session.token), session.expiresAt)
    }
}
