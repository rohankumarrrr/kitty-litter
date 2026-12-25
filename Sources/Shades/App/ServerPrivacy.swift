import Foundation
import ShadesCore

final class ServerPrivacy: @unchecked Sendable {
    struct Place: Hashable {
        var project: ProjectFolder?
        var folders: [String]
        var onThisMac: String?
    }

    static let longestKept: TimeInterval = 600

    private struct Reading {
        let marks: PrivateMarks
        let at: Date
        var answers: [Place: Bool?] = [:]
    }

    private let privateFolders: PrivateFolders?
    private let read: @Sendable (PrivateFolders) -> PrivateMarks
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var reading: Reading?
    private var underWay: Task<PrivateMarks, Never>?
    private var projectsSeen: Set<ProjectFolder> = []

    init(
        _ privateFolders: PrivateFolders?,
        read: @escaping @Sendable (PrivateFolders) -> PrivateMarks = { PrivateMarks($0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.privateFolders = privateFolders
        self.read = read
        self.now = now
    }

    func answers(for places: Set<Place>, waits: Bool) async -> [Place: Bool?] {
        guard let privateFolders, privateFolders.folders != nil, !places.isEmpty else { return [:] }
        let projects = Set(places.compactMap(\.project))
        let (isNew, isOld) = lock.withLock { () -> (Bool, Bool) in
            guard let reading else { return (true, false) }
            return (!projects.isSubset(of: projectsSeen), now().timeIntervalSince(reading.at) > Self.longestKept)
        }
        if waits, isNew {
            _ = await readAgain(privateFolders).value
            lock.withLock { projectsSeen.formUnion(projects) }
        } else if isOld {
            _ = readAgain(privateFolders)
        }
        return lock.withLock { () -> [Place: Bool?] in
            guard var known = reading else { return [:] }
            for place in places where known.answers[place] == nil {
                known.answers.updateValue(known.marks.isPrivate(place.project, folders: place.folders, on: place.onThisMac), forKey: place)
            }
            reading = known
            return known.answers.filter { places.contains($0.key) }
        }
    }

    private func readAgain(_ privateFolders: PrivateFolders) -> Task<PrivateMarks, Never> {
        lock.withLock { () -> Task<PrivateMarks, Never> in
            if let underWay { return underWay }
            let task = Task.detached(priority: .utility) { [weak self, read] in
                let marks = read(privateFolders)
                self?.keep(marks)
                return marks
            }
            underWay = task
            return task
        }
    }

    private func keep(_ marks: PrivateMarks) {
        lock.withLock {
            reading = Reading(marks: marks, at: now())
            underWay = nil
        }
    }
}
