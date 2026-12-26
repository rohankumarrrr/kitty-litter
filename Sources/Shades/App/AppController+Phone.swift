import Foundation
import ShadesCore
import ShadesVoice

extension AppController {
    func channelsChanged(_ book: ChannelBook) {
        if stage.isChannelsOpen { stage.updateChannels(book) }
        phone?.publish(book)
        phoneHub?.scheduleSnapshotSync()
    }

    func macWillSleep() {
        phoneHub?.willSleep()
        phoneHubForgetting?.willSleep()
    }

    func macDidWake() {
        phoneHub?.didWake()
        phoneHubForgetting?.didWake()
    }

    func showOnPhonePressed(_ id: String) {
        guard let thread = latestThreads.first(where: { $0.id == id }), isCatsWork(thread), !isWithShades(thread) else { return }
        onPhone[id] = onPhone[id] == nil ? now() : nil
        channels.refresh()
    }

    func startPhone() {
        guard phone == nil else { return }
        let link = PhoneLink(
            keys: phoneKeys,
            grace: phoneGrace,
            hold: { [weak self] in
                guard let self else { return nil }
                return self.channels.open(threads: self.latestThreads)
            },
            release: { [weak self] in
                guard let self, !self.stage.isChannelsOpen else { return }
                self.channels.close()
            },
            act: { [weak self] in self?.messagesAction($0, fromPhone: true) },
            sendPush: sendPush,
            now: now,
            plainWords: plainWords
        )
        link.onPaired = { [weak self] in
            self?.stage.showPairing(nil)
            self?.say(CatWords.phonePaired, fades: true)
        }
        link.onWatching = { [weak self] selections in
            self?.channels.phoneLookingAt(selections)
        }
        link.textSize = settings.textSize
        link.fontFamily = settings.messagesFont
        link.readPriorities = { [weak self] in self?.readPriorities($0) ?? Priorities() }
        link.takesFiles = { [weak self] in self?.takesFiles($0) ?? false }
        link.usageLine = { [weak self] in self?.claudeUsageLine }
        link.usageBoard = { [weak self] in self?.phoneUsage }
        link.fetchWorkspaceFile = { [backend] threadID, path in
            await backend.workspaceFile(threadID: threadID, path: path)
        }
        link.fetchAttachment = { [backend] threadID, id, maxBytes in
            await backend.attachment(threadID: threadID, id: id, maxBytes: maxBytes)
        }
        link.transcribeVoice = { [weak self] data, contentType in
            guard let self, let engine = self.voice as? ParakeetVoiceEngine else { return .unavailable }
            do {
                let transcript = try await engine.transcribe(audioData: data, contentType: contentType)
                return .transcribed(transcript.cleaned)
            } catch VoiceError.notPrepared {
                if self.voiceProblem != nil { self.prepareVoice() }
                return .notReady
            } catch VoiceError.unreadableAudio {
                return .unreadable
            } catch {
                return .failed
            }
        }
        phone = link
        for machine in Machine.allCases {
            Task { [weak self, backend] in
                let environment = await backend.environmentID(for: machine)
                guard let self, self.phone === link, let environment, !environment.isEmpty else { return }
                link.t3[machine] = environment
                self.channels.refresh()
                self.phoneHub?.scheduleSnapshotSync()
            }
        }
        if let hubSettings = settings.phoneHub {
            startPhoneHub(settings: hubSettings, link: link)
        }
        phoneTask = Task { [weak self] in
            do {
                let port = try await link.start(port: 0)
                guard let self, self.phone === link else { return link.stop() }
                self.phoneListening = port
                let hasHub = self.settings.phoneHub != nil
                let reachedLocal = await self.reachPhone(quiet: hasHub)
                if (hasHub || reachedLocal), !link.door.hasPhones { self.pairPhone() }
            } catch {
                guard let self, self.phone === link else { return }
                self.phone = nil
                self.stopPhoneHub()
                self.say(CatWords.phoneProblem(error), unasked: true)
                // Outside the repo: tailscale serve --bg outlives the app, so the last run's page may still be up.
                self.onTailscale { [stopServingPhone] in await stopServingPhone() }
            }
        }
    }

    func stopPhone() {
        clearWaitingPhonePushes()
        phoneAddress = nil
        phoneListening = nil
        onTailscale { [stopServingPhone] in await stopServingPhone() }
        phoneKeys.save(PhoneKeys.paired, [])
        phoneKeys.save(PhoneKeys.pushes, [])
        phoneHub?.stop(forgettingPhones: true)
        stopPhoneHub()
        forgetPhonesOnHub()
        guard let link = phone else { return }
        phone = nil
        link.stop()
        stage.showPairing(nil)
    }

    func pairPhone() {
        guard let link = phone else { return }
        let hubAddress = settings.phoneHub?.publicAddress
        guard hubAddress != nil || phoneListening != nil else { return }
        Task {
            if hubAddress == nil, phoneAddress == nil, !(await reachPhone(quiet: false)) { return }
            guard phone === link else { return }
            let pairing = link.door.openPairing(now: now())
            stage.showPairing(PhonePairingCard(address: hubAddress ?? phoneAddress, code: pairing.shown))
            try? await Task.sleep(nanoseconds: UInt64(max(pairing.until.timeIntervalSince(now()), 0) * 1_000_000_000))
            guard link.door.pairing == pairing else { return }
            link.door.closePairing()
            stage.showPairing(nil)
            say(CatWords.pairingRanOut, unasked: true)
        }
    }

    func pairingClosed() {
        phone?.door.closePairing()
    }

    func forgetPhonesOnHub() {
        phoneHubForgetting?.stop()
        phoneHubForgetting = nil
        guard let hubSettings = settings.phoneHub else { return }
        guard let token = phoneHubTokens.load(), !token.isEmpty else {
            hubMayKnowPhones = phoneHubTokens.cantRead
            return
        }
        hubMayKnowPhones = true
        let client = PhoneHubClient(
            settings: hubSettings,
            allowsLoopbackHTTP: phoneHubAllowsLoopbackHTTP,
            readToken: { [weak self] in self?.phoneHubTokens.load() },
            respondHTTP: { _ in .status(503) },
            openSSE: { _, _, _ in PhoneStream() },
            buildAssets: { [] },
            buildAuth: { PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: []) },
            buildSnapshot: { nil },
            applyReconcile: { [weak self] in self?.applyPhoneHubReconcile($0) ?? [] },
            now: now,
            makeSocket: openPhoneHubSocket
        )
        phoneHubForgetting = client
        client.startForgettingPhones { [weak self] in
            self?.phoneHubForgetting = nil
            self?.hubMayKnowPhones = false
            self?.schedulePhoneHubHealthRefresh(immediate: true)
        }
    }

    func startPhoneHub(settings hubSettings: PhoneHubSettings, link: PhoneLink) {
        stopPhoneHub()
        phoneHubForgetting?.stop()
        phoneHubForgetting = nil
        hubMayKnowPhones = false
        let client = PhoneHubClient(
            settings: hubSettings,
            allowsLoopbackHTTP: phoneHubAllowsLoopbackHTTP,
            readToken: { [weak self] in self?.phoneHubTokens.load() },
            respondHTTP: { [weak link] request in
                link?.respond(to: request) ?? .status(503)
            },
            openSSE: { [weak link] key, page, sendsProof in
                link?.openBridgeStream(key: key, page: page, sendsProof: sendsProof) ?? PhoneStream()
            },
            buildAssets: { [weak self, weak link] in
                guard let self, let link else { return [] }
                return link.staticAssets(for: self.loadKittens()).map {
                    PhoneHubClient.AssetEntry(path: $0.path, type: $0.type, body: $0.body)
                }
            },
            buildAuth: { [weak link] in
                guard let link else {
                    return PhoneHubClient.AuthPayload(pairedHashes: [], vapidPrivateKey: "", vapidPublicKey: "", pushSubscriptions: [])
                }
                return PhoneHubClient.AuthPayload(
                    pairedHashes: link.door.pairedHashes,
                    vapidPrivateKey: link.pushes.privateKey,
                    vapidPublicKey: link.pushes.publicKey,
                    pushSubscriptions: link.pushes.savedSubscriptions
                )
            },
            buildSnapshot: { [weak self, weak link] in
                let contents = self?.buildPhoneHubSnapshot()
                return link?.door.hasPhones == true ? contents : contents?.withoutWords
            },
            applyReconcile: { [weak self] actions in
                self?.applyPhoneHubReconcile(actions) ?? []
            },
            now: now,
            makeSocket: openPhoneHubSocket
        )
        client.onStatusChange = { [weak self] next in
            self?.phoneHubStatusChanged(next)
        }
        link.onAuthChanged = { [weak client] in client?.phonesChanged() }
        phoneHub = client
        phoneHubStatus = client.status
        refreshPhoneHubRepositories()
        client.start()
    }

    func refreshPhoneHubRepositories() {
        guard phoneHub != nil, phoneHubRepoTask == nil else { return }
        phoneHubRepoTask = Task { [weak self, backend] in
            guard let self else { return }
            defer { self.phoneHubRepoTask = nil }
            let paths = Set(self.loadKittens().flatMap { [$0.folder, $0.project] }.filter { !$0.isEmpty })
            var map: [String: String] = [:]
            for path in paths {
                if let repo = await backend.repository(atPath: path), !repo.isEmpty {
                    map[FolderPath.standard(path)] = repo
                }
            }
            if map != self.phoneHubRepositories {
                self.phoneHubRepositories = map
                self.phoneHub?.scheduleSnapshotSync()
            }
        }
    }

    func applyPendingPhoneHubReads(in threads: [AgentThread]) {
        guard !pendingPhoneHubReadAt.isEmpty else { return }
        var changed = false
        let currentNow = now()
        for thread in threads {
            guard let pending = pendingPhoneHubReadAt[thread.id] else { continue }
            let moment = thread.lastRunEndedAt ?? thread.updatedAt
            if moment <= pending.readAt {
                if inbox.markRead([thread]) { changed = true }
            } else {
                pendingPhoneHubReadAt[thread.id] = nil
            }
        }
        pendingPhoneHubReadAt = pendingPhoneHubReadAt.filter { currentNow.timeIntervalSince($0.value.queuedAt) <= 120 }
        if changed {
            keepInbox()
            channels.refresh()
        }
    }

    func phoneHubStatusChanged(_ next: PhoneHubClient.Status) {
        phoneHubStatus = next
        guard let currentHealth = health else { return }
        let existing = currentHealth.first { $0.check == HealthCheck.phoneHub }
        if case .connecting = next, existing?.ok == false {
            return
        }
        let expected = currentPhoneHubHealth().map(HealthCheck.phoneHubFinding)
        if existing == expected {
            phoneHubHealthTask?.cancel()
            phoneHubHealthTask = nil
            return
        }
        schedulePhoneHubHealthRefresh(immediate: next == .connected)
    }

    private func schedulePhoneHubHealthRefresh(immediate: Bool) {
        phoneHubHealthTask?.cancel()
        let delay = immediate ? 0 : phoneHubHealthDebounce
        phoneHubHealthTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
            guard let self, !Task.isCancelled else { return }
            self.phoneHubHealthTask = nil
            guard self.health != nil else { return }
            await self.runHealthCheck(asksServer: false)
        }
    }

    func stopPhoneHub() {
        phoneHubHealthTask?.cancel()
        phoneHubHealthTask = nil
        phoneHubRepoTask?.cancel()
        phoneHubRepoTask = nil
        phoneHub?.stop()
        phoneHub = nil
        phoneHubStatus = nil
    }

    func buildPhoneHubSnapshot() -> PhoneHubContents {
        let kittens = loadKittens()
        let book = channels.snapshot(threads: latestThreads)
        let priorities = readPriorities(kittens.filter { !$0.planned })
        let config = PhoneHubSnapshot.Config(
            macEnvironmentID: phone?.t3[.mac],
            serverSendsScreen: settings.server?.sendsScreen == true,
            privateFolders: settings.privateFolders,
            quickModel: settings.quickModel,
            frontierModel: settings.frontierModel,
            fallbackModel: hubFallbackModelChoice,
            workMode: frontierMode(carrying: nil),
            channelNotifications: settings.channelNotifications,
            notifyFinished: settings.notifyFinished,
            doNotDisturb: settings.doNotDisturb,
            followUpBehavior: settings.followUpBehavior,
            lockdown: settings.lockdown,
            usageLine: claudeUsageLine,
            usage: phoneUsage,
            claudeFallbackResetAt: activeClaudeFallback?.resetAt,
            you: MessagesInk.pictureDataURI,
            userStoppedRuns: inbox.userStoppedRuns,
            repositoryByPath: phoneHubRepositories,
            serverFolders: (backend as? BothMachines)?.serverFolders ?? [],
            now: now()
        )
        return PhoneHubSnapshot.build(book: book, kittens: kittens, priorities: priorities, config: config)
    }

    func applyPhoneHubReconcile(_ actions: [[String: Any]]) -> [String] {
        var applied: [String] = []
        var changedInbox = false
        var authChanged = false
        let threadsByID = Dictionary(uniqueKeysWithValues: latestThreads.map { ($0.id, $0) })

        for action in actions {
            guard let id = action["id"] as? String, let kind = action["kind"] as? String else { continue }
            let actionAtMs = (action["at"] as? Double) ?? (action["at"] as? Int).map(Double.init)
            let actionAt = actionAtMs.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now()
            switch kind {
            case "seen":
                if let threadID = action["threadId"] as? String {
                    recordPendingPhoneHubRead(threadID: threadID, readAt: actionAt)
                    if let thread = threadsByID[threadID], (thread.lastRunEndedAt ?? thread.updatedAt) <= actionAt {
                        if inbox.markRead([thread]) { changedInbox = true }
                    }
                }
            case "markRead":
                if let ids = action["threadIds"] as? [String] {
                    for threadID in ids {
                        recordPendingPhoneHubRead(threadID: threadID, readAt: actionAt)
                    }
                    let matched = ids.compactMap { threadsByID[$0] }.filter { ($0.lastRunEndedAt ?? $0.updatedAt) <= actionAt }
                    if !matched.isEmpty, inbox.markRead(matched) { changedInbox = true }
                }
            case "markUnread":
                if let threadID = action["threadId"] as? String {
                    pendingPhoneHubReadAt[threadID] = nil
                    if let fromID = action["fromId"] as? String {
                        let book = channels.snapshot(threads: latestThreads)
                        let messageIDs = book.threads[threadID]?.messages.map(\.id) ?? [fromID]
                        inbox.markUnread(threadID, from: fromID, of: messageIDs)
                    } else {
                        inbox.markThreadUnread(threadID)
                    }
                    changedInbox = true
                }
            case "clearInbox":
                if let rawKind = action["inboxKind"] as? String, let inboxKind = InboxEntry.Kind(rawValue: rawKind) {
                    if let rows = action["rows"] as? [[String: Any]] {
                        inbox.clear(inboxKind, showing: Set(rows.compactMap { $0["shown"] as? String }), at: now())
                    } else {
                        inbox.clear(inboxKind, thereAt: actionAt, at: now())
                    }
                    changedInbox = true
                }
            case "doneReport":
                if removeRow(id, asOf: action, at: actionAt, because: .done) { changedInbox = true }
            case "repliedReport":
                if inbox.entries.contains(where: { $0.id == id }) {
                    if removeRow(id, asOf: action, at: actionAt, because: .replied) { changedInbox = true }
                } else if let threadID = action["threadId"] as? String {
                    for entry in inbox.entries where entry.threadID == threadID && entry.needsYou {
                        if removeRow(entry.id, asOf: action, at: actionAt, because: .replied) { changedInbox = true }
                    }
                }
            case "dismissChange", "ignoreAsk", "ignoreChoose":
                let isIgnore = (action["value"] as? String ?? "ignore") == "ignore"
                if isIgnore {
                    let words = action["words"] as? String
                    if let existing = inbox.entries.first(where: { $0.id == id }) {
                        if Self.isAbout(existing.shown, raisedAt: existing.newsAt, action, at: actionAt) {
                            inbox.remove(id, because: .ignored, ignoredWords: words ?? (action["shown"] != nil ? existing.wordsMark : nil), at: now())
                            changedInbox = true
                        }
                        if action["request"] as? String != existing.request, action["shown"] == nil || words != nil {
                            if settle(action, ignoredWords: words) { changedInbox = true }
                        }
                    } else if action["shown"] == nil || words != nil {
                        if settle(action, ignoredWords: words) { changedInbox = true }
                    }
                } else {
                    let exit = Self.reconcileExit(kind: kind, value: action["value"] as? String)
                    if removeRow(id, asOf: action, at: actionAt, because: exit) { changedInbox = true }
                    if settle(action) { changedInbox = true }
                }
            case "ignoreApproval":
                let isIgnore = (action["value"] as? String ?? "ignore") == "ignore"
                if isIgnore, action["shown"] as? String != nil {
                    guard let asked = approvals.pending.first(where: { $0.id == id }),
                          Self.isAbout(asked.shown, raisedAt: asked.createdAt, action, at: actionAt)
                    else { break }
                }
                let hadApprovals = !approvals.isEmpty
                dropPhonePush(alertID: id)
                approvals.ignore(id)
                approvalsChanged(hadApprovals: hadApprovals)
            case "ideaAction":
                let value = action["value"] as? String
                if value == "ignore" {
                    let words = action["words"] as? String
                    if let idea = inbox.ideas.first(where: { $0.id == id }) {
                        if Self.isAbout(idea.shown, raisedAt: idea.at, action, at: actionAt) {
                            inbox.removeIdea(id, suppressForDays: false, ignoredWords: words ?? (action["shown"] != nil ? idea.wordsMark : nil), at: now())
                            changedInbox = true
                        }
                        if action["request"] as? String != idea.request, action["shown"] == nil || words != nil {
                            if settle(action, ignoredWords: words) { changedInbox = true }
                        }
                    } else if action["shown"] == nil || words != nil {
                        if settle(action, ignoredWords: words) { changedInbox = true }
                    }
                } else {
                    if let idea = inbox.ideas.first(where: { $0.id == id }), Self.isAbout(idea.shown, raisedAt: idea.at, action, at: actionAt) {
                        inbox.removeIdea(id, suppressForDays: value == "no", at: now())
                        changedInbox = true
                    }
                    if settle(action, saidNo: value == "no") { changedInbox = true }
                }
            case "shadesRoute":
                if let routeDict = action["route"] as? [String: Any], let route = decodeReconcileRoute(routeDict) {
                    if !inbox.shadesRoutes.contains(where: { $0.id == route.id }) {
                        inbox.recordRoute(route)
                        changedInbox = true
                    }
                }
            case "pushSubscribe":
                if let subDict = action["subscription"] as? [String: Any],
                   let endpoint = subDict["endpoint"] as? String,
                   let p256dh = subDict["p256dh"] as? String,
                   let auth = subDict["auth"] as? String
                {
                    let subscription = WebPush.Subscription(endpoint: endpoint, p256dh: p256dh, auth: auth)
                    if let phone, phone.door.hasPhones, phone.pushes.subscribe(subscription) {
                        authChanged = true
                    }
                }
            default:
                break
            }
            applied.append(action["key"] as? String ?? id)
        }

        if changedInbox {
            keepInbox()
            inboxChanged()
        }
        if authChanged {
            phoneHub?.syncAuthNow()
        }
        return applied
    }

    private func settle(_ action: [String: Any], saidNo: Bool = false, ignoredWords: String? = nil) -> Bool {
        guard let request = action["request"] as? String, let threadID = action["threadId"] as? String else { return false }
        return inbox.settle(request, in: threadID, saidNo: saidNo, ignoredWords: ignoredWords, at: now(), title: title(ofThread:))
    }

    private static func reconcileExit(kind: String, value: String?) -> WaitingVisit.Exit {
        if kind == "ignoreChoose" { return .chosen }
        switch value {
        case "accept": return .allowed
        case "decline": return .denied
        default: return .ignored
        }
    }

    private func removeRow(_ id: String, asOf action: [String: Any], at pressed: Date, because exit: WaitingVisit.Exit) -> Bool {
        guard let entry = inbox.entries.first(where: { $0.id == id }), Self.isAbout(entry.shown, raisedAt: entry.newsAt, action, at: pressed) else { return false }
        inbox.remove(id, because: exit, at: now())
        return true
    }

    private static func isAbout(_ card: ShownCard, raisedAt: Date, _ action: [String: Any], at pressed: Date) -> Bool {
        (action["shown"] as? String).map { $0 == card.proof } ?? (raisedAt <= pressed)
    }

    private func recordPendingPhoneHubRead(threadID: String, readAt: Date) {
        let currentNow = now()
        if let existing = pendingPhoneHubReadAt[threadID] {
            pendingPhoneHubReadAt[threadID] = PendingHubRead(readAt: max(existing.readAt, readAt), queuedAt: currentNow)
        } else {
            pendingPhoneHubReadAt[threadID] = PendingHubRead(readAt: readAt, queuedAt: currentNow)
        }
    }

    private func decodeReconcileRoute(_ dict: [String: Any]) -> ShadesRoute? {
        guard let id = dict["id"] as? String,
              let asked = dict["asked"] as? String,
              let rawKind = dict["kind"] as? String,
              let kind = ShadesRoute.Kind(rawValue: rawKind)
        else { return nil }
        let atMs = (dict["at"] as? Double) ?? (dict["at"] as? Int).map(Double.init) ?? (now().timeIntervalSince1970 * 1000)
        let updatedMs = (dict["updatedAt"] as? Double) ?? (dict["updatedAt"] as? Int).map(Double.init) ?? atMs
        return ShadesRoute(
            id: id,
            asked: asked,
            at: Date(timeIntervalSince1970: atMs / 1000),
            updatedAt: Date(timeIntervalSince1970: updatedMs / 1000),
            kind: kind,
            answer: dict["answer"] as? String,
            kittenID: dict["kittenID"] as? String,
            kittenName: dict["kittenName"] as? String,
            threadID: dict["threadID"] as? String,
            threadTitle: dict["threadTitle"] as? String,
            note: dict["note"] as? String,
            fileLeftOut: (dict["fileLeftOut"] as? Bool) ?? false,
            hasFiles: dict["hasFiles"] as? Bool,
            filesFromPhone: dict["hasFiles"] as? Bool
        )
    }

    private func reachPhone(quiet: Bool) async -> Bool {
        guard let port = phoneListening, let link = phone else { return false }
        let result: Result<String, Error>? = await onTailscale { [weak self, servePhone] in
            guard self?.phone === link else { return nil }
            do {
                return .success(try await servePhone(port))
            } catch {
                return .failure(error)
            }
        }.value
        guard phone === link else { return false }
        switch result {
        case .success(let address)?:
            phoneAddress = address
            return true
        case .failure(let error)?:
            if !quiet { say(CatWords.phoneProblem(error)) }
            return false
        case nil:
            return false
        }
    }

    @discardableResult
    private func onTailscale<Value>(_ ask: @escaping () async -> Value) -> Task<Value, Never> {
        let previous = phoneTailscale
        let turn = Task { () -> Value in
            await previous?.value
            return await ask()
        }
        phoneTailscale = Task { _ = await turn.value }
        return turn
    }
}
