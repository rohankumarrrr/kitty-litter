import Foundation
import ShadesCore

extension AppController {
    func workRecord(of threads: [AgentThread]) async -> WorkRecord {
        let backlogs = readPriorities(loadKittens().filter { !$0.planned }).backlogs
        var record = WorkRecord(backlogs: backlogs, schedules: await backend.scheduledTasks())
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for thread in threads where !thread.isLiveTest && record.keepsGoing(thread) {
            var next: AgentThread? = thread
            while let worker = next, record.launchers[worker.id] == nil, let launcher = await launcher(of: worker) {
                record.launchers[worker.id] = launcher
                next = byID[launcher]
            }
        }
        return record
    }
}
