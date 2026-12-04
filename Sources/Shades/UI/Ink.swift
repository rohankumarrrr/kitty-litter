import AppKit
import ShadesCore

enum Ink {
    static func hex(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xff) / 255,
            green: CGFloat((value >> 8) & 0xff) / 255,
            blue: CGFloat(value & 0xff) / 255,
            alpha: 1
        )
    }
}

extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false
    }
}

extension AgentThread {
    func dot(_ waiting: WaitingOn?) -> UInt32? {
        guard status != .failed else { return dot }
        switch waiting {
        case nil, .working, .pullRequest, .backgroundTask: return dot
        case .you: return CatGlint.attention(bright: true).color
        case .nothing: return Opal.warning
        case .worker, .claude, .schedule: return turnEnded ? dot : nil
        }
    }

    var dot: UInt32? {
        if !pendingApprovals.isEmpty { return CatGlint.attention(bright: true).color }
        switch status {
        case .waitingForApproval, .waitingForAnswer: return CatGlint.attention(bright: true).color
        case .starting, .running: return CatGlint.thinking(bright: true).color
        case .completed: return CatGlint.listening(loudness: 1).color
        case .failed: return Opal.error
        case .idle, .interrupted: return nil
        }
    }
}
