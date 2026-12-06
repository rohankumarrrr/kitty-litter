import Foundation
import ShadesCore

struct RoutineEntry: Equatable, Identifiable {
    enum State: String, Equatable {
        case running
        case warning
        case paused
        case scheduled
    }

    var id: String
    var task: ScheduledTask
    var owner: Kitten?
    var home: ChannelID?
    var state: State
    var statusLine: String

    var title: String {
        guard let owner else { return task.title }
        return ChannelBook.title(of: task.title, owner: owner)
    }

    var canToggle: Bool { !task.id.isEmpty }
    var canRunNow: Bool { !task.id.isEmpty && state != .running && task.blockedByPolicy == nil }
}

struct RoutineGroup: Equatable, Identifiable {
    var id: String
    var kitten: Kitten?
    var title: String
    var entries: [RoutineEntry]
}

enum RoutineBoard {
    static let kittenPageLimit = 5

    static func groups(in book: ChannelBook, now: Date) -> [RoutineGroup] {
        let kittens = book.statuses.map(\.kitten)
        let owners = KittenBoard.Owners(kittens)

        var grouped: [String: [RoutineEntry]] = [:]
        var other: [RoutineEntry] = []

        for task in book.schedules {
            let thread = task.threadID.flatMap { book.listed[$0] }
            let owner = owner(of: task, thread: thread, owners: owners)
            let home: ChannelID? = if let threadID = task.threadID {
                book.home(ofThread: threadID) ?? owner.map(ChannelID.of)
            } else {
                nil
            }
            let (state, line) = deriveStatus(for: task, thread: thread, now: now)
            let entryID = "\(task.machine.rawValue):\(task.id.isEmpty ? task.title : task.id)"
            let entry = RoutineEntry(id: entryID, task: task, owner: owner, home: home, state: state, statusLine: line)
            if let owner {
                grouped[owner.id, default: []].append(entry)
            } else {
                other.append(entry)
            }
        }

        var result: [RoutineGroup] = []
        for kitten in kittens {
            guard let items = grouped[kitten.id], !items.isEmpty else { continue }
            result.append(RoutineGroup(id: kitten.id, kitten: kitten, title: kitten.name, entries: sorted(items)))
        }
        if !other.isEmpty {
            result.append(RoutineGroup(id: "other", kitten: nil, title: CatWords.routinesOther, entries: sorted(other)))
        }
        return result
    }

    static func entries(forKitten id: String, in book: ChannelBook, now: Date) -> [RoutineEntry] {
        guard !book.schedules.isEmpty else { return [] }
        let kittens = book.statuses.map(\.kitten)
        guard kittens.contains(where: { $0.id == id }) else { return [] }
        let owners = KittenBoard.Owners(kittens)
        var items: [RoutineEntry] = []
        for task in book.schedules {
            let thread = task.threadID.flatMap { book.listed[$0] }
            guard let owner = owner(of: task, thread: thread, owners: owners), owner.id == id else { continue }
            let home: ChannelID? = if let threadID = task.threadID {
                book.home(ofThread: threadID) ?? .of(owner)
            } else {
                nil
            }
            let (state, line) = deriveStatus(for: task, thread: thread, now: now)
            let entryID = "\(task.machine.rawValue):\(task.id.isEmpty ? task.title : task.id)"
            items.append(RoutineEntry(id: entryID, task: task, owner: owner, home: home, state: state, statusLine: line))
        }
        return sorted(items)
    }

    static func forPhone(in book: ChannelBook, now: Date) -> [RoutineGroup] {
        guard !book.schedules.isEmpty else { return [] }
        let key = PhoneRoutineCache.Key(book: book, now: now)
        if let cached = PhoneRoutineCache.shared.get(key) { return cached }
        let built = groups(in: book, now: now).compactMap { group -> RoutineGroup? in
            guard let kitten = group.kitten, !kitten.planned else { return nil }
            let safe = group.entries.filter { entry in
                guard let threadID = entry.task.threadID else { return true }
                return !book.talks.contains(threadID) && !book.catsWork.contains(threadID)
            }
            guard !safe.isEmpty else { return nil }
            return RoutineGroup(id: group.id, kitten: kitten, title: group.title, entries: safe)
        }
        PhoneRoutineCache.shared.set(key, value: built)
        return built
    }

    static func summary(in groups: [RoutineGroup]) -> String {
        let entries = groups.flatMap(\.entries)
        let running = entries.filter { $0.state == .running }.count
        let warnings = entries.filter { $0.state == .warning }.count
        let paused = entries.filter { $0.state == .paused }.count
        var parts = [CatWords.routineCount(entries.count)]
        if running > 0 { parts.append("\(running) running") }
        if warnings > 0 { parts.append(warnings == 1 ? "1 warning" : "\(warnings) warnings") }
        if paused > 0 { parts.append("\(paused) paused") }
        return parts.joined(separator: " · ")
    }

    static func scheduleLabel(_ schedule: ScheduledTask.Schedule, now: Date) -> String? {
        switch schedule {
        case .fixedTime(let timeOfDay, let weekdays):
            let time = formatTimeOfDay(timeOfDay)
            let days = formatWeekdays(weekdays)
            guard !time.isEmpty else { return days.isEmpty ? "Scheduled" : days }
            return "\(days) at \(time)"
        case .interval(let everyMs):
            return formatInterval(everyMs)
        case .once(let runAt):
            guard let runAt else { return "Once" }
            let time = runAt.formatted(date: .omitted, time: .shortened)
            if Calendar.current.isDate(runAt, inSameDayAs: now) { return "Once at \(time)" }
            return "Once · \(runAt.formatted(.dateTime.month(.abbreviated).day())), \(time)"
        case .webhook:
            return "Webhook"
        case .other:
            return nil
        }
    }

    static func relativePast(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h ago" }
        let days = hours / 24
        if days < 14 { return "\(days)d ago" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func relativeFuture(_ date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds <= 0 { return "due now" }
        let minutes = Int(ceil(seconds / 60))
        if minutes < 1 { return "in <1m" }
        if minutes < 60 { return "in \(minutes)m" }
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours < 6, remainder > 0 { return "in \(hours)h \(remainder)m" }
        if hours < 24 { return "in \(hours)h" }
        let days = hours / 24
        if days < 7 { return "in \(days)d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private static func deriveStatus(for task: ScheduledTask, thread: AgentThread?, now: Date) -> (RoutineEntry.State, String) {
        let machine = task.machine == .server ? CatWords.routineServer : CatWords.routineMac
        let lastRan = thread?.lastRunEndedAt ?? task.lastRunAt
        let scheduleText = scheduleLabel(task.schedule, now: now)

        let threadRunning = thread.map { $0.isWorking && !KittenBoard.needsYou($0) } == true
        let taskRunning = thread == nil && task.lastRunStatus == .running
        if threadRunning || taskRunning {
            return (.running, ["Running now", machine].joined(separator: " · "))
        }

        if !task.enabled {
            let failed = thread?.status == .failed || (thread == nil && task.lastRunStatus == .failed)
            var parts = ["Paused"]
            if failed, let lastRan {
                parts.append("last run failed \(relativePast(lastRan, now: now))")
            } else if let lastRan {
                parts.append("last ran \(relativePast(lastRan, now: now))")
            } else if let scheduleText {
                parts.append(scheduleText)
            } else {
                parts.append("never ran")
            }
            parts.append(machine)
            return (.paused, parts.joined(separator: " · "))
        }

        if let blocked = task.blockedByPolicy, !blocked.isEmpty {
            return (.warning, ["Blocked: \(blocked)", machine].joined(separator: " · "))
        }

        if let thread {
            if KittenBoard.needsYou(thread) {
                return (.warning, ["Needs you", machine].joined(separator: " · "))
            }
            if thread.status == .failed {
                let reason = thread.stoppedByUsageLimit ? "Stopped by Claude limit" : "Last run failed"
                let parts = [reason, lastRan.map { relativePast($0, now: now) }, machine].compactMap { $0 }
                return (.warning, parts.joined(separator: " · "))
            }
            if thread.status == .interrupted {
                let parts = ["Last run stopped", lastRan.map { relativePast($0, now: now) }, machine].compactMap { $0 }
                return (.warning, parts.joined(separator: " · "))
            }
        }

        if task.lastRunStatus == .failed || (task.lastRunError?.isEmpty == false) {
            let parts = ["Last run failed", lastRan.map { relativePast($0, now: now) }, machine].compactMap { $0 }
            return (.warning, parts.joined(separator: " · "))
        }

        var parts: [String] = []
        if let scheduleText { parts.append(scheduleText) }
        if let next = task.nextRunAt {
            parts.append("next \(relativeFuture(next, now: now))")
        } else if let lastRan {
            parts.append("last ran \(relativePast(lastRan, now: now))")
        }
        parts.append(machine)
        return (.scheduled, parts.joined(separator: " · "))
    }

    private static func owner(
        of task: ScheduledTask,
        thread: AgentThread?,
        owners: KittenBoard.Owners
    ) -> Kitten? {
        if let thread, let found = owners.of(thread) { return found }
        return owners.of(title: task.title, projectPath: task.projectPath)
    }

    private static func sorted(_ entries: [RoutineEntry]) -> [RoutineEntry] {
        entries.sorted { lhs, rhs in
            let order = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if order != .orderedSame { return order == .orderedAscending }
            if lhs.task.machine.rawValue != rhs.task.machine.rawValue { return lhs.task.machine.rawValue < rhs.task.machine.rawValue }
            return lhs.id < rhs.id
        }
    }

    private static func formatInterval(_ everyMs: Int) -> String {
        let minutes = max(1, everyMs / 60_000)
        if minutes % 1_440 == 0 {
            let days = minutes / 1_440
            return days == 1 ? "Every day" : "Every \(days)d"
        }
        if minutes % 60 == 0 {
            let hours = minutes / 60
            return hours == 1 ? "Every hour" : "Every \(hours)h"
        }
        return minutes == 1 ? "Every minute" : "Every \(minutes)m"
    }

    private static func formatTimeOfDay(_ raw: String) -> String {
        let parts = raw.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute)
        else { return raw }
        let suffix = hour < 12 ? "AM" : "PM"
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d %@", displayHour, minute, suffix)
    }

    private static func formatWeekdays(_ weekdays: [Int]?) -> String {
        guard let weekdays, !weekdays.isEmpty else { return "Every day" }
        let unique = Array(Set(weekdays)).sorted()
        if unique == [0, 1, 2, 3, 4, 5, 6] { return "Every day" }
        if unique == [1, 2, 3, 4, 5] { return "Every weekday" }
        if unique == [0, 6] { return "Weekends" }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let picked = unique.compactMap { names.indices.contains($0) ? names[$0] : nil }
        return picked.isEmpty ? "Every day" : picked.joined(separator: ", ")
    }
}

private final class PhoneRoutineCache: @unchecked Sendable {
    struct ThreadStamp: Equatable {
        var id: String
        var status: AgentStatus
        var isWorking: Bool
        var needsYou: Bool
        var lastRunEndedAt: Date?
        var home: ChannelID?
    }

    struct KittenStamp: Equatable {
        var id: String
        var name: String
        var folder: String
        var project: String?
        var planned: Bool
    }

    struct Key: Equatable {
        var minute: Int
        var schedules: [ScheduledTask]
        var kittens: [KittenStamp]
        var talks: Set<String>
        var catsWork: Set<String>
        var onPhone: Set<String>
        var threads: [ThreadStamp]

        init(book: ChannelBook, now: Date) {
            minute = Int(now.timeIntervalSince1970 / 60)
            schedules = book.schedules
            kittens = book.statuses.map {
                KittenStamp(id: $0.kitten.id, name: $0.kitten.name, folder: $0.kitten.folder, project: $0.kitten.project, planned: $0.kitten.planned)
            }
            talks = book.talks
            catsWork = book.catsWork
            onPhone = book.onPhone
            threads = book.schedules.compactMap { task in
                guard let id = task.threadID, let thread = book.listed[id] else { return nil }
                return ThreadStamp(
                    id: id,
                    status: thread.status,
                    isWorking: thread.isWorking,
                    needsYou: KittenBoard.needsYou(thread),
                    lastRunEndedAt: thread.lastRunEndedAt,
                    home: book.home(ofThread: id)
                )
            }
        }
    }

    static let shared = PhoneRoutineCache()
    private let lock = NSLock()
    private var entries: [(key: Key, value: [RoutineGroup])] = []

    func get(_ key: Key) -> [RoutineGroup]? {
        lock.withLock {
            entries.first(where: { $0.key == key })?.value
        }
    }

    func set(_ key: Key, value: [RoutineGroup]) {
        lock.withLock {
            if let index = entries.firstIndex(where: { $0.key == key }) {
                entries[index].value = value
            } else {
                if entries.count >= 4 { entries.removeFirst() }
                entries.append((key, value))
            }
        }
    }
}
