import Foundation

public enum T3Error: LocalizedError, Equatable {
    case notRunning
    case commandLineToolMissing
    case signInFailed
    case incompatibleServer(version: String?)
    case unauthorized
    case connectionLost
    case timedOut
    case rejected(String)
    case attachmentNotSupported(name: String, reason: String)
    case keychain(status: Int32)
    case noEnvironment
    case couldntOpen(code: Int)
    case wrongServer
    case serverAddressNotSecure
    case serverSignInHostRefused
    case serverOutOfReachBySSH
    case serverSignInFailed

    public var errorDescription: String? {
        switch self {
        case .notRunning:
            return "I can't reach T3 Code. Open it and try again."
        case .commandLineToolMissing:
            return "I can't find T3 Code's command line tool. Open T3 Code once, then try again."
        case .signInFailed:
            return "I couldn't sign in to T3 Code. Quit and reopen it, then try again."
        case let .incompatibleServer(version):
            return "I can't work with \(version.map { "T3 Code \($0)" } ?? "this version of T3 Code") yet. Check for an update to The Kitty Litter."
        case .unauthorized:
            return "T3 Code didn't accept my sign-in. Try again in a moment."
        case .connectionLost:
            return "I lost the connection to T3 Code. Make sure it's open, then try again."
        case .timedOut:
            return "T3 Code took too long to answer. Try again in a moment."
        case let .rejected(reason):
            return reason
        case let .attachmentNotSupported(name, reason):
            return "Couldn't attach \(name): \(reason)"
        case let .keychain(status):
            return "Couldn't use the Keychain (\(status))."
        case .noEnvironment:
            return "I can't open that in T3 Code until I've reached it. Open T3 Code and try again."
        case let .couldntOpen(code):
            return "macOS didn't open T3 Code to show that thread (error \(code)). Check it's installed, then try again."
        case .wrongServer:
            return "Something else answered at your server's address, so I told it nothing."
        case .serverAddressNotSecure:
            return "Your server's address isn't https, so I won't send my sign-in there."
        case .serverSignInHostRefused:
            return "Your server's ssh name isn't a plain host name, so I won't run ssh with it."
        case .serverOutOfReachBySSH:
            return "I couldn't get into your server over ssh without being asked something, so I couldn't sign in."
        case .serverSignInFailed:
            return "Your server's T3 Code wouldn't give me a sign-in."
        }
    }
}
