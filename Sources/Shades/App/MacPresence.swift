import AppKit
import CoreGraphics
import Foundation

@MainActor
final class MacPresence {
    static let idleThreshold: TimeInterval = 120

    var onLeave: (() -> Void)?
    var onWake: (() -> Void)?
    var onSystemSleep: (() -> Void)?
    var onSystemWake: (() -> Void)?

    private var isSleeping = false
    private var isDisplayAsleep = false
    private var isScreenLocked = false
    private var isConsoleActive = true
    private var workspaceTokens: [NSObjectProtocol] = []
    private var distributedTokens: [NSObjectProtocol] = []

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceTokens = [
            workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSleeping = true
                    self?.onLeave?()
                    self?.onSystemSleep?()
                }
            },
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSleeping = false
                    self?.onWake?()
                    self?.onSystemWake?()
                }
            },
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isDisplayAsleep = true
                    self?.onLeave?()
                }
            },
            workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isDisplayAsleep = false
                    self?.onWake?()
                }
            },
            workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isConsoleActive = false
                    self?.onLeave?()
                }
            },
            workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isConsoleActive = true
                }
            },
        ]

        let distributed = DistributedNotificationCenter.default()
        distributedTokens = [
            distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isScreenLocked = true
                    self?.onLeave?()
                }
            },
            distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isScreenLocked = false
                }
            },
        ]
    }

    func isAtMac() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = isScreenLocked || (session?["CGSSessionScreenIsLocked"] as? Bool == true)
        let onConsole = isConsoleActive && (session?["kCGSSessionOnConsoleKey"] as? Bool ?? true)
        let displayAsleep = isDisplayAsleep || CGDisplayIsAsleep(CGMainDisplayID()) != 0
        // Outside the repo: CoreGraphics uses ~0 (kCGAnyInputEventType) to query time since any keyboard or pointer event without Accessibility permission.
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return Self.isAtMac(
            idleSeconds: idle,
            idleThreshold: Self.idleThreshold,
            screenLocked: locked,
            consoleActive: onConsole,
            displayAsleep: displayAsleep,
            systemSleeping: isSleeping
        )
    }

    static func isAtMac(
        idleSeconds: TimeInterval,
        idleThreshold: TimeInterval = idleThreshold,
        screenLocked: Bool,
        consoleActive: Bool,
        displayAsleep: Bool,
        systemSleeping: Bool
    ) -> Bool {
        guard !screenLocked, consoleActive, !displayAsleep, !systemSleeping else { return false }
        return idleSeconds >= 0 && idleSeconds < idleThreshold
    }
}
