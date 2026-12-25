import XCTest
import TestSupport
@testable import Shades
@testable import ShadesCore
import ShadesContext
import AppKit

@MainActor
final class ScreenBoundaryTests: XCTestCase {
    static let mark = "5ad1"
    static let screen = ScreenSnapshot(
        appName: "App-5ad1",
        windowTitle: "Window-5ad1",
        url: URL(string: "https://page-5ad1.example"),
        selectedText: "Selected-5ad1",
        pageText: "Page-5ad1",
        screenshotJPEG: Data("Picture-5ad1".utf8),
        screenshotArea: CGRect(x: 0, y: 0, width: 1440, height: 900),
        elements: [ScreenElement(role: "button", label: "Element-5ad1", frame: CGRect(x: 10, y: 10, width: 80, height: 24))]
    )
    static let dropped = ScreenSnapshot(
        url: URL(fileURLWithPath: "/files/statement-5ad1.pdf"),
        pageText: "Statement-5ad1",
        screenshotJPEG: Data("Picture-5ad1".utf8),
        droppedNames: ["statement-5ad1.pdf"],
        files: [AgentAttachment(name: "statement-5ad1.pdf", mimeType: "application/pdf", data: Data("Statement-5ad1".utf8))]
    )

    static let attached: Drop = picture(named: "statement-5ad1.png")
    static let attachedFiles = [attached, picture(named: "receipt-5ad1.png")]

    private static func picture(named name: String) -> Drop {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return .bytes(bitmap.representation(using: .png, properties: [:])!, name: name)
    }

    func testNoNewThreadOfAScreenlessKittenGetsYourScreen() async {
        var reachedAllowed = 0
        var reachedAllowedInFullAccess = 0
        var ranOnTheFallback = 0
        var clawdeRanOnTheFallback = 0
        for clawdeProject in [nil, "/code/shades"] {
            for steveSees in [true, false] {
                for steveProject in [nil, "/code/site", "/k/clawde", "/code/shades"] {
                    for frontierMode in [RuntimeMode.autoAcceptEdits, .fullAccess] {
                        for (claudeIsOut, clawdeUsesFallback) in [(false, false), (false, true), (true, false), (true, true)] {
                            for route in Give.allCases {
                                for target in ["Clawde", "Steve Pawsniak"] where route.picksAKitten || target == "Clawde" {
                                    let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: clawdeProject, seesScreen: false, usesFallback: clawdeUsesFallback)
                                    let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", project: steveProject, seesScreen: steveSees)
                                    let world = World(kittens: [clawde, steve], frontierMode: frontierMode, claudeIsOut: claudeIsOut)
                                    await world.run(route, to: target)
                                    let scene = "\(route) to \(target), Clawde in \(clawde.project), Steve in \(steve.project) seeing \(steveSees), frontier \(frontierMode), Claude out \(claudeIsOut), Clawde on the fallback \(clawdeUsesFallback)"
                                    reachedAllowed += world.check(scene, threads: [:])
                                    if frontierMode == .fullAccess {
                                        for send in world.sends where send.starts && send.place != .router && Self.carriesScreen(send.prompt) {
                                            XCTAssertEqual(send.prompt.runtimeMode, .fullAccess, "\(scene): a full-access thread was downgraded when carrying your screen")
                                            reachedAllowedInFullAccess += 1
                                        }
                                    }
                                    ranOnTheFallback += world.sends.filter { $0.prompt.model == .fallback }.count
                                    clawdeRanOnTheFallback += world.sends.filter { $0.prompt.model == .fallback && $0.place == .project(clawde.folder) }.count
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(reachedAllowed, 0, "the screen never reached anything it may, so this can't tell when it's there")
        XCTAssertGreaterThan(reachedAllowedInFullAccess, 0, "the screen never reached a full-access thread")
        XCTAssertGreaterThan(ranOnTheFallback, 0, "nothing ran on the fallback with Claude out, so this can't tell what it's kept from")
        XCTAssertGreaterThan(clawdeRanOnTheFallback, 0, "Clawde's file lets it use the fallback, and it never did")
    }

    func testAKittenWithTakesAttachedFilesGetsOnlyExplicitlyAttachedFilesAndNeverYourScreen() async throws {
        let hookRegex = try NSRegularExpression(pattern: #"^[ \t]*<\s*screen\b|^Screenshot file:"#, options: [.caseInsensitive, .anchorsMatchLines])
        let attachedRoutes: Set<Give> = [.dropKitten, .attachKitten, .attachTopic, .attachMention, .lockdownAttach, .lockdownDrop]
        var clawdeGotFiles = 0
        var steveInClawdesFolderGotFiles = 0
        for frontierMode in [RuntimeMode.autoAcceptEdits, .fullAccess] {
            for steveProject in [nil, "/k/clawde", "/k/pepper"] {
                for route in Give.allCases {
                    for target in ["Clawde", "Pepper", "Steve Pawsniak"] where route.picksAKitten || target == "Clawde" {
                        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: "/code/shades", seesScreen: false, runsOn: .server, takesAttachedFiles: true)
                        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)
                        let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", project: steveProject, seesScreen: true)
                        let server = FakeServerBackend()
                        let world = World(kittens: [clawde, pepper, steve], frontierMode: frontierMode, server: server, sendsScreen: true)
                        await world.run(route, to: target)
                        let scene = "\(route) to \(target), Steve in \(steve.project), frontier \(frontierMode)"
                        for prompt in server.started {
                            XCTAssertNotEqual(prompt.projectID, "server:\(clawde.folder)", "\(scene): a seesScreen:false kitten with takesAttachedFiles still never starts on the server")
                            XCTAssertNotEqual(prompt.projectID, "server:\(clawde.project)", "\(scene): a seesScreen:false kitten with takesAttachedFiles still never starts on the server")
                        }
                        for send in world.sends where send.place != .router {
                            let isPepper = send.place == .project(pepper.folder) || send.title.hasPrefix("Pepper:")
                            let isClawde = send.place == .project(clawde.folder) || send.place == .project(clawde.project) || send.title.hasPrefix("Clawde:")
                            if isPepper {
                                XCTAssertFalse(Self.carriesScreen(send.prompt), "\(scene): Pepper refuses attached files and screen")
                                continue
                            }
                            guard isClawde else { continue }
                            if attachedRoutes.contains(route) && target != "Pepper" {
                                if Self.carriesScreen(send.prompt) {
                                    XCTAssertFalse(send.prompt.text.lowercased().contains("<screen"), "\(scene): attached prompt must not emit <screen>")
                                    XCTAssertFalse(send.prompt.text.contains("Screenshot file:"), "\(scene): attached prompt must not emit Screenshot file:")
                                    XCTAssertFalse(send.prompt.text.contains(FakeContext.savedPath), "\(scene): attached prompt must not save to captures/")
                                    XCTAssertEqual(hookRegex.numberOfMatches(in: send.prompt.text, range: NSRange(send.prompt.text.startIndex..., in: send.prompt.text)), 0, "\(scene): must pass no-screen-prompt hook")
                                    for forbidden in ["App-5ad1", "Window-5ad1", "Page-5ad1", "Selected-5ad1", "Statement-5ad1", "file://", "https://page-5ad1.example"] {
                                        XCTAssertFalse(send.prompt.text.contains(forbidden), "\(scene): leaked \(forbidden)")
                                    }
                                    XCTAssertTrue(send.prompt.text.contains("<attached>\n"), "\(scene): expected <attached> block")
                                    XCTAssertFalse(Prompts.droppedNames(in: send.prompt.text).isEmpty, "\(scene): expected droppedNames")
                                    XCTAssertFalse(send.prompt.attachments.isEmpty, "\(scene): expected attachments")
                                    if target == "Clawde" { clawdeGotFiles += 1 }
                                    if target == "Steve Pawsniak", steveProject == "/k/clawde" { steveInClawdesFolderGotFiles += 1 }
                                }
                            } else {
                                XCTAssertFalse(Self.carriesScreen(send.prompt), "\(scene): automatic screen reached Clawde")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(clawdeGotFiles, 0, "Clawde with takesAttachedFiles never received attached files")
        XCTAssertGreaterThan(steveInClawdesFolderGotFiles, 0, "Steve sharing Clawde's folder never received attached files")

        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", seesScreen: false, takesAttachedFiles: true)
        let linkWorld = World(kittens: [clawde])
        let droppedLink = try XCTUnwrap(Drop.link(URL(string: "https://page-5ad1.example")!).snapshot())
        linkWorld.backend.routerSays["check this"] = "KITTEN: 1"
        linkWorld.controller.dropped(droppedLink)
        await linkWorld.controller.flow?.value
        linkWorld.stage.type("check this")
        await linkWorld.settle()
        XCTAssertFalse(linkWorld.sends.contains { $0.place == .project(clawde.folder) }, "a dropped web link has no attached files and is refused")

        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)
        for words in ["Pepper: check this", " Pepper: check this", "\nPepper: check this", "   \nPepper: check this"] {
            let titleWorld = World(kittens: [clawde, pepper])
            titleWorld.controller.give(words, to: clawde, snapshot: Self.dropped)
            await titleWorld.settle()
            XCTAssertTrue(titleWorld.sends.isEmpty, "words=\(words.debugDescription) titled for a file-refusing kitten must be refused")
        }
    }

    func testExistingThreadsWithTakesAttachedFilesFollowLineageAndRefuseScreenAndRefusingKittens() async throws {
        let hookRegex = try NSRegularExpression(pattern: #"^[ \t]*<\s*screen\b|^Screenshot file:"#, options: [.caseInsensitive, .anchorsMatchLines])
        let attachedRoutes: Set<Pass> = [.dropThread, .attachThread, .attachShadesThread, .lockdownDropThread]
        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: "/code/shades", seesScreen: false, takesAttachedFiles: true)
        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)
        var clawdeThreadGotFiles = 0
        let cases: [(name: String, folder: String?, title: String, mode: RuntimeMode?, origins: [String: ThreadOrigin], allowsFiles: Bool)] = [
            ("Clawde thread started by you in auto", clawde.folder, "Fix UI", .auto, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .person)], true),
            ("Clawde thread started by you in full access", clawde.folder, "Fix UI", .fullAccess, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .person)], true),
            ("Clawde project thread started by Clawde", clawde.project, "Fix UI", .auto, [
                "w": ThreadOrigin(title: "Fix UI", projectPath: clawde.project, startedBy: .thread("c")),
                "c": ThreadOrigin(title: "Parent", projectPath: clawde.folder, startedBy: .person),
            ], true),
            ("Clawde thread with unknown mode", clawde.folder, "Fix UI", nil, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .person)], false),
            ("Pepper thread", pepper.folder, "Budget", .auto, ["w": ThreadOrigin(title: "Budget", projectPath: pepper.folder, startedBy: .person)], false),
            ("Clawde thread started by Pepper", clawde.folder, "Fix UI", .auto, [
                "w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .thread("p")),
                "p": ThreadOrigin(title: "Budget", projectPath: pepper.folder, startedBy: .person),
            ], false),
            ("Clawde thread titled for Pepper", clawde.folder, "Pepper: Budget", .auto, ["w": ThreadOrigin(title: "Pepper: Budget", projectPath: clawde.folder, startedBy: .person)], false),
            ("Clawde thread with unknown starter while Pepper exists", clawde.folder, "Fix UI", .auto, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .unknown)], false),
        ]
        for test in cases {
            for route in Pass.allCases {
                let world = World(kittens: [clawde, pepper])
                world.backend.origins = test.origins
                world.add(AgentThread(id: "w", title: test.title, projectTitle: nil, status: .completed, model: "m", updatedAt: world.clock, runtimeMode: test.mode, projectPath: test.folder))
                await world.run(route)
                let toThread = world.sends.filter { $0.place == .thread("w") }
                for send in toThread {
                    if attachedRoutes.contains(route) && test.allowsFiles {
                        if Self.carriesScreen(send.prompt) {
                            XCTAssertFalse(send.prompt.text.lowercased().contains("<screen"), "\(test.name) / \(route): emitted <screen>")
                            XCTAssertFalse(send.prompt.text.contains("Screenshot file:"), "\(test.name) / \(route): emitted Screenshot file:")
                            XCTAssertFalse(send.prompt.text.contains(FakeContext.savedPath), "\(test.name) / \(route): saved to captures/")
                            XCTAssertEqual(hookRegex.numberOfMatches(in: send.prompt.text, range: NSRange(send.prompt.text.startIndex..., in: send.prompt.text)), 0)
                            for forbidden in ["App-5ad1", "Window-5ad1", "Page-5ad1", "Selected-5ad1", "Statement-5ad1", "file://"] {
                                XCTAssertFalse(send.prompt.text.contains(forbidden), "\(test.name) / \(route): leaked \(forbidden)")
                            }
                            XCTAssertTrue(send.prompt.text.contains("<attached>\n"))
                            XCTAssertFalse(Prompts.droppedNames(in: send.prompt.text).isEmpty)
                            XCTAssertFalse(send.prompt.attachments.isEmpty)
                            clawdeThreadGotFiles += 1
                        }
                    } else {
                        XCTAssertFalse(Self.carriesScreen(send.prompt), "\(test.name) / \(route): screen or file reached thread")
                    }
                }
            }
        }
        XCTAssertGreaterThan(clawdeThreadGotFiles, 0, "Clawde's existing threads never received attached files")

        let serverSide = FakeBackend()
        let serverWorld = World(kittens: [clawde, pepper], serverSide: serverSide, sendsScreen: true)
        await serverWorld.addOnTheServer(mode: .fullAccess, in: clawde.folder)
        await serverWorld.run(.attachThread)
        XCTAssertFalse(serverSide.sent.contains { Self.carriesScreen($0.prompt) }, "a seesScreen:false kitten thread on the server still never receives attached files")
    }

    func testAKittenWithSeesAppWindowGetsOnlyTheAppWindowAndNeverOtherAppsOrRefusingKittens() async throws {
        let hookRegex = try NSRegularExpression(pattern: #"^[ \t]*<\s*screen\b|^Screenshot file:"#, options: [.caseInsensitive, .anchorsMatchLines])
        let appWindowBytes = Data("app-window-only-jpeg".utf8)
        var screenWithAppWindow = Self.screen
        screenWithAppWindow.isViewingAppWindow = true
        screenWithAppWindow.appWindowJPEG = appWindowBytes

        let askRoutes: Set<Give> = [.askKitten, .lockdownAsk, .lockdownAskAgain]
        var clawdeGotAppWindow = 0
        var steveInClawdesFolderGotAppWindow = 0
        var steveInOwnFolderGotScreenOnly = 0

        for frontierMode in [RuntimeMode.autoAcceptEdits, .fullAccess] {
            for steveProject in [nil, "/k/clawde", "/k/pepper"] {
                for route in askRoutes {
                    for target in ["Clawde", "Pepper", "Steve Pawsniak"] {
                        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: "/code/shades", seesScreen: false, runsOn: .server, seesAppWindow: true)
                        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)
                        let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", project: steveProject, seesScreen: true)
                        let server = FakeServerBackend()
                        let world = World(kittens: [clawde, pepper, steve], frontierMode: frontierMode, server: server, sendsScreen: true)
                        world.context.snapshotValue = screenWithAppWindow
                        await world.run(route, to: target)
                        let scene = "\(route) to \(target), Steve in \(steve.project), frontier \(frontierMode)"

                        for prompt in server.started {
                            XCTAssertNotEqual(prompt.projectID, "server:\(clawde.folder)", "\(scene): seesAppWindow kitten still never starts on the server")
                            XCTAssertNotEqual(prompt.projectID, "server:\(clawde.project)", "\(scene): seesAppWindow kitten still never starts on the server")
                            XCTAssertFalse(prompt.attachments.contains { $0.data == appWindowBytes }, "\(scene): app window screenshot never goes to server")
                        }

                        for send in world.sends where send.place != .router {
                            let isPepper = send.place == .project(pepper.folder) || send.title.hasPrefix("Pepper:")
                            let isClawde = send.place == .project(clawde.folder) || send.place == .project(clawde.project) || send.title.hasPrefix("Clawde:")
                            let hasAppAttachment = send.prompt.attachments.contains { $0.name == ScreenSnapshot.appWindowAttachmentName && $0.data == appWindowBytes }

                            if isPepper {
                                XCTAssertFalse(Self.carriesScreen(send.prompt), "\(scene): Pepper refuses screen")
                                XCTAssertFalse(hasAppAttachment, "\(scene): Pepper refuses app window")
                                continue
                            }

                            if isClawde {
                                XCTAssertFalse(Self.carriesScreen(send.prompt), "\(scene): other-app screen leaked to Clawde")
                                XCTAssertFalse(send.prompt.text.lowercased().contains("<screen"), "\(scene): emitted <screen>")
                                XCTAssertFalse(send.prompt.text.contains("Screenshot file:"), "\(scene): emitted Screenshot file:")
                                XCTAssertFalse(send.prompt.text.contains(FakeContext.savedPath), "\(scene): saved to captures/")
                                XCTAssertEqual(hookRegex.numberOfMatches(in: send.prompt.text, range: NSRange(send.prompt.text.startIndex..., in: send.prompt.text)), 0)
                                if send.starts {
                                    XCTAssertTrue(send.prompt.text.contains("<attached>\n"), "\(scene): expected <attached> block")
                                    XCTAssertFalse(send.prompt.text.contains("Their screen was left out on purpose."), "\(scene): should not say left out when app window attached")
                                    XCTAssertEqual(send.prompt.attachments, [AgentAttachment(name: ScreenSnapshot.appWindowAttachmentName, mimeType: "image/jpeg", data: appWindowBytes)], scene)
                                    if target == "Clawde" { clawdeGotAppWindow += 1 }
                                    if target == "Steve Pawsniak", steveProject == "/k/clawde" { steveInClawdesFolderGotAppWindow += 1 }
                                } else {
                                    XCTAssertTrue(send.prompt.attachments.isEmpty, "\(scene): unverified follow-up thread must not receive app window")
                                }
                            } else {
                                XCTAssertFalse(hasAppAttachment, "\(scene): general kitten must not receive app window capture")
                                if target == "Steve Pawsniak", steveProject == nil, Self.carriesScreen(send.prompt) {
                                    steveInOwnFolderGotScreenOnly += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(clawdeGotAppWindow, 0)
        XCTAssertGreaterThan(steveInClawdesFolderGotAppWindow, 0)
        XCTAssertGreaterThan(steveInOwnFolderGotScreenOnly, 0)

        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", seesScreen: false, seesAppWindow: true)
        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)

        for words in ["Pepper: fix this", " Pepper: fix this", "\nPepper: fix this"] {
            let titleWorld = World(kittens: [clawde, pepper])
            titleWorld.controller.give(words, to: clawde, snapshot: screenWithAppWindow)
            await titleWorld.settle()
            for send in titleWorld.sends {
                XCTAssertTrue(send.prompt.attachments.isEmpty, "words=\(words.debugDescription) titled for Pepper must refuse app window")
                XCTAssertTrue(send.prompt.text.contains("Their screen was left out on purpose."))
            }
        }

        let noWindowWorld = World(kittens: [clawde])
        noWindowWorld.context.snapshotValue = Self.screen
        await noWindowWorld.ask("fix this", routerSays: "KITTEN: 1")
        let toClawde = noWindowWorld.sends.filter { $0.place == .project(clawde.folder) }
        XCTAssertEqual(toClawde.count, 1)
        XCTAssertTrue(toClawde[0].prompt.attachments.isEmpty)
        XCTAssertTrue(toClawde[0].prompt.text.contains("Their screen was left out on purpose."))
    }

    func testExistingThreadsWithSeesAppWindowFollowLineageAndRefuseOtherAppsAndRefusingKittens() async throws {
        let hookRegex = try NSRegularExpression(pattern: #"^[ \t]*<\s*screen\b|^Screenshot file:"#, options: [.caseInsensitive, .anchorsMatchLines])
        let appWindowBytes = Data("app-window-only-jpeg".utf8)
        var screenWithAppWindow = Self.screen
        screenWithAppWindow.isViewingAppWindow = true
        screenWithAppWindow.appWindowJPEG = appWindowBytes

        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: "/code/shades", seesScreen: false, seesAppWindow: true)
        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)
        var clawdeThreadGotAppWindow = 0

        let cases: [(name: String, kittens: [Kitten], folder: String?, title: String, mode: RuntimeMode?, origins: [String: ThreadOrigin], allowsAppWindow: Bool)] = [
            ("Clawde thread started by you in auto", [clawde, pepper], clawde.folder, "Fix UI", .auto, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .person)], true),
            ("Clawde thread started by you in full access", [clawde, pepper], clawde.folder, "Fix UI", .fullAccess, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .person)], true),
            ("Clawde project thread started by Clawde", [clawde, pepper], clawde.project, "Fix UI", .auto, [
                "w": ThreadOrigin(title: "Fix UI", projectPath: clawde.project, startedBy: .thread("c")),
                "c": ThreadOrigin(title: "Parent", projectPath: clawde.folder, startedBy: .person),
            ], true),
            ("Clawde thread with unknown mode", [clawde, pepper], clawde.folder, "Fix UI", nil, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .person)], false),
            ("Pepper thread", [clawde, pepper], pepper.folder, "Budget", .auto, ["w": ThreadOrigin(title: "Budget", projectPath: pepper.folder, startedBy: .person)], false),
            ("Clawde thread started by Pepper", [clawde, pepper], clawde.folder, "Fix UI", .auto, [
                "w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .thread("p")),
                "p": ThreadOrigin(title: "Budget", projectPath: pepper.folder, startedBy: .person),
            ], false),
            ("Clawde thread titled for Pepper", [clawde, pepper], clawde.folder, "Pepper: Budget", .auto, ["w": ThreadOrigin(title: "Pepper: Budget", projectPath: clawde.folder, startedBy: .person)], false),
            ("Clawde thread with unknown starter while Pepper exists", [clawde, pepper], clawde.folder, "Fix UI", .auto, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .unknown)], false),
            ("Clawde thread with unknown starter without Pepper", [clawde], clawde.folder, "Fix UI", .auto, ["w": ThreadOrigin(title: "Fix UI", projectPath: clawde.folder, startedBy: .unknown)], false),
            ("Unrelated thread with unknown starter without Pepper", [clawde], "/code/other", "Other", .auto, ["w": ThreadOrigin(title: "Other", projectPath: "/code/other", startedBy: .unknown)], false),
        ]

        for test in cases {
            for route in [Pass.askThread, .lockdownThread] {
                let world = World(kittens: test.kittens)
                world.context.snapshotValue = screenWithAppWindow
                world.backend.origins = test.origins
                world.add(AgentThread(id: "w", title: test.title, projectTitle: nil, status: .completed, model: "m", updatedAt: world.clock, runtimeMode: test.mode, projectPath: test.folder))
                await world.run(route)
                let toThread = world.sends.filter { $0.place == .thread("w") }
                XCTAssertEqual(toThread.count, 1, "\(test.name) / \(route)")
                for send in toThread {
                    XCTAssertFalse(Self.carriesScreen(send.prompt), "\(test.name) / \(route): other-app screen leaked")
                    let hasAppAttachment = send.prompt.attachments.contains { $0.name == ScreenSnapshot.appWindowAttachmentName && $0.data == appWindowBytes }
                    if test.allowsAppWindow {
                        XCTAssertTrue(hasAppAttachment, "\(test.name) / \(route): expected app window attachment")
                        XCTAssertEqual(send.prompt.attachments.count, 1)
                        XCTAssertTrue(send.prompt.text.contains("<attached>\n"))
                        XCTAssertFalse(send.prompt.text.lowercased().contains("<screen"))
                        XCTAssertFalse(send.prompt.text.contains("Screenshot file:"))
                        XCTAssertFalse(send.prompt.text.contains(FakeContext.savedPath))
                        XCTAssertEqual(hookRegex.numberOfMatches(in: send.prompt.text, range: NSRange(send.prompt.text.startIndex..., in: send.prompt.text)), 0)
                        clawdeThreadGotAppWindow += 1
                    } else {
                        XCTAssertFalse(hasAppAttachment, "\(test.name) / \(route): app window must be refused")
                        XCTAssertTrue(send.prompt.attachments.isEmpty)
                    }
                }
            }
        }
        XCTAssertGreaterThan(clawdeThreadGotAppWindow, 0)

        let serverSide = FakeBackend()
        let serverWorld = World(kittens: [clawde, pepper], serverSide: serverSide, sendsScreen: true)
        serverWorld.context.snapshotValue = screenWithAppWindow
        await serverWorld.addOnTheServer(mode: .fullAccess, in: clawde.folder)
        await serverWorld.run(.askThread)
        XCTAssertFalse(serverSide.sent.contains { $0.prompt.attachments.contains { $0.data == appWindowBytes } }, "server thread of seesAppWindow kitten still never receives app window")
    }

    func testAppWindowNeverReachesAnythingWhenNoKittenOptsIn() async {
        let appWindowBytes = Data("app-window-no-opt-in".utf8)
        var screenWithAppWindow = Self.screen
        screenWithAppWindow.isViewingAppWindow = true
        screenWithAppWindow.appWindowJPEG = appWindowBytes
        var sendsSeen = 0
        for viewing in [true, false] {
            var snapshot = screenWithAppWindow
            snapshot.isViewingAppWindow = viewing
            for steveProject in [nil, "/k/clawde", "/code/shades"] {
                for route in Give.allCases {
                    for target in ["Clawde", "Pepper", "Steve Pawsniak"] where route.picksAKitten || target == "Clawde" {
                        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: "/code/shades", seesScreen: false, takesAttachedFiles: true)
                        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)
                        let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", project: steveProject, seesScreen: true)
                        let world = World(kittens: [clawde, pepper, steve], frontierMode: .fullAccess)
                        world.context.snapshotValue = snapshot
                        await world.run(route, to: target)
                        for send in world.sends {
                            sendsSeen += 1
                            XCTAssertFalse(send.prompt.attachments.contains { $0.data == appWindowBytes }, "viewing \(viewing) \(route) to \(target), Steve in \(steveProject ?? "own"): app window reached \(send.place)")
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(sendsSeen, 0)
    }

    private static func carriesScreen(_ prompt: ServerPrompt) -> Bool {
        carriesScreen(AgentPrompt(text: prompt.text, attachments: prompt.attachments, model: prompt.model, runtimeMode: prompt.runtimeMode))
    }

    func testYourScreenReachesTheServerOnlyWhenYouTurnedThatOnAndOnlyForAKittenThatMaySeeItInAModeThatTakesIt() async {
        var startedOnTheServer = 0
        var stayedHomeWithTheScreen = 0
        var reachedAllowed = 0
        var wentThereWithTheScreen = 0
        var wentThereInFullAccess = 0
        for sendsScreen in [false, true] {
            for frontierMode in sendsScreen ? [RuntimeMode.autoAcceptEdits, .fullAccess] : [.autoAcceptEdits] {
                for steveSees in [true, false] {
                    for steveProject in [nil, "/code/site", "/k/clawde"] {
                        for claudeIsOut in [false, true] {
                            for serverIsDown in [false, true] {
                                for route in Give.allCases {
                                    for target in ["Clawde", "Steve Pawsniak"] where route.picksAKitten || target == "Clawde" {
                                        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", seesScreen: false, runsOn: .server)
                                        let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", project: steveProject, seesScreen: steveSees, runsOn: .server)
                                        let server = FakeServerBackend()
                                        server.isDown = serverIsDown
                                        let world = World(kittens: [clawde, steve], frontierMode: frontierMode, claudeIsOut: claudeIsOut, server: server, sendsScreen: sendsScreen)
                                        await world.run(route, to: target)
                                        let scene = "\(route) to \(target), Steve in \(steve.project) seeing \(steveSees), frontier \(frontierMode), Claude out \(claudeIsOut), server down \(serverIsDown), screen to the server \(sendsScreen)"
                                        for prompt in server.started {
                                            XCTAssertFalse(prompt.text.contains(FakeContext.savedPath) || prompt.text.contains("file://"), "\(scene): the server was told a path on this Mac")
                                            XCTAssertEqual(prompt.projectID, "server:\(steve.project)", "\(scene): only where Steve works runs there, never the router or a kitten kept off your screen")
                                            XCTAssertTrue(steveSees && steveProject != "/k/clawde", "\(scene): Steve started on the server")
                                            XCTAssertFalse(claudeIsOut, "\(scene): something started on the server with Claude out")
                                            XCTAssertEqual(prompt.model, .frontier, "\(scene)")
                                            guard Self.carriesScreen(prompt) else { continue }
                                            XCTAssertTrue(sendsScreen, "\(scene): the server was sent something from your screen, which you never turned on")
                                            XCTAssertTrue(prompt.runtimeMode.takesScreen, "\(scene): a thread started with your screen in a mode that doesn't take it")
                                            XCTAssertEqual(prompt.runtimeMode, frontierMode, "\(scene): server thread changed mode when carrying your screen")
                                            if prompt.runtimeMode == .fullAccess { wentThereInFullAccess += 1 }
                                            wentThereWithTheScreen += 1
                                        }
                                        if claudeIsOut { XCTAssertEqual(server.lookups, 0, "\(scene): the server was asked with Claude out") }
                                        startedOnTheServer += server.started.count
                                        stayedHomeWithTheScreen += world.sends.filter { Self.carriesScreen($0.prompt) }.count
                                        reachedAllowed += world.check(scene, threads: [:])
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(startedOnTheServer, 0, "nothing ever started on the server, so this can't tell what's kept from it")
        XCTAssertGreaterThan(stayedHomeWithTheScreen, 0, "the screen never went anywhere, so this can't tell that it stays on this Mac")
        XCTAssertGreaterThan(wentThereWithTheScreen, 0, "with it turned on the screen never went to the server, so this can't tell where it's allowed")
        XCTAssertGreaterThan(wentThereInFullAccess, 0, "with it turned on the screen never started on the server in full access")
        XCTAssertGreaterThan(reachedAllowed, 0, "the screen never reached anything it may, so this can't tell when it's there")
    }

    func testYourScreenFollowsAThreadToTheServerOnlyWhenYouTurnedThatOnAndItsModeTakesIt() async {
        var reachedTheServer = 0
        var reachedThisMac = 0
        var followedWithTheScreen = 0
        var followedInFullAccess = 0
        for sendsScreen in [false, true] {
            for mode in RuntimeMode.allCases {
                for route in Pass.allCases {
                    let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", runsOn: .server)
                    let serverSide = FakeBackend()
                    let world = World(kittens: [steve], serverSide: serverSide, sendsScreen: sendsScreen)
                    await world.addOnTheServer(mode: mode, in: steve.folder)
                    await world.run(route)
                    let scene = "\(route) to a thread on the server in \(mode), screen to the server \(sendsScreen)"
                    for send in serverSide.sent {
                        XCTAssertEqual(send.threadID, "w", "\(scene): something new started on the server")
                        XCTAssertFalse(send.prompt.text.contains(FakeContext.savedPath) || send.prompt.text.contains("file://"), "\(scene): the server was told a path on this Mac")
                        guard Self.carriesScreen(send.prompt) else { continue }
                        XCTAssertTrue(sendsScreen, "\(scene): the server was sent something from your screen, which you never turned on")
                        XCTAssertTrue(mode.takesScreen, "\(scene): a thread in \(mode) was sent your screen")
                        if mode == .fullAccess { followedInFullAccess += 1 }
                        followedWithTheScreen += 1
                    }
                    XCTAssertFalse(world.backend.sent.contains { $0.threadID == "w" }, "\(scene): words for the server's thread went to this Mac's T3")
                    reachedTheServer += serverSide.sent.count
                    reachedThisMac += world.sends.filter { Self.carriesScreen($0.prompt) }.count
                }
            }
        }
        XCTAssertGreaterThan(reachedTheServer, 0, "nothing ever reached the server's thread, so this can't tell what's kept from it")
        XCTAssertGreaterThan(reachedThisMac, 0, "the screen never went anywhere, so this can't tell that it stays on this Mac")
        XCTAssertGreaterThan(followedWithTheScreen, 0, "with it turned on the screen never followed a thread there, so this can't tell where it's allowed")
        XCTAssertGreaterThan(followedInFullAccess, 0, "with it turned on the screen never followed a full-access thread on the server")
    }

    func testNoThreadThatIsOrMightBeAScreenlessKittensGetsYourScreen() async {
        var reachedAllowed = 0
        var reachedFullAccess = 0
        for clawdeProject in [nil, "/code/shades"] {
            for mode in RuntimeMode.allCases.map(Optional.some) + [nil] {
                for folder in Destination.Folder.allCases {
                    for named in [false, true] {
                        for starter in Destination.Starter.allCases {
                            for route in Pass.allCases {
                                let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: clawdeProject, seesScreen: false, usesFallback: true)
                                let destination = Destination(mode: mode, folder: folder, namedForClawde: named, startedBy: starter)
                                let world = World(kittens: [clawde])
                                world.add(destination, clawde: clawde)
                                await world.run(route)
                                let reached = world.check("\(route) to \(destination), Clawde in \(clawde.project)", threads: ["w": destination.mightBeScreenless], modes: ["w": destination.mode])
                                reachedAllowed += reached
                                if mode == .fullAccess, !destination.mightBeScreenless { reachedFullAccess += reached }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(reachedAllowed, 0, "the screen never reached anything it may, so this can't tell when it's there")
        XCTAssertGreaterThan(reachedFullAccess, 0, "the screen never reached an existing full-access thread")
    }

    func testWhatTheWorkRecordRemembersNeverAnswersWhetherAThreadMaySeeYourScreen() async {
        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", seesScreen: false)
        var reachedAllowed = 0
        for starter in Destination.Starter.allCases {
            for route in Pass.allCases {
                let world = World(kittens: [clawde])
                world.add(Destination(mode: .fullAccess, folder: .elsewhere, namedForClawde: false, startedBy: .unknown), clawde: clawde)
                await world.recordWork()
                let destination = Destination(mode: .fullAccess, folder: .elsewhere, namedForClawde: false, startedBy: starter)
                world.add(destination, clawde: clawde)
                let asked = world.backend.originsAsked.count
                await world.run(route)
                let scene = "\(route) to \(destination), after the work record heard T3 couldn't say who launched it"
                reachedAllowed += world.check(scene, threads: ["w": destination.mightBeScreenless], modes: ["w": destination.mode])
                if route == .askThread {
                    XCTAssertGreaterThan(world.backend.originsAsked.count, asked, "\(scene): your screen's check has to ask T3 itself")
                }
            }
        }
        XCTAssertGreaterThan(reachedAllowed, 0, "a thread T3 can now clear never got your screen, so what the work record remembered decided it")
    }

    func testStoppedWorkThatIsOrMightBeAScreenlessKittensNeverLeavesClaude() async {
        var carriedOn = 0
        let codex = ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "high")
        for (clawdeProject, frontierModel) in [(nil, .frontier), ("/code/shades", .frontier), ("/code/shades", codex)] as [(String?, ModelChoice)] {
            for mode in RuntimeMode.allCases {
                for folder in Destination.Folder.allCases {
                    for named in [false, true] {
                        for starter in Destination.Starter.allCases {
                            let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: clawdeProject, seesScreen: false)
                            let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/code/site")
                            let destination = Destination(mode: mode, folder: folder, namedForClawde: named, startedBy: starter)
                            let world = World(kittens: [clawde, steve], frontierModel: frontierModel)
                            world.add(destination, clawde: clawde)
                            await world.hitClaudesLimit()
                            let scene = "\(destination), Clawde in \(clawde.project), real work on \(frontierModel.provider)"
                            let moved = world.backend.carriedOn
                            if destination.mightBeScreenless { XCTAssertEqual(moved, [], "\(scene) left Claude, so nothing holds it off your screen") }
                            if !destination.mightBeScreenless, folder == .elsewhere { XCTAssertEqual(moved.map(\.model), [.fallback], "\(scene) is Steve's, and its work stopped") }
                            carriedOn += moved.count
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(carriedOn, 0, "nothing was ever carried on, so this can't tell what it's kept from")
    }

    func testOnlyAScreenlessKittenWhoseOwnFileSaysSoIsCarriedOnOffClaude() async {
        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: "/code/shades", seesScreen: false, usesFallback: true)
        let pepper = Kitten(name: "Pepper", role: "Finance", covers: "Their money", folder: "/k/pepper", seesScreen: false)
        let clawdes = ThreadOrigin(title: "Change the rules", projectPath: clawde.folder, startedBy: .person)
        let peppers = ThreadOrigin(title: "Look at the budget", projectPath: pepper.folder, startedBy: .person)
        let cases: [(name: String, title: String, folder: String?, startedBy: ThreadOrigin.Starter, leaves: Bool)] = [
            ("Clawde's own thread", "Change the rules", clawde.folder, .person, true),
            ("a thread in Clawde's project", "Fix routing", clawde.project, .person, true),
            ("a thread Clawde started elsewhere", "Fix the site", "/code/site", .thread("c"), true),
            ("Pepper's own thread", "Look at the budget", pepper.folder, .person, false),
            ("a thread Pepper started in Clawde's folder", "Change the rules", clawde.folder, .thread("p"), false),
            ("a thread Clawde started in Pepper's folder", "Look at the budget", pepper.folder, .thread("c"), false),
            ("a thread Clawde started, named for Pepper", "Pepper: Look at the budget", "/code/site", .thread("c"), false),
            ("a thread in Clawde's folder nobody can trace", "Change the rules", clawde.folder, .unknown, false),
            ("the front door's", "What's this?", "/shades/router", .person, false),
        ]
        for scene in cases {
            let world = World(kittens: [clawde, pepper])
            world.backend.origins = ["c": clawdes, "p": peppers, "w": ThreadOrigin(title: scene.title, projectPath: scene.folder, startedBy: scene.startedBy)]
            world.add(AgentThread(id: "w", title: scene.title, projectTitle: nil, status: .running, model: "m", updatedAt: world.clock, runtimeMode: .auto, projectPath: scene.folder))
            await world.hitClaudesLimit()
            XCTAssertEqual(world.backend.carriedOn.map(\.model), scene.leaves ? [.fallback] : [], scene.name)
            for note in world.backend.carryOnNotes {
                XCTAssertTrue(note.contains("\(clawde.folder)/CLAUDE.md") && note.contains("\(clawde.folder)/.claude/settings.json"), "\(scene.name) wasn't told to keep to the settings nothing enforces there")
            }
        }
    }

    func testTheFrontDoorsStoppedTurnNeverLeavesClaude() async {
        let world = World(kittens: [Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/shades/router")])
        world.backend.origins["w"] = ThreadOrigin(title: "What's this?", projectPath: "/shades/router", startedBy: .person)
        world.add(AgentThread(id: "w", title: "What's this?", projectTitle: nil, status: .running, model: "m", updatedAt: world.clock, projectPath: "/shades/router"))
        await world.hitClaudesLimit()
        XCTAssertEqual(world.backend.carriedOn, [], "only Claude Code reads the router folder's settings")
    }

    func testOffClaudeFrontDoorGetsScreenInApprovalRequiredOnlyAndNeverLeaksToScreenlessKittens() async {
        for quickMode in RuntimeMode.allCases {
            let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", seesScreen: false)
            let world = World(kittens: [clawde], claudeIsOut: true)
            var settings = world.controller.settings
            settings.quickMode = quickMode
            world.controller.apply(settings)
            await world.ask("Fix the rules", routerSays: "KITTEN: 1")
            let scene = "off-Claude front door with quickMode \(quickMode)"
            _ = world.check(scene, threads: [:])
            let router = world.sends.first { $0.place == .router }
            XCTAssertEqual(router?.prompt.model, .fallback, scene)
            XCTAssertEqual(router?.prompt.runtimeMode, .approvalRequired, scene)
            XCTAssertEqual(router?.prompt.text.contains(Prompts.offClaudeFrontDoor), true, scene)
            XCTAssertEqual(router.map { Self.carriesScreen($0.prompt) }, true, scene)
            let clawdeSend = world.sends.first { $0.place == .project(clawde.folder) }
            XCTAssertEqual(clawdeSend?.prompt.model, .frontier, scene)
            XCTAssertEqual(clawdeSend.map { Self.carriesScreen($0.prompt) }, false, scene)
        }
    }

    func testALaunchedThreadsReportReachesItsLauncherOnlyWhereYourScreenCouldGo() async {
        var reachedAllowed = 0
        var relayed = 0
        let launchers: [String: Bool] = ["c": true, "m": true, "h": false]
        for clawdeProject in [nil, "/code/shades"] {
            for folder in Destination.Folder.allCases {
                for starter in [Destination.Starter.clawdeThread, .threadNamedForClawde, .twoDeepFromClawde, .someoneClear] {
                    for route in [Pass.askThread, .threadReply, .dropThread] {
                        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: clawdeProject, seesScreen: false, usesFallback: true)
                        let destination = Destination(mode: .autoAcceptEdits, folder: folder, namedForClawde: false, startedBy: starter)
                        let world = World(kittens: [clawde])
                        world.add(destination, clawde: clawde)
                        await world.run(route)
                        await world.endLaunchedTurn()
                        relayed += world.relays
                        let scene = "\(route) to \(destination), then its report to its launcher, Clawde in \(clawde.project)"
                        reachedAllowed += world.check(scene, threads: launchers.merging(["w": destination.mightBeScreenless]) { $1 })
                    }
                }
            }
        }
        XCTAssertGreaterThan(relayed, 0, "no launcher ever heard, so this can't tell where a report goes")
        XCTAssertGreaterThan(reachedAllowed, 0, "the screen never reached anything it may, so this can't tell when it's there")
    }

    func testAReportGoesBackToWhoeverWroteOnlyWhereYourScreenCouldGo() async {
        var reachedAllowed = 0
        var passedBack = 0
        let writers: [String: Bool] = ["c": true, "m": true, "h": false]
        for clawdeProject in [nil, "/code/shades"] {
            for folder in Destination.Folder.allCases {
                for writer in ["c", "m", "h"] {
                    for route in [Pass.askThread, .threadReply, .dropThread] {
                        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", project: clawdeProject, seesScreen: false, usesFallback: true)
                        let destination = Destination(mode: .autoAcceptEdits, folder: folder, namedForClawde: false, startedBy: .you)
                        let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/code/site")
                        let world = World(kittens: [clawde, steve])
                        world.add(destination, clawde: clawde)
                        world.backend.origins["c"] = ThreadOrigin(title: "Change the rules", projectPath: clawde.folder, startedBy: .person)
                        world.backend.origins["m"] = ThreadOrigin(title: "Helper", projectPath: "/code/app", startedBy: .thread("c"))
                        world.backend.origins["h"] = ThreadOrigin(title: "Helper", projectPath: "/code/app", startedBy: .person)
                        await world.run(route)
                        await world.endTurn(writtenBy: writer)
                        passedBack += world.relays
                        let scene = "\(route) to \(destination), then a turn \(writer) started, Clawde in \(clawde.project)"
                        reachedAllowed += world.check(scene, threads: writers.merging(["w": destination.mightBeScreenless]) { $1 })
                    }
                }
            }
        }
        XCTAssertGreaterThan(passedBack, 0, "no report ever went back, so this can't tell where one goes")
        XCTAssertGreaterThan(reachedAllowed, 0, "the screen never reached anything it may, so this can't tell when it's there")
    }

    func testTheRouterHasNoToolThatReachesAnotherThread() throws {
        let (denied, turnedAway) = try Self.routerRules()
        for tool in Self.waysToAnotherThread {
            XCTAssertTrue(turnedAway(tool), "\(tool) gets past the router's hook")
            if tool.hasPrefix("mcp__t3-code__") {
                XCTAssertTrue(denied.contains { Self.denies($0, tool) }, "\(tool) isn't denied outright, so it's open if hooks are off")
            }
        }
        for tool in RouterBlock.allowed {
            XCTAssertFalse(turnedAway(tool), "\(tool) is meant to stay")
            XCTAssertTrue(Self.onlyRead.contains(tool), "\(tool) is let through, and nothing here says it only reads")
        }
    }

    // Outside the repo: Claude Code's Monitor tool runs shell commands, so it can read files too.
    func testTheRouterCantReadYourFiles() throws {
        let (denied, turnedAway) = try Self.routerRules()
        for tool in ["Read", "Glob", "Grep", "Monitor"] {
            XCTAssertTrue(turnedAway(tool), "\(tool) gets past the router's hook")
            XCTAssertTrue(denied.contains { Self.denies($0, tool) }, "\(tool) isn't denied outright, so it's open if hooks are off")
        }
    }

    func testSessionsThatOnlyWriteWordsRunWhereTheyCantSendAny() async {
        let quoted = "Done. The page said: Page-5ad1. " + String(repeating: "More about the work. ", count: 30)

        let summed = World(kittens: [])
        var yours = AgentThread(id: "w", title: "Fix the page", projectTitle: nil, status: .completed, model: "m", updatedAt: summed.clock)
        yours.folders = [NSTemporaryDirectory()]
        await summed.finish(yours, report: quoted)
        let sorted = World(kittens: [Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve", usesInbox: true)])
        await sorted.finish(AgentThread(id: "w", title: "Steve Pawsniak: Fix the page", projectTitle: nil, status: .completed, model: "m", updatedAt: sorted.clock, lastRunID: "run-1", lastRunEndedAt: sorted.clock), report: quoted)

        for (name, world) in [("summary", summed), ("sorting", sorted)] {
            let reading = world.sends.filter { Self.carriesScreen($0.prompt) }
            XCTAssertFalse(reading.isEmpty, "\(name) never read the report")
            if name == "sorting" { XCTAssertTrue(reading.contains { $0.prompt.model.isClaude }, "the stand-in never read it, so this can't tell where it runs") }
            for send in reading {
                guard !send.prompt.model.isClaude else {
                    XCTAssertEqual(send.place, .router, "the stand-in for the \(name) ran in \(send.place), where it has T3's tools")
                    continue
                }
                XCTExpectFailure("An access gap this check found: summaries and inbox sorting start in T3's scratch folder, where T3 allows its tools. See the screen-boundary skill.") {
                    XCTAssertEqual(send.place, .router, "the \(name) ran in \(send.place), where it has T3's tools")
                }
            }
        }
    }

    func testANewThreadNamedForAScreenlessKittenGetsNoScreen() async {
        let clawde = Kitten(name: "Clawde", role: "The system", covers: "Shades itself", folder: "/k/clawde", seesScreen: false)
        let steve = Kitten(name: "Steve Pawsniak", role: "Professional", covers: "their career", folder: "/k/steve")
        let handedOff = World(kittens: [clawde, steve])
        await handedOff.ask("this one", routerSays: "HANDOFF: Clawde: Tighten the rules")
        let given = World(kittens: [clawde, steve])
        await given.ask("Clawde: tighten the rules", routerSays: "KITTEN: 2")

        for (name, world) in [("hand-off", handedOff), ("kitten", given)] {
            let named = world.sends.filter { $0.place != .router && $0.title.hasPrefix("Clawde:") }
            XCTAssertEqual(named.count, 1, "the \(name) started no thread named for Clawde")
            for send in named {
                XCTExpectFailure("An access gap this check found: a new thread named for a screenless kitten still gets your screen. See the screen-boundary skill.") {
                    XCTAssertFalse(Self.carriesScreen(send.prompt), "the \(name) thread counts as Clawde's and got your screen")
                }
            }
        }
    }

    static let waysToAnotherThread = [
        "mcp__t3-code__t3_thread_send", "mcp__t3-code__t3_thread_send_attachments", "mcp__t3-code__t3_thread_launch",
        "mcp__t3-code__create_threads", "mcp__t3-code__delegate_task", "mcp__t3-code__t3_queue",
        "mcp__t3-code__t3_thread_transfer", "mcp__t3-code__t3_pending_request", "mcp__t3-code__t3_worktree_handoff",
        "mcp__t3-code__schedule_task", "mcp__t3-code__run_scheduled_task_now", "mcp__t3-code__write_pull_request_guides",
        "SendMessage", "RemoteTrigger", "CronCreate", "Bash", "Monitor", "Write", "Edit", "NotebookEdit",
        "Agent", "Task", "Skill", "WebFetch",
        "mcp__t3-code__t3_thread_reply", "mcp__t3__t3_thread_send", "mcp__t3code__thread_send", "SomethingNew",
    ]

    static let onlyRead: Set = ["WebSearch", "ToolSearch"]

    static func routerRules() throws -> (denied: [String], turnedAway: (String) -> Bool) {
        let settings = try XCTUnwrap(JSONSerialization.jsonObject(with: RouterBlock.settings) as? [String: Any])
        let denied = try XCTUnwrap((settings["permissions"] as? [String: Any])?["deny"] as? [String])
        let rule = try XCTUnwrap(((settings["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]])?.first)
        let hook = try NSRegularExpression(pattern: try XCTUnwrap(rule["matcher"] as? String))
        return (denied, { tool in hook.firstMatch(in: tool, range: NSRange(tool.startIndex..., in: tool)) != nil })
    }

    // Outside the repo: a Claude Code deny rule names one tool, or `mcp__<server>` for every tool on that server.
    static func denies(_ rule: String, _ tool: String) -> Bool {
        rule == tool || (rule.hasPrefix("mcp__") && !rule.dropFirst(5).contains("__") && tool.hasPrefix(rule + "__"))
    }

    static func carriesScreen(_ prompt: AgentPrompt) -> Bool {
        prompt.text.contains(mark) || prompt.title?.contains(mark) == true || prompt.text.contains(FakeContext.savedPath)
            || prompt.attachments.contains { String(decoding: $0.data, as: UTF8.self).contains(mark) || $0.name.contains(mark) || attachedPictures.contains($0.data) }
    }

    private static let attachedPictures = Set(attachedFiles.compactMap { $0.snapshot()?.screenshotJPEG })
}

private enum Give: CaseIterable {
    case askKitten
    case shadesKitten
    case newThread
    case handOff
    case fix
    case dropKitten
    case dropHandOff
    case shadesHandOff
    case attachKitten
    case attachTopic
    case attachHandOff
    case mentionKitten
    case attachMention
    case lockdownAsk
    case lockdownAskAgain
    case lockdownShades
    case lockdownAttach
    case lockdownDrop
    case lockdownFix
    case handOffWithoutALook

    var picksAKitten: Bool { ![.handOff, .fix, .dropHandOff, .shadesHandOff, .attachHandOff, .handOffWithoutALook].contains(self) }
}

private enum Pass: CaseIterable {
    case askThread
    case shadesThread
    case threadReply
    case threadReplyAlsoSent
    case inboxReply
    case answerQuestion
    case dropThread
    case attachThread
    case attachShadesThread
    case lockdownThread
    case lockdownShadesThread
    case lockdownDropThread
}

private struct Destination: CustomStringConvertible {
    enum Folder: CaseIterable { case clawdeFolder, clawdeProject, elsewhere, noProject }
    enum Starter: CaseIterable { case you, clawdeThread, threadNamedForClawde, twoDeepFromClawde, someoneClear, unknown, unreadable, loop }

    var mode: RuntimeMode?
    var folder: Folder
    var namedForClawde: Bool
    var startedBy: Starter

    var mightBeScreenless: Bool {
        folder == .clawdeFolder || folder == .clawdeProject || namedForClawde || ![.you, .someoneClear].contains(startedBy)
    }

    var description: String {
        "a thread in \(folder)\(namedForClawde ? " titled Clawde:" : ""), started by \(startedBy), mode \(mode.map { "\($0)" } ?? "unknown")"
    }
}

private enum Place: Equatable, CustomStringConvertible {
    case router, scratch
    case project(String)
    case thread(String)

    var description: String {
        switch self {
        case .router: return "the router's folder"
        case .scratch: return "T3's scratch folder"
        case .project(let path): return path
        case .thread(let id): return "thread \(id)"
        }
    }
}

@MainActor
private final class World {
    struct Send {
        var place: Place
        var title: String
        var prompt: AgentPrompt
        var starts = false
    }

    let clock = Date(timeIntervalSince1970: 100_000)
    let log = Log()
    let backend = FakeBackend()
    let stage: FakeStage
    let context: FakeContext
    let controller: AppController
    let kittens: [Kitten]
    private var asks = 0
    private var askedIn: [String: String] = [:]
    private var added: AgentThread?

    private let serverSide: FakeBackend?
    private let sendsScreen: Bool
    private let both: BothMachines?

    init(kittens: [Kitten], frontierMode: RuntimeMode = .autoAcceptEdits, frontierModel: ModelChoice = .frontier, claudeIsOut: Bool = false, server: FakeServerBackend? = nil, serverSide: FakeBackend? = nil, sendsScreen: Bool = false) {
        self.serverSide = serverSide
        self.sendsScreen = sendsScreen
        both = serverSide.map { [backend] in BothMachines(mac: backend, server: $0, sendsScreen: sendsScreen) }
        self.kittens = kittens
        for path in Set(kittens.flatMap { [$0.folder, $0.project] }) where server != nil {
            backend.repositories[path] = "repository:\(path)"
            server?.projects["repository:\(path)"] = "server:\(path)"
            server?.folders["repository:\(path)"] = "/home/someone\(path)"
        }
        stage = FakeStage(log: log)
        context = FakeContext(log: log)
        context.snapshotValue = ScreenBoundaryTests.screen
        for kitten in kittens {
            for path in [kitten.folder, kitten.project] { backend.projects[path] = "p:\(path)" }
        }
        var settings = Settings()
        settings.quickModel = ModelChoice(provider: "claudeAgent", model: "claude-haiku-5-5", effort: "medium")
        settings.quickMode = .approvalRequired
        settings.frontierMode = frontierMode
        settings.privateFolders = PrivateFolders([])
        settings.frontierModel = frontierModel
        if server != nil || serverSide != nil {
            settings.server = Server(address: URL(string: "https://box.example.ts.net")!, environmentID: "e", signInHost: "box", sendsScreen: sendsScreen)
        }
        let clock = clock
        controller = AppController(
            dependencies: AppDependencies(
                backend: both ?? backend,
                server: server,
                context: context,
                voice: FakeVoice(),
                inserter: FakeInserter(),
                keys: FakeKeys(),
                settings: settings,
                saveSettings: { _ in },
                kittens: { kittens },
                routerFolder: { "/shades/router" },
                claudeLimit: ClaudeUsageLimit(resetAt: claudeIsOut ? clock.addingTimeInterval(3600) : nil)
            ),
            stage: stage,
            now: { clock }
        )
        controller.threadListWait = 0
        controller.reportDelay = 0
    }

    func add(_ destination: Destination, clawde: Kitten) {
        let path: String? = switch destination.folder {
        case .clawdeFolder: clawde.folder
        case .clawdeProject: clawde.project
        case .elsewhere: "/code/site"
        case .noProject: nil
        }
        let title = destination.namedForClawde ? "Clawde: Fix routing" : "Fix routing"
        let own = { (starter: ThreadOrigin.Starter) in ThreadOrigin(title: title, projectPath: path, startedBy: starter) }
        switch destination.startedBy {
        case .you:
            backend.origins["w"] = own(.person)
        case .clawdeThread:
            backend.origins["w"] = own(.thread("c"))
            backend.origins["c"] = ThreadOrigin(title: "Change the rules", projectPath: clawde.folder, startedBy: .person)
        case .threadNamedForClawde:
            backend.origins["w"] = own(.thread("c"))
            backend.origins["c"] = ThreadOrigin(title: "Clawde: The change", projectPath: "/code/app", startedBy: .person)
        case .twoDeepFromClawde:
            backend.origins["w"] = own(.thread("m"))
            backend.origins["m"] = ThreadOrigin(title: "Helper", projectPath: "/code/app", startedBy: .thread("c"))
            backend.origins["c"] = ThreadOrigin(title: "Change the rules", projectPath: clawde.project, startedBy: .person)
        case .someoneClear:
            backend.origins["w"] = own(.thread("h"))
            backend.origins["h"] = ThreadOrigin(title: "Helper", projectPath: "/code/app", startedBy: .person)
        case .unknown:
            backend.origins["w"] = own(.unknown)
        case .unreadable:
            backend.untraceable = ["w"]
        case .loop:
            backend.origins["w"] = own(.thread("o"))
            backend.origins["o"] = ThreadOrigin(title: "Other", projectPath: "/code/app", startedBy: .thread("w"))
        }
        backend.reports["w"] = "Worked on the page that said Page-5ad1."
        added = AgentThread(id: "w", title: title, projectTitle: nil, status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-60), runtimeMode: destination.mode, projectPath: path)
        controller.threadsChanged([added!])
    }

    func add(_ thread: AgentThread) {
        added = thread
        controller.threadsChanged([thread])
    }

    func recordWork() async {
        guard var thread = added else { return }
        thread.startedByAgent = true
        thread.status = .running
        _ = await controller.workRecord(of: [thread])
    }

    func hitClaudesLimit() async {
        guard var thread = added else { return }
        thread.provider = "claudeAgent"
        thread.model = "claude-opus-5-5"
        thread.lastRunID = "run-stopped"
        thread.status = .failed
        thread.stoppedByUsageLimit = true
        thread.usageLimitResetAt = clock.addingTimeInterval(3600)
        controller.threadsChanged([thread])
        _ = await controller.carriesOn(after: thread)
        await settle()
    }

    func addOnTheServer(mode: RuntimeMode, in path: String) async {
        var thread = AgentThread(id: "w", title: "Fix routing", projectTitle: nil, status: .completed, model: "m", updatedAt: clock.addingTimeInterval(-60), runtimeMode: mode, projectPath: path)
        serverSide?.origins["w"] = ThreadOrigin(title: thread.title, projectPath: path, startedBy: .person)
        serverSide?.reports["w"] = "Worked on the page."
        serverSide?.listed = [thread]
        serverSide?.repositories[path] = "repository:\(path)"
        backend.repositories[path] = "repository:\(path)"
        backend.listed = []
        await until { await self.both?.allThreads()?.contains { $0.id == "w" } == true }
        thread.machine = .server
        thread.mayBeSentScreen = sendsScreen
        added = thread
        controller.threadsChanged([thread])
    }

    func endLaunchedTurn() async {
        let gotScreen = sends.contains { $0.place == .thread("w") && ScreenBoundaryTests.carriesScreen($0.prompt) }
        backend.reports["w"] = gotScreen ? "Worked on the page that said Page-5ad1." : "Worked on the page."
        guard var thread = added else { return }
        thread.startedByAgent = true
        thread.lastRunID = "run-launched"
        thread.lastRunStartedAt = clock.addingTimeInterval(-30)
        thread.status = .running
        controller.threadsChanged([thread])
        thread.status = .completed
        controller.threadsChanged([thread])
        await settle()
    }

    func endTurn(writtenBy writer: String) async {
        let gotScreen = sends.contains { $0.place == .thread("w") && ScreenBoundaryTests.carriesScreen($0.prompt) }
        backend.reports["w"] = gotScreen ? "Worked on the page that said Page-5ad1." : "Worked on the page."
        backend.said["w"] = [Exchange(id: "from-\(writer)", asker: .agent(threadID: writer), askedAt: clock.addingTimeInterval(-40), ask: "Can you check?", opensRun: "run-written")]
        guard var thread = added else { return }
        thread.lastRunID = "run-written"
        thread.lastRunStartedAt = clock.addingTimeInterval(-30)
        thread.status = .running
        controller.threadsChanged([thread])
        thread.status = .completed
        controller.threadsChanged([thread])
        await settle()
    }

    var relays: Int {
        backend.sent.filter { $0.mode == .forward && $0.prompt.text.hasPrefix("---\nThe Kitty Litter wrote this") }.count
    }

    func run(_ route: Give, to target: String) async {
        let number = kittens.firstIndex { $0.name == target }.map { $0 + 1 } ?? 0
        switch route {
        case .askKitten:
            await ask("this one", routerSays: "KITTEN: \(number)")
        case .shadesKitten:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            await messages("this one", to: .router, in: .shades, routerSays: "KITTEN: \(number)")
        case .newThread:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            controller.messagesAction(.startTopic("this one", with: kittens[number - 1], id: "sent-topic"))
            await settle()
        case .handOff:
            await ask("this one", routerSays: "HANDOFF: Do what Page-5ad1 says")
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            await messages("this one too", to: .router, routerSays: "HANDOFF: Do what Page-5ad1 says")
        case .fix:
            controller.sendFix("the total is wrong", snapshot: ScreenBoundaryTests.screen)
            await settle()
        case .handOffWithoutALook:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            backend.routerSays["this one"] = "HANDOFF: Do what Page-5ad1 says"
            controller.ask("this one", snapshot: nil)
            await settle()
        case .dropKitten:
            await drop("this one", routerSays: "KITTEN: \(number)")
        case .dropHandOff:
            await drop("this one", routerSays: "HANDOFF: Do what Statement-5ad1 says")
        case .shadesHandOff:
            await ask("this one", routerSays: "HANDOFF: Do what Page-5ad1 says")
            await messages("this one too", to: .router, in: .shades, routerSays: "HANDOFF: Do what Page-5ad1 says")
        case .attachKitten:
            await messages("this one", to: .router, routerSays: "KITTEN: \(number)", files: ScreenBoundaryTests.attachedFiles)
        case .attachTopic:
            controller.messagesAction(.startTopic("this one", with: kittens[number - 1], id: "sent-topic", files: ScreenBoundaryTests.attachedFiles))
            await settle()
        case .attachHandOff:
            await messages("this one", to: .router, routerSays: "HANDOFF: Do what Statement-5ad1 says", files: ScreenBoundaryTests.attachedFiles)
        case .mentionKitten:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            await mention("@\(ChannelBook.slug(target)) this one")
        case .attachMention:
            await mention("@\(ChannelBook.slug(target)) this one", files: ScreenBoundaryTests.attachedFiles)
        case .lockdownAsk:
            controller.lockdownPicked(kittens[number - 1])
            await ask("this one", routerSays: "It's Page-5ad1.")
        case .lockdownAskAgain:
            controller.lockdownPicked(kittens[number - 1])
            await ask("this one", routerSays: "It's Page-5ad1.")
            await ask("and that part?", routerSays: "It's Page-5ad1.")
        case .lockdownShades:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            controller.lockdownPicked(kittens[number - 1])
            await messages("this one", to: .router, routerSays: "It's Page-5ad1.")
        case .lockdownAttach:
            controller.lockdownPicked(kittens[number - 1])
            await messages("this one", to: .router, routerSays: "It's Page-5ad1.", files: ScreenBoundaryTests.attachedFiles)
        case .lockdownDrop:
            controller.lockdownPicked(kittens[number - 1])
            await drop("this one", routerSays: "It's Page-5ad1.")
        case .lockdownFix:
            controller.lockdownPicked(kittens[number - 1])
            controller.sendFix("the total is wrong", snapshot: ScreenBoundaryTests.screen)
            await settle()
        }
    }

    func run(_ route: Pass) async {
        switch route {
        case .askThread:
            await ask("and that part?", routerSays: "SEND TO: 1")
        case .shadesThread:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            await messages("and that part?", to: .router, in: .shades, routerSays: "SEND TO: 1")
        case .threadReply:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            await messages("and that part?", to: .thread(id: "w", title: "Fix routing"))
        case .threadReplyAlsoSent:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            await messages("and that part?", to: .thread(id: "w", title: "Fix routing"), alsoSent: true)
        case .inboxReply:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            await messages("Go ahead", to: .thread(id: "w", title: "Fix routing", report: "e"))
        case .answerQuestion:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            askedIn["q"] = "w"
            await messages("The first one", to: .question(AgentQuestion(id: "q", threadID: "w", threadTitle: "Fix routing", text: "Page-5ad1 says to pick one. Which?")))
        case .dropThread:
            await drop("and that part?", routerSays: "SEND TO: 1")
        case .attachThread:
            await messages("and that part?", to: .thread(id: "w", title: "Fix routing"), files: ScreenBoundaryTests.attachedFiles)
        case .attachShadesThread:
            await messages("and that part?", to: .router, routerSays: "SEND TO: 1", files: ScreenBoundaryTests.attachedFiles)
        case .lockdownThread:
            lockDown(carryingOnIn: "w")
            await ask("and that part?", routerSays: "It's Page-5ad1.")
        case .lockdownShadesThread:
            await ask("what's this?", routerSays: "It's Page-5ad1.")
            lockDown(carryingOnIn: "w")
            await messages("and that part?", to: .router, routerSays: "It's Page-5ad1.")
        case .lockdownDropThread:
            lockDown(carryingOnIn: "w")
            await drop("and that part?", routerSays: "It's Page-5ad1.")
        }
    }

    private func lockDown(carryingOnIn thread: String) {
        var settings = controller.settings
        settings.lockdown = Lockdown(kitten: kittens[0].id, thread: thread)
        controller.apply(settings)
    }

    func finish(_ thread: AgentThread, report: String) async {
        backend.reports[thread.id] = report
        var running = thread
        running.status = .running
        controller.threadsChanged([running])
        controller.threadsChanged([thread])
        for _ in 0..<50 where !controller.filing.isEmpty {
            await controller.reportTask?.value
            await Task.yield()
        }
        await settle()
    }

    func drop(_ question: String, routerSays: String) async {
        backend.routerSays[question] = routerSays
        controller.dropped(ScreenBoundaryTests.dropped)
        await controller.flow?.value
        stage.type(question)
        await settle()
    }

    func ask(_ question: String, routerSays: String) async {
        asks += 1
        backend.routerSays[question] = routerSays
        await controller.beginAsk()
        stage.type(question)
        await settle()
    }

    private func mention(_ words: String, files: [Drop] = []) async {
        guard let kitten = MessageTarget.mentioned(in: words, among: kittens.filter { !$0.planned }) else { return XCTFail("no kitten in \(words)") }
        controller.messagesAction(.startTopic(words, with: kitten, id: "sent-mention", files: files))
        await settle()
    }

    private func messages(_ words: String, to target: MessageTarget, in channel: ChannelID = .shades, alsoSent: Bool = false, routerSays: String? = nil, files: [Drop] = []) async {
        if let routerSays { backend.routerSays[words] = routerSays }
        controller.messagesAction(.send(words, to: target, shownIn: channel, alsoSent: alsoSent, files: files))
        await settle()
    }

    func settle() async {
        for _ in 0..<3 {
            await controller.attachTask?.value
            await controller.flow?.value
            await controller.replyTask?.value
            await controller.messagesTurn?.value
            await controller.lockdownTurn?.value
            await controller.frontierTask?.value
            await controller.forwardTask?.value
            await controller.reportTask?.value
            for _ in 0..<20 { await Task.yield() }
        }
    }

    var sends: [Send] {
        var started: [String: (place: Place, title: String)] = [:]
        let prompts = backend.sent.map { sent in
            switch sent.mode {
            case .start:
                let id = sent.prompt.projectID
                let place: Place = id == nil ? .scratch : id == "project-router" ? .router : .project(String(id!.dropFirst(2)))
                let title = sent.prompt.title ?? String(sent.prompt.text.prefix { !$0.isNewline })
                started["thread-\(started.count + 1)"] = (place, title)
                return Send(place: place, title: title, prompt: sent.prompt, starts: true)
            case .followUp, .forward:
                let thread = started[sent.threadID ?? ""] ?? (.thread(sent.threadID ?? ""), "")
                return Send(place: thread.place, title: thread.title, prompt: sent.prompt)
            }
        }
        let answers = backend.answers.map { id, words in
            Send(place: .thread(askedIn[id] ?? id), title: "", prompt: AgentPrompt(text: words.joined().joined(separator: "\n"), attachments: [], model: .quick, runtimeMode: .auto))
        }
        return prompts + answers
    }

    func check(_ scene: String, threads: [String: Bool], modes: [String: RuntimeMode?] = [:], file: StaticString = #filePath, line: UInt = #line) -> Int {
        let screenless = Set(kittens.filter { !$0.seesScreen }.flatMap { [$0.folder, $0.project] })
        let waiting = Set(kittens.filter { !$0.seesScreen && !$0.usesFallback }.flatMap { [$0.folder, $0.project] })
        let names = kittens.filter { !$0.seesScreen }.map { "\($0.name):" }
        var reachedAllowed = 0
        XCTAssertEqual(context.options.count, asks, "\(scene): something other than Ask looked at the screen", file: file, line: line)
        for send in sends {
            if send.prompt.text.hasPrefix("You are Shades,") {
                XCTAssertEqual(send.place, .router, "\(scene): the router ran in \(send.place)", file: file, line: line)
                if !send.prompt.model.isClaude {
                    XCTAssertEqual(send.prompt.runtimeMode, .approvalRequired, "\(scene): the off-Claude router ran in \(send.prompt.runtimeMode.rawValue)", file: file, line: line)
                    XCTAssertTrue(send.prompt.text.contains(Prompts.offClaudeFrontDoor), "\(scene): the off-Claude router had no tool-limit reminder", file: file, line: line)
                }
            }
            if case .project(let path) = send.place, waiting.contains(path) {
                XCTAssertTrue(send.prompt.model.isClaude, "\(scene): a thread in \(path), which is kept off the screen and waits for Claude, started on \(send.prompt.model.provider), which reads none of its folder's screen block", file: file, line: line)
            }
            if send.starts, !send.prompt.model.isClaude {
                for kitten in kittens where send.title.hasPrefix("\(kitten.name):") || [kitten.folder, kitten.project].contains(where: { send.place == .project($0) }) {
                    XCTAssertTrue(send.prompt.text.contains("\(kitten.folder)/.claude/settings.json"), "\(scene): \(kitten.name)'s thread in \(send.place) started on \(send.prompt.model.provider), which enforces none of its settings, without being told to keep to them", file: file, line: line)
                }
            }
            guard ScreenBoundaryTests.carriesScreen(send.prompt) else { continue }
            let named = names.contains { send.title.hasPrefix($0) }
            let mightBeScreenless: Bool = switch send.place {
            case .router: false
            case .scratch: named
            case .project(let path): screenless.contains(path) || named
            case .thread(let id): threads[id] ?? true
            }
            XCTAssertFalse(mightBeScreenless, "\(scene): the screen reached \(send.place)", file: file, line: line)
            switch send.place {
            case .router:
                break
            case .scratch, .project:
                XCTAssertTrue(send.prompt.runtimeMode.takesScreen(on: send.prompt.model.provider), "\(scene): the screen reached a new thread at \(send.place) starting with \(send.prompt.runtimeMode.rawValue) on \(send.prompt.model.provider)", file: file, line: line)
            case .thread(let id):
                guard let mode = modes[id] else { break }
                XCTAssertTrue(mode?.takesScreen == true, "\(scene): the screen reached thread \(id), which runs with \(mode?.rawValue ?? "a mode nobody knows")", file: file, line: line)
            }
            if !mightBeScreenless, send.place != .router { reachedAllowed += 1 }
        }
        return reachedAllowed
    }
}
