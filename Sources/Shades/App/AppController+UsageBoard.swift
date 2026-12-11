import Foundation
import ShadesCore

struct UsageBoard: Equatable {
    var limits: [ProviderLimits] = []
    var claude: ClaudeUsage?
    var weeks: LimitWeeks?
    var weekly: UsageSummary?
    var daily: UsageSummary?
    var isLoading = false
    var problem: String?
    var home = ""

    func report(now: Date, local: Calendar = .current) -> UsageReport {
        UsageReport(
            limits: limits,
            weeks: weeks ?? UsageReport.weeks(for: claude, now: now, local: local.timeZone),
            weekly: weekly,
            daily: daily,
            local: local,
            now: now,
            home: home
        )
    }
}

extension AppController {
    static let phoneUsageEvery: TimeInterval = 30 * 60

    func usagePageOpened() {
        isUsageOpen = true
        guard usageBoardTask == nil else {
            usageBoardWantsFresh = true
            return showUsageBoard()
        }
        readUsageBoard(passes: [true, false], readingLimits: true)
    }

    func usagePageClosed() {
        isUsageOpen = false
    }

    func refreshUsageForPhoneIfDue() {
        guard settings.phone, usageBoardTask == nil else { return }
        if let askedAt = usageBoardAskedAt, now().timeIntervalSince(askedAt) < Self.phoneUsageEvery { return }
        readUsageBoard(passes: [true], readingLimits: false)
    }

    var phoneUsage: PhoneUsage? {
        guard settings.phone else { return nil }
        if let shown = phoneUsageShown { return shown }
        let built = PhoneUsage(usageBoard, now: now())
        phoneUsageShown = .some(built)
        return built
    }

    func showUsageBoard() {
        usageBoard.limits = usageLimits
        usageBoard.claude = claudeUsage
        usageBoard.home = home
        phoneUsageShown = nil
        guard isUsageOpen else { return }
        stage.showUsage(usageBoard)
    }

    private func readUsageBoard(passes: [Bool], readingLimits: Bool) {
        usageBoardAskedAt = now()
        usageBoardWantsFresh = false
        usageBoard.isLoading = true
        showUsageBoard()
        usageBoardTask = Task { [weak self, readUsageLimits, readUsageSummary] in
            let read = readingLimits ? await readUsageLimits() : nil
            guard let self else { return }
            if readingLimits { self.applyUsageLimits(read) }
            let weeks = UsageReport.weeks(for: self.claudeUsage, now: self.now(), local: .current)
            for provisional in passes {
                let queries = UsageReport.queries(weeks: weeks, local: .current, now: self.now(), provisional: provisional)
                do {
                    guard let readUsageSummary else { throw UsageUnavailable() }
                    let weekly = try await readUsageSummary(queries.weekly)
                    let daily = try await readUsageSummary(queries.daily)
                    self.usageBoard.weeks = weeks
                    self.usageBoard.weekly = weekly
                    self.usageBoard.daily = daily
                    self.usageBoard.problem = nil
                } catch {
                    self.usageBoard.problem = error.localizedDescription
                    break
                }
                self.showUsageBoard()
            }
            self.usageBoard.isLoading = false
            self.usageBoardTask = nil
            self.showUsageBoard()
            self.phone?.refreshUsage()
            self.phoneHub?.scheduleSnapshotSync()
            if self.usageBoardWantsFresh, self.isUsageOpen {
                self.readUsageBoard(passes: [false], readingLimits: true)
            }
        }
    }
}

struct UsageUnavailable: LocalizedError {
    var errorDescription: String? { "T3 Code isn't sharing usage with The Kitty Litter yet." }
}
