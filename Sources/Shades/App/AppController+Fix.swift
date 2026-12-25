import CoreGraphics
import Foundation
import ShadesCore

extension AppController {
    static let fixTitle = "Fix: "

    func fixPressed() {
        flow = Task { await beginFix() }
    }

    func beginFix() async {
        guard !picking else { return }
        picking = true
        defer { picking = false }
        stage.hideInput()
        guard let region = await context.pickRegion() else { return }
        let onOwnWindow = stage.isOwnWindow(at: region)
        stage.catRun(toRegion: region) {}
        let capture = await startLook(CaptureOptions(includeElements: false, focusRegion: region)).value
        let snapshot = capture.snapshot ?? ScreenSnapshot(focusRegion: region)

        let leftOut = lockdownLeavesScreenOut
        let appWindowCanSee = leftOut && onOwnWindow && snapshot.hasAppWindow && mayCaptureChannelsWindow() && lockedDownKitten.map { mayHaveAppWindow($0) } == true
        let canSee = (!leftOut && !snapshot.isPrivate && snapshot.screenshotJPEG != nil) || appWindowCanSee
        let caption: String
        if let error = capture.error {
            caption = CatWords.problem(error, while: .seeing)
        } else if snapshot.isPrivate && !appWindowCanSee {
            caption = CatWords.privateApp
        } else if leftOut && !appWindowCanSee {
            caption = CatWords.cantSeeYourScreen(lockedDownKitten?.name ?? frontierName)
        } else if !canSee {
            caption = screenBlockedBy ?? CatWords.needsScreenRecording
        } else {
            caption = CatWords.fixCaption(modelName: lockedDownKitten?.name ?? frontierName)
        }
        fixIsOpen = true
        showBox(InputRequest(
            placeholder: canSee ? CatWords.fixPlaceholder(talkKey: settings.talkKey) : CatWords.tellMeWhatsWrong,
            caption: caption,
            allowsEmpty: canSee,
            onSubmit: { [weak self] description in
                self?.fixIsOpen = false
                self?.sendFix(description, snapshot: snapshot, onOwnWindow: onOwnWindow)
            },
            onCancel: { [weak self] in
                guard let self else { return }
                fixIsOpen = false
                if !catIsAway { stage.catGoHome() }
            }
        ))
    }

    var lockdownLeavesScreenOut: Bool {
        guard settings.lockdown != nil else { return false }
        guard let kitten = lockedDownKitten else { return true }
        if let id = settings.lockdown?.thread {
            return latestThreads.first { $0.id == id }.map { !mayHaveScreen($0) } ?? true
        }
        return !mayHaveScreen(kitten)
    }

    func sendFix(_ description: String, snapshot: ScreenSnapshot, onOwnWindow: Bool = false) {
        defer { catGoesHomeSoon() }
        if settings.lockdown != nil {
            let shared: ScreenSnapshot?
            if !lockdownLeavesScreenOut {
                shared = snapshot.isEmpty ? nil : snapshot
            } else if onOwnWindow, snapshot.hasAppWindow, mayCaptureChannelsWindow() {
                var appOnly = snapshot.appWindowOnly
                appOnly?.isViewingAppWindow = true
                shared = appOnly
            } else {
                shared = nil
            }
            return sendLockedDown(description.isEmpty ? CatWords.fixThis : description, snapshot: shared)
        }
        let shared = snapshot.isEmpty ? nil : snapshot
        let said = description.isEmpty ? nil : description
        let path = saveScreenshot(of: shared)
        let what = said ?? shared?.appName.map { "Something in \($0)" } ?? "Something on screen"
        startFrontier(
            title: "\(Self.fixTitle)\(what)",
            text: Prompts.fix(description: said, snapshot: shared, screenshotPath: path, onOwnWindow: onOwnWindow, mailTool: MailCommand.tool),
            snapshot: shared
        )
    }

    private func catGoesHomeSoon() {
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Self.settleSeconds * 1_000_000_000))
            if !catIsAway { stage.catGoHome() }
        }
    }
}
