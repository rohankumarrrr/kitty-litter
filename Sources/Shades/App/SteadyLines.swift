import Foundation
import ShadesCore

struct SteadyLines {
    static let shortest: TimeInterval = 10

    private var shown: [String: (on: WorkingOn?, at: Date)] = [:]
    private(set) var isHoldingOneBack = false

    mutating func hold(_ lines: inout [String: WaitingOn], now: Date) {
        var kept: [String: (on: WorkingOn?, at: Date)] = [:]
        isHoldingOneBack = false
        for (thread, line) in lines {
            guard case .working(let on) = line else { continue }
            guard let before = shown[thread] else {
                if let on { kept[thread] = (on, now) }
                continue
            }
            let isStillTrue = before.on == nil || before.on?.run == on?.run
            if before.on == on || isStillTrue && now.timeIntervalSince(before.at) < Self.shortest {
                lines[thread] = .working(before.on)
                kept[thread] = before
                if before.on != on { isHoldingOneBack = true }
            } else {
                kept[thread] = (on, now)
            }
        }
        shown = kept
    }
}
