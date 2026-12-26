import AppKit
import ShadesContext
import ShadesCore
import ShadesT3
import ShadesVoice

MainActor.assumeIsolated {
    Launch.began = .now()
    if let words = DevFlags.mailWords { MailCommand.run(words) }
    if let server = DevFlags.serverWords { DevFlags.save { try DevFlags.keepServer(server, in: Settings.fileURL) } }
    if let phoneHub = DevFlags.phoneHubWords { DevFlags.savePhoneHub(phoneHub) }
    if let word = DevFlags.serverScreenWord { DevFlags.save { try DevFlags.keepServerScreen(word, in: Settings.fileURL) } }
    if let words = DevFlags.syncCommandWords { DevFlags.save { try DevFlags.keepSyncCommand(words, in: Settings.fileURL) } }
    if let words = DevFlags.privateFolderWords { DevFlags.save { try DevFlags.keepPrivateFolders(words, in: Settings.fileURL) } }
    let app = NSApplication.shared
    app.appearance = NSAppearance(named: .darkAqua)

    let wantsDemo = CommandLine.arguments.contains("--demo")
    Offstage.isOn = DevFlags.staysOffstage()
    if DevFlags.staysBehind() { NeverInFront.keep(app) } else { app.setActivationPolicy(.regular) }
    if DevFlags.wantsChannelsCheck { DevFlags.checkChannels() }
    if let picture = DevFlags.pictureFile { DevFlags.savePicture(from: picture) }
    if let folder = DevFlags.iconFolder { DevFlags.drawIcon(into: folder) }
    if wantsDemo, let folder = DevFlags.channelsImageFolder {
        ChannelImages.draw(to: folder)
        exit(0)
    }
    let stage = AppStage(cat: Launch.putOnScreen(CatController()))
    let controller: AppController
    var driver: DemoDriver?
    var presence: MacPresence?

    if wantsDemo {
        let parts = Demo.make()
        controller = AppController(dependencies: parts.dependencies, stage: stage)
        driver = DemoDriver(parts: parts, controller: controller, stage: stage)
        stage.channelsReadPriorities = DemoChannels.priorities
        controller.readPriorities = DemoChannels.priorities
    } else {
        let keepsToItself = !DevFlags.isInstalledApp()
        let signIn = DevFlags.signInService()
        let backend = T3Backend(credentials: KeychainCredentialStore(service: signIn), label: keepsToItself ? "Shades trial" : "Shades", revokesSignInsItDidntMake: !keepsToItself)
        let context = ScreenContextProvider(regionLook: .opal)
        let voice = ParakeetVoiceEngine()
        let keys = KeyHoldMonitor()
        let macPresence = MacPresence()
        presence = macPresence
        let inboxFile = Settings.directory.appendingPathComponent("inbox.json")
        let inboxWriter = keepsToItself ? nil : InboxWriter(file: inboxFile)
        let notifications = keepsToItself ? nil : NeedsYouNotifications()
        if !keepsToItself {
            Settings.moveKittensToFullAccessOnce()
            Settings.saveModelsMovedToNewDefaults()
        }
        var settings = Settings.load()
        MessagesInk.picture = YourPicture.load()
        if keepsToItself { settings.phone = false }
        var lockdownForThisRun = DevFlags.lockdownKitten.flatMap { name in Kittens.load().first { $0.name == name } }.map { Lockdown(kitten: $0.id) }
        if let lockdownForThisRun { settings.lockdown = lockdownForThisRun }
        let tailscale = keepsToItself ? nil : TailscaleServe(port: PhoneLink.port)
        let server = settings.server.map {
            T3Backend(server: $0, credentials: KeychainCredentialStore(service: DevFlags.serverSignInService()), label: keepsToItself ? "Shades trial" : "Shades", revokesSignInsItDidntMake: !keepsToItself)
        }
        let real = AppController(
            dependencies: AppDependencies(
                backend: server.map { BothMachines(mac: backend, server: $0, sendsScreen: settings.server?.sendsScreen == true, privacy: ServerPrivacy(settings.privateFolders)) } ?? backend,
                server: server,
                runSync: { await SyncCommand.run($0) },
                context: context,
                voice: voice,
                inserter: TextInserter(),
                keys: keys,
                settings: settings,
                saveSettings: { changed in
                    if changed.lockdown?.kitten != lockdownForThisRun?.kitten { lockdownForThisRun = nil }
                    if !DevFlags.wantsFlow { try? changed.saveKeepingWhatOnlyTheFlagsSet(isInstalledApp: !keepsToItself, lockdownForThisRun: lockdownForThisRun) }
                },
                screenTip: { context.takeJavaScriptTip() },
                kittens: { Kittens.load() },
                systemFacts: { await SystemHealth.facts() },
                fileExists: { FileManager.default.fileExists(atPath: $0) },
                screenBlockGaps: { ScreenBlock.gaps(in: FileManager.default.contents(atPath: $0 + "/.claude/settings.json")) },
                routerFolder: { try? RouterBlock.prepare(Settings.directory.appendingPathComponent("router", isDirectory: true)) },
                reportHealth: { findings, lockdown in
                    guard !keepsToItself else { return }
                    let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
                    let report = HealthCheck.report(findings, pid: getpid(), version: version, at: Date(), lockdown: lockdown)
                    SystemHealth.write(report, to: Settings.directory.appendingPathComponent("health.json"))
                },
                kittensCheckSummary: { KittensCheck.readSummary() },
                inbox: keepsToItself ? Inbox(since: .distantFuture) : Inbox.load(from: inboxFile, now: Date()),
                lastRan: Inbox.lastSaved(in: inboxFile) ?? .distantPast,
                saveInbox: { inbox in
                    inboxWriter?.schedule(inbox)
                },
                flushInbox: {
                    inboxWriter?.flush()
                },
                claudeLimit: keepsToItself ? ClaudeUsageLimit() : ClaudeUsageLimit.load(),
                saveClaudeLimit: { limit in
                    if !keepsToItself, !DevFlags.wantsFlow { try? limit.save() }
                },
                usageLimits: { await backend.usageLimits() },
                usageSummary: { try await backend.usageSummary($0) },
                claudeUsageNotice: keepsToItself ? ClaudeUsageNotice() : ClaudeUsageNotice.load(),
                saveClaudeUsageNotice: { notice in
                    if !keepsToItself, !DevFlags.wantsFlow { try? notice.save() }
                },
                hidesTestThreads: !DevFlags.wantsFlow,
                notify: { notifications?.post($0) },
                notifyUsage: { id, title, body in notifications?.post(id: id, title: title, body: body) },
                withdrawNotifications: { notifications?.withdraw($0) },
                clearNotifications: { notifications?.clear() },
                phoneKeys: keepsToItself ? MemoryPhoneKeys() : KeychainPhoneKeys(),
                phoneHubTokens: keepsToItself ? MemoryPhoneHubTokens() : KeychainPhoneHubTokens(service: DevFlags.phoneHubService()),
                servePhone: { port in
                    guard let tailscale else { throw TailscaleServe.Problem(errorDescription: "Only the installed copy of me goes on your tailnet.") }
                    return try await tailscale.serve(to: port)
                },
                stopServingPhone: { await tailscale?.stop() },
                sendPush: { request in
                    (try? await URLSession(configuration: .ephemeral).data(for: request)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
                },
                isAtMac: { macPresence.isAtMac() },
                phonePushHold: keepsToItself ? PhonePushHold() : PhonePushHold.load(),
                savePhonePushHold: { hold in
                    if !keepsToItself, !DevFlags.wantsFlow { try? hold.save() }
                },
                recentFiles: { RecentFiles.find() },
                webPicture: { await WebPicture.fetch($0) }
            ),
            stage: stage
        )
        controller = real
        inboxWriter?.setOnSaveResult { [weak real] ok in
            Task { @MainActor in real?.inboxSaveFailed = !ok }
        }
        macPresence.onLeave = { [weak real] in real?.macLeft() }
        macPresence.onWake = { [weak real] in real?.macWoke() }
        macPresence.onSystemSleep = { [weak real] in real?.macWillSleep() }
        macPresence.onSystemWake = { [weak real] in real?.macDidWake() }
        stage.channelsReadPriorities = { Priorities.read(for: $0) }
        if !keepsToItself { stage.channelsDraftStore = DraftStore.live() }
        real.readPriorities = { Priorities.read(for: $0) }
        notifications?.onClick = { [weak real] in real?.showInMessages($0) }
        keys.onEscape = { [weak stage] in
            MainActor.assumeIsolated { stage?.escapeFromEventTap() }
        }
        voice.onSetupProgress = { [weak real] progress in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { real?.fetchingEars(progress.stage == .ready ? nil : progress.fraction) }
            }
        }
        Task { [weak real] in
            let projects = (try? await backend.projects()) ?? []
            real?.projectNames = projects.map(\.title).filter { $0 != "No project" }
        }
        stage.menuBar.extras = [
            MenuBar.Extra(title: "Check Myself") { real.checkMyselfPressed() },
            MenuBar.Extra(title: "Permissions…", action: Setup.openSettingsForWhatsMissing),
            MenuBar.Extra(title: "Keyboard Settings…", action: KeyHoldMonitor.openKeyboardSettings),
            MenuBar.Extra(title: "Restart") {
                stage.flushDrafts()
                inboxWriter?.flush()
                Setup.restart()
            },
        ]
    }

    stage.controller = controller
    let delegate = AppDelegate(controller: controller, menuBar: stage.menuBar)
    app.delegate = delegate
    Hotkeys.shared.claimsKeys = !wantsDemo && !DevFlags.wantsFlow
    stage.start()
    controller.start()
    driver?.start(script: !CommandLine.arguments.contains("--no-script"))
    if DevFlags.wantsChannels { controller.channelsPressed() }
    if !wantsDemo {
        if DevFlags.wantsFlow {
            DevFlags.run(on: controller)
        } else {
            controller.startHealthChecks()
            Setup.runOnFirstLaunch {
                let globeIsFree = controller.settings.dictateKey != .fn || KeyHoldMonitor.globeAction == .doNothing
                controller.say(globeIsFree ? CatWords.setUp : "\(CatWords.setUp) \(CatWords.globeTip)")
            }
        }
    }

    withExtendedLifetime((stage, controller, driver, delegate, presence)) {
        app.run()
    }
}
