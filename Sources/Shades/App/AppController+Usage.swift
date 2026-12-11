import Foundation
import ShadesCore

extension AppController {
    private static let claudeUsageFreshnessTick: TimeInterval = 60

    var claudeUsageLine: String? {
        guard activeClaudeFallback == nil else { return nil }
        return claudeUsage?.warningLine(at: now())
    }

    func refreshClaudeUsageIfNeeded(force: Bool = false) {
        guard claudeUsageTask == nil else { return }
        let at = now()
        if !force, let nextAt = claudeUsageNextRefreshAt, at < nextAt {
            updateClaudeUsageDisplay()
            return
        }
        claudeUsageTask = Task { [weak self, readUsageLimits] in
            let limits = await readUsageLimits()
            guard let self else { return }
            self.claudeUsageTask = nil
            self.claudeUsageNextRefreshAt = self.now().addingTimeInterval(self.claudeUsageRefreshEvery)
            self.applyUsageLimits(limits)
            self.refreshUsageForPhoneIfDue()
        }
    }

    func applyUsageLimits(_ read: UsageLimitsRead?) {
        usageLimits = read?.providers ?? []
        applyClaudeUsage(read?.claude)
        showUsageBoard()
    }

    func applyClaudeUsage(_ usage: ClaudeUsage?) {
        claudeUsage = usage
        updateClaudeUsageDisplay()
        checkClaudeUsageNotification()
    }

    func updateClaudeUsageDisplay() {
        let line = claudeUsageLine
        stage.showUsageLine(line)
        stage.showUsageMeter(claudeUsage?.weeklyWindow(at: now()).map { UsageWords.meter($0) })
        phone?.refreshUsage()
        phoneHub?.scheduleSnapshotSync()
        scheduleClaudeUsageFreshnessTick()
    }

    func checkClaudeUsageNotification() {
        guard activeClaudeFallback == nil,
              !settings.doNotDisturb,
              settings.lockdown == nil
        else { return }
        let at = now()
        guard let weekly = claudeUsageNotice.takeWeeklyAlert(for: claudeUsage, at: at),
              let resetsAt = weekly.resetsAt
        else { return }
        let id = "claude-usage:\(Int(resetsAt.timeIntervalSince1970))"
        let body = ClaudeUsage.notificationBody(for: weekly, now: at)
        notifyUsage(id, "Claude", body)
    }

    func stopClaudeUsageFreshnessTick() {
        claudeUsageTickTask?.cancel()
        claudeUsageTickTask = nil
    }

    private func scheduleClaudeUsageFreshnessTick() {
        guard stage.isChannelsOpen, claudeUsageLine != nil else {
            stopClaudeUsageFreshnessTick()
            return
        }
        guard claudeUsageTickTask == nil else { return }
        claudeUsageTickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.claudeUsageFreshnessTick))
                guard !Task.isCancelled, let self else { break }
                guard self.stage.isChannelsOpen, self.claudeUsageLine != nil else { break }
                self.stage.showUsageLine(self.claudeUsageLine)
            }
            self?.claudeUsageTickTask = nil
        }
    }
}
