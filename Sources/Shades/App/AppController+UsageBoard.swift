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
    func usagePageOpened() {
        isUsageOpen = true
        guard usageBoardTask == nil else { return showUsageBoard() }
        usageBoard.isLoading = true
        showUsageBoard()
        usageBoardTask = Task { [weak self, readUsageLimits, readUsageSummary] in
            let read = await readUsageLimits()
            guard let self else { return }
            self.applyUsageLimits(read)
            let weeks = UsageReport.weeks(for: self.claudeUsage, now: self.now(), local: .current)
            for provisional in [true, false] {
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
        }
    }

    func usagePageClosed() {
        isUsageOpen = false
    }

    func showUsageBoard() {
        usageBoard.limits = usageLimits
        usageBoard.claude = claudeUsage
        usageBoard.home = home
        guard isUsageOpen else { return }
        stage.showUsage(usageBoard)
    }
}

struct UsageUnavailable: LocalizedError {
    var errorDescription: String? { "T3 Code isn't sharing usage with The Kitty Litter yet." }
}
