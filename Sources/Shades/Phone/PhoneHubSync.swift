import Foundation

struct PhoneHubSync {
    enum Turn {
        case whenClear
        case lastBeforeSleep
        case startingOver
    }

    private(set) var hubTakesDeltas = false
    private(set) var isDue = false
    private(set) var arrivalAwaited: String?
    private var arrivals = 0
    private var frames: PhoneHubFrames

    init(frames: PhoneHubFrames = PhoneHubFrames()) {
        self.frames = frames
    }

    mutating func connectionStarted() {
        frames.startOver()
        hubTakesDeltas = false
        isDue = false
        arrivalAwaited = nil
    }

    mutating func mayTake(_ turn: Turn) -> Bool {
        switch turn {
        case .whenClear:
            isDue = arrivalAwaited != nil
            return !isDue
        case .lastBeforeSleep:
            isDue = false
        case .startingOver:
            isDue = false
            arrivalAwaited = nil
            frames.startOver()
        }
        return true
    }

    mutating func framesToSend(_ contents: PhoneHubContents) -> [String] {
        guard let frame = frames.next(contents, asDelta: hubTakesDeltas) else { return [] }
        arrivals += 1
        let arrival = "snapshot-\(arrivals)"
        arrivalAwaited = arrival
        return [frame, #"{"type":"ping","ts":"\#(arrival)"}"#]
    }

    mutating func pongArrived(_ message: [String: Any]) -> Bool {
        hubTakesDeltas = (message["accepts"] as? [String])?.contains("snapshot_delta") == true
        guard let arrivalAwaited, message["ts"] as? String == arrivalAwaited else { return false }
        self.arrivalAwaited = nil
        return isDue
    }

    func isWanted(_ message: [String: Any]) -> Bool {
        frames.epoch != nil && message["epoch"] as? String == frames.epoch
    }
}
