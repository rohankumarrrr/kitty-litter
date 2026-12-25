import Foundation
import ShadesCore

extension AppController {
    func mayCaptureChannelsWindow() -> Bool {
        if stage.isSearchingChannels { return false }
        if stage.isChannelsOnCustomPage { return true }
        if let privateFolders = settings.privateFolders, privateFolders.folders == nil { return false }
        guard let selection = stage.channelsSelection ?? channels.lookingAt else { return true }
        let kittens = loadKittens()
        let refusing = kittens.filter(\.refusesAppWindow)
        if case .channel(let id) = selection.place {
            if id == .shades { return false }
            if case .kitten(let kittenID) = id, refusing.contains(where: { $0.id == kittenID }) {
                return false
            }
        }
        if let threadID = selection.thread {
            if watch.isQuick(threadID) || catsWork[threadID] != nil || messagesThreads[threadID] != nil {
                return false
            }
            guard let thread = latestThreads.first(where: { $0.id == threadID }) ?? channels.listed(threadID) else {
                return false
            }
            if isWithShades(thread) || isCatsWork(thread) || thread.projectTitle == "Shades router" {
                return false
            }
            if refusing.contains(where: { KittenBoard.belongs(thread, to: $0) }) || isHeldBack(thread) { return false }
            var checked = thread
            if checked.folders.isEmpty, let path = thread.projectPath { checked.folders = [path] }
            let hasKittenOwner = KittenBoard.owner(of: thread, among: kittens) != nil
            if PhoneHubSnapshot.isPrivateThread(checked, hasKittenOwner: hasKittenOwner, privateFolders: settings.privateFolders) {
                return false
            }
        }
        return true
    }

    func startLook(_ options: CaptureOptions) -> Task<Capture, Never> {
        let allowsAppWindow = mayCaptureChannelsWindow()
        var resolved = options
        if resolved.includeScreenshot, resolved.appWindowID == nil, allowsAppWindow {
            resolved.appWindowID = stage.visibleChannelsWindowID
            resolved.isViewingAppWindow = resolved.appWindowID != nil && stage.isViewingChannelsWindow
        }
        let chosen = resolved
        let context = self.context
        return Task {
            let result = await firstOf(seconds: Self.captureTimeout) { () -> Capture in
                do {
                    var snapshot = try await context.snapshot(chosen)
                    if !allowsAppWindow {
                        snapshot.appWindowJPEG = nil
                        snapshot.isViewingAppWindow = false
                    }
                    return Capture(snapshot: snapshot, error: nil)
                } catch {
                    return Capture(snapshot: nil, error: error)
                }
            }
            return result ?? Capture(snapshot: nil, error: nil)
        }
    }
}

func firstOf<T: Sendable>(seconds: TimeInterval, _ work: @escaping @Sendable () async -> T) async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let gate = OnceGate()
        Task {
            let value = await work()
            if gate.claim() { continuation.resume(returning: value) }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if gate.claim() { continuation.resume(returning: nil) }
        }
    }
}

private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
