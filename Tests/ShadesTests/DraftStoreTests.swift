import AppKit
import CryptoKit
import Darwin
import Foundation
@testable import Shades
import ShadesContext
import ShadesCore
import TestSupport
import XCTest

@MainActor
final class DraftStoreTests: XCTestCase {
    private let steve = Kitten(name: "Steve", role: "Professional", covers: "", folder: "/k/steve")
    private let pepper = Kitten(name: "Pepper", role: "Finance", covers: "", folder: "/k/pepper")
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    private final class FakeDraftKeychain: DraftKeychain {
        var build: String
        var readsOtherBuilds = true
        var allowAdd = true
        private var stored: [(account: String, data: Data, build: String)]
        private(set) var added: [(account: String, label: String, count: Int)] = []

        init(build: String, items: [(String, Data, String)] = []) {
            self.build = build
            stored = items.map { ($0.0, $0.1, $0.2) }
        }

        func items() -> [(account: String, data: Data?)] {
            stored.reversed().map { ($0.account, readsOtherBuilds || $0.build == build ? $0.data : nil) }
        }

        func add(account: String, data: Data, label: String) -> Bool {
            guard allowAdd else { return false }
            stored.append((account, data, build))
            added.append((account, label, data.count))
            return true
        }
    }

    private func tempFile(_ name: String = "drafts.enc") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shades-drafts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent(name)
    }

    private func type(_ text: String, into composer: ChannelComposer) {
        composer.textView.string = text
        composer.textDidChange(Notification(name: NSText.didChangeNotification, object: composer.textView))
    }

    private func makeBook(
        threads: [AgentThread]? = nil,
        questions: [AgentQuestion] = []
    ) -> ChannelBook {
        let list = threads ?? [
            AgentThread(id: "t1", title: "First", projectTitle: "Steve", status: .completed, model: "m", updatedAt: baseDate, projectPath: "/k/steve"),
            AgentThread(id: "t2", title: "Second", projectTitle: "Pepper", status: .completed, model: "m", updatedAt: baseDate, projectPath: "/k/pepper"),
        ]
        let transcripts = Dictionary(uniqueKeysWithValues: list.map { thread in
            (thread.id, [Exchange(id: "e-\(thread.id)", asker: .you, askedAt: baseDate, ask: "Ask", reply: "Reply", repliedAt: baseDate)])
        })
        return ChannelBook.build(
            kittens: [steve, pepper],
            threads: list,
            transcripts: transcripts,
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            waiting: Waiting(questions: questions)
        )
    }

    func testDraftsSurviveReloadPerPlaceAndThreadWithoutCrossLeakage() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)

        let shadesBox = ChannelPane.Box.place(.channel(.shades))
        let steveBox = ChannelPane.Box.place(.channel(.of(steve)))
        let pepperBox = ChannelPane.Box.place(.channel(.of(pepper)))
        let threadOne = ChannelPane.Box.thread("t-one")
        let threadTwo = ChannelPane.Box.thread("t-two")

        store.set(SavedDraft(text: "Ask the cat", updatedAt: baseDate), for: shadesBox)
        store.set(SavedDraft(text: "Update portfolio", updatedAt: baseDate), for: steveBox)
        store.set(SavedDraft(text: "Check monthly total", updatedAt: baseDate), for: pepperBox)
        store.set(SavedDraft(text: "Reply with report", updatedAt: baseDate, reportID: "rep-1"), for: threadOne)
        store.set(SavedDraft(text: "Answer question", updatedAt: baseDate, questionID: "q-1"), for: threadTwo)
        store.set(SavedDraft(text: "Ignored", updatedAt: baseDate), for: .place(.activity))
        store.set(SavedDraft(text: "Ignored too", updatedAt: baseDate), for: .place(.threads))

        let reloaded = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(reloaded.count, 5)
        XCTAssertEqual(reloaded.draft(for: shadesBox)?.text, "Ask the cat")
        XCTAssertEqual(reloaded.draft(for: steveBox)?.text, "Update portfolio")
        XCTAssertEqual(reloaded.draft(for: pepperBox)?.text, "Check monthly total")
        XCTAssertEqual(reloaded.draft(for: threadOne)?.text, "Reply with report")
        XCTAssertEqual(reloaded.draft(for: threadOne)?.reportID, "rep-1")
        XCTAssertEqual(reloaded.draft(for: threadTwo)?.text, "Answer question")
        XCTAssertEqual(reloaded.draft(for: threadTwo)?.questionID, "q-1")
        XCTAssertNil(reloaded.draft(for: .place(.activity)))
        XCTAssertNil(reloaded.draft(for: .place(.threads)))
        XCTAssertNil(reloaded.draft(for: .thread("t-other")))
    }

    func testOnDiskFileIsEncryptedWithNoPlaintextFreshNoncesAndMode0600() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)

        let secretWords = "TopSecretDraftWords-918273645"
        let threadID = "thread-unique-identifier-7788"
        store.set(SavedDraft(text: secretWords, updatedAt: baseDate), for: .thread(threadID))
        store.set(SavedDraft(text: "Another secret note", updatedAt: baseDate), for: .place(.channel(.of(steve))))

        let raw = try Data(contentsOf: file)
        XCTAssertEqual(raw.prefix(4), Data("SHD1".utf8))
        XCTAssertNil(raw.range(of: Data(secretWords.utf8)))
        XCTAssertNil(raw.range(of: Data(threadID.utf8)))
        XCTAssertNil(raw.range(of: Data(steve.folder.utf8)))

        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.uint16Value
        XCTAssertEqual(permissions, 0o600)

        store.set(SavedDraft(text: "Changed", updatedAt: baseDate), for: .thread(threadID))
        store.set(SavedDraft(text: secretWords, updatedAt: baseDate), for: .thread(threadID))
        let secondRaw = try Data(contentsOf: file)
        XCTAssertNotEqual(raw, secondRaw)
    }

    func testTamperedTruncatedWrongKeyAndSymlinkAreRejectedCleanly() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        store.set(SavedDraft(text: "Hold this draft", updatedAt: baseDate), for: .thread("t1"))

        let valid = try Data(contentsOf: file)
        var tampered = valid
        tampered[tampered.count - 1] ^= 0xFF
        try tampered.write(to: file)
        XCTAssertEqual(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).count, 0)

        try valid.prefix(12).write(to: file)
        XCTAssertEqual(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).count, 0)

        try valid.write(to: file)
        let otherKeys = MemoryDraftKeys(keys: [SymmetricKey(size: .bits256)])
        XCTAssertEqual(DraftStore(fileURL: file, keys: otherKeys, now: { self.baseDate }).count, 0)

        let victim = try tempFile("victim.txt")
        let victimOriginal = Data("do not touch".utf8)
        try victimOriginal.write(to: victim)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: victim)

        let symlinkStore = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(symlinkStore.count, 0)
        symlinkStore.set(SavedDraft(text: "New draft", updatedAt: baseDate), for: .thread("t2"))
        XCTAssertEqual(try Data(contentsOf: victim), victimOriginal)
        XCTAssertEqual(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).draft(for: .thread("t2"))?.text, "New draft")
    }

    func testClearingDraftFlushesImmediatelyAndDeletesEmptyFile() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 60)

        store.set(SavedDraft(text: "One", updatedAt: baseDate), for: .thread("t1"), flush: true)
        store.set(SavedDraft(text: "Two", updatedAt: baseDate), for: .thread("t2"), flush: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        store.set(nil, for: .thread("t1"))
        XCTAssertFalse(store.hasPendingWrite)
        let mid = DraftStore(fileURL: file, keys: keys, now: { self.baseDate })
        XCTAssertNil(mid.draft(for: .thread("t1")))
        XCTAssertEqual(mid.draft(for: .thread("t2"))?.text, "Two")

        store.set(SavedDraft(text: "   \n\t ", updatedAt: baseDate), for: .thread("t2"))
        XCTAssertFalse(store.hasPendingWrite)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testExpiredDraftsArePrunedAfterThirtyDaysOnLoadAndRead() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        var current = baseDate
        let store = DraftStore(fileURL: file, keys: keys, now: { current }, debounce: 0)

        store.set(SavedDraft(text: "Old draft", updatedAt: baseDate), for: .thread("old"))
        let freshDate = baseDate.addingTimeInterval(20 * 24 * 60 * 60)
        store.set(SavedDraft(text: "Fresh draft", updatedAt: freshDate), for: .thread("fresh"))

        current = baseDate.addingTimeInterval(30 * 24 * 60 * 60 + 1)
        let reloaded = DraftStore(fileURL: file, keys: keys, now: { current }, debounce: 0)
        XCTAssertNil(reloaded.draft(for: .thread("old")))
        XCTAssertEqual(reloaded.draft(for: .thread("fresh"))?.text, "Fresh draft")

        let checkScrubbed = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertNil(checkScrubbed.draft(for: .thread("old")))
        XCTAssertEqual(checkScrubbed.draft(for: .thread("fresh"))?.text, "Fresh draft")

        current = freshDate.addingTimeInterval(30 * 24 * 60 * 60 + 1)
        XCTAssertNil(reloaded.draft(for: .thread("fresh")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testLockedAndUnavailableKeychainDegradeToMemoryWithoutClobberingDisk() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let initial = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        initial.set(SavedDraft(text: "Saved before lock", updatedAt: baseDate), for: .thread("t1"))
        let savedBytes = try Data(contentsOf: file)

        keys.cantRead = true
        let whileLocked = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertNil(whileLocked.draft(for: .thread("t1")))
        whileLocked.set(SavedDraft(text: "Typed while locked", updatedAt: baseDate), for: .thread("t2"))
        XCTAssertEqual(whileLocked.draft(for: .thread("t2"))?.text, "Typed while locked")
        XCTAssertEqual(try Data(contentsOf: file), savedBytes)

        keys.cantRead = false
        whileLocked.flush()
        let afterUnlock = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(afterUnlock.draft(for: .thread("t1"))?.text, "Saved before lock")
        XCTAssertEqual(afterUnlock.draft(for: .thread("t2"))?.text, "Typed while locked")

        let noKeychainFile = try tempFile("no-keychain.enc")
        let unavailable = MemoryDraftKeys()
        unavailable.canCreate = false
        let fallback = DraftStore(fileURL: noKeychainFile, keys: unavailable, now: { self.baseDate }, debounce: 0)
        fallback.set(SavedDraft(text: "In memory only", updatedAt: baseDate), for: .thread("t3"))
        XCTAssertEqual(fallback.draft(for: .thread("t3"))?.text, "In memory only")
        XCTAssertFalse(FileManager.default.fileExists(atPath: noKeychainFile.path))
    }

    func testDebouncedWritesFlushOnTimerAndImmediatelyOnFlush() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0.05)

        store.set(SavedDraft(text: "Debounced draft", updatedAt: baseDate), for: .thread("t1"))
        XCTAssertTrue(store.hasPendingWrite)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        XCTAssertTrue(runMainLoop(until: { !store.hasPendingWrite }, seconds: 2))
        XCTAssertEqual(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).draft(for: .thread("t1"))?.text, "Debounced draft")

        store.set(SavedDraft(text: "Flushed draft", updatedAt: baseDate), for: .thread("t2"))
        XCTAssertTrue(store.hasPendingWrite)
        store.flush()
        XCTAssertFalse(store.hasPendingWrite)
        XCTAssertEqual(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).draft(for: .thread("t2"))?.text, "Flushed draft")
    }

    func testKeychainDraftKeysLoadsNewestReadableAndSkipsUnreadableBuilds() {
        let oldKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let newKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }

        let unreadableChain = FakeDraftKeychain(build: "new", items: [("key.old", oldKey, "old")])
        unreadableChain.readsOtherBuilds = false
        let lockedKeys = KeychainDraftKeys(keychain: unreadableChain)
        XCTAssertTrue(lockedKeys.loadAll().isEmpty)
        XCTAssertTrue(lockedKeys.cantRead)

        let sharedChain = FakeDraftKeychain(build: "new", items: [("key.old", oldKey, "old"), ("key.bad", Data([1, 2, 3]), "new"), ("key.new", newKey, "new")])
        let sharedKeys = KeychainDraftKeys(keychain: sharedChain)
        let loaded = sharedKeys.loadAll()
        XCTAssertFalse(sharedKeys.cantRead)
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0].withUnsafeBytes { Data($0) }, newKey)
        XCTAssertEqual(loaded[1].withUnsafeBytes { Data($0) }, oldKey)

        let created = sharedKeys.create()
        XCTAssertNotNil(created)
        XCTAssertEqual(sharedChain.added.count, 1)
        XCTAssertEqual(sharedChain.added[0].label, "Shades: drafts key")
        XCTAssertEqual(sharedChain.added[0].count, 32)
    }

    func testMigrateMovesDraftFromStartingTopicToRealThreadID() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)

        store.set(SavedDraft(text: "Follow up while starting", updatedAt: baseDate), for: .thread("topic-1"))
        store.migrate(started: ["topic-1": "real-1"])

        let reloaded = DraftStore(fileURL: file, keys: keys, now: { self.baseDate })
        XCTAssertNil(reloaded.draft(for: .thread("topic-1")))
        XCTAssertEqual(reloaded.draft(for: .thread("real-1"))?.text, "Follow up while starting")
    }

    func testChannelsViewTypingSwitchingRestartSendingAndHeldQuestionEndToEnd() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0.05)

        let form = AnswerForm(parts: [.init(key: "a", text: "Pick one?", options: ["A"], values: ["A"], takesOwnWords: true)])
        let q1 = AgentQuestion(id: "q1", threadID: "t2", threadTitle: "Second", text: "Pick one?", form: form)
        let book = makeBook(questions: [q1])

        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        view.draftStore = store
        view.show(book)

        view.select(.channel(.of(steve)))
        type("Draft for Steve channel", into: view.kittenPage.composer)

        view.select(.channel(.of(pepper)))
        XCTAssertEqual(view.kittenPage.composer.textView.string, "")
        type("Draft for Pepper channel", into: view.kittenPage.composer)

        view.open(thread: "t1", from: .channel(.of(steve)))
        type("Reply in first thread", into: view.threadPane.composer)
        let attachmentFile = try tempFile("secret-attachment-name.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: attachmentFile)
        XCTAssertTrue(view.threadPane.composer.attach([.file(attachmentFile)]))

        view.open(thread: "t2", from: .channel(.of(pepper)))
        type("Answer for question one", into: view.threadPane.composer)

        view.flushDrafts()

        let raw = try Data(contentsOf: file)
        XCTAssertNil(raw.range(of: Data("Draft for Steve channel".utf8)))
        XCTAssertNil(raw.range(of: Data("Reply in first thread".utf8)))
        XCTAssertNil(raw.range(of: Data("secret-attachment-name.png".utf8)))

        let restartedStore = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0.05)
        let q2 = AgentQuestion(id: "q2", threadID: "t2", threadTitle: "Second", text: "New question?", form: form)
        let restartedBook = makeBook(questions: [q2])

        let restartedView = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        restartedView.draftStore = restartedStore
        restartedView.show(restartedBook)

        restartedView.select(.channel(.of(steve)))
        XCTAssertEqual(restartedView.kittenPage.composer.textView.string, "Draft for Steve channel")

        restartedView.select(.channel(.of(pepper)))
        XCTAssertEqual(restartedView.kittenPage.composer.textView.string, "Draft for Pepper channel")

        var sent: [(String, MessageTarget)] = []
        restartedView.onAction = { action in
            if case .send(let text, let target, _, _, _, _) = action {
                sent.append((text, target))
            }
        }

        restartedView.open(thread: "t1", from: .channel(.of(steve)))
        XCTAssertEqual(restartedView.threadPane.composer.textView.string, "Reply in first thread")
        XCTAssertTrue(restartedView.threadPane.composer.attachments.isEmpty)
        restartedView.threadPane.composer.send("Reply in first thread")
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent[0].0, "Reply in first thread")
        XCTAssertNil(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).draft(for: .thread("t1")))

        restartedView.open(thread: "t2", from: .channel(.of(pepper)))
        XCTAssertEqual(restartedView.threadPane.composer.textView.string, "Answer for question one")
        XCTAssertTrue(restartedView.threadPane.composer.isHeld)
        restartedView.threadPane.composer.send("Answer for question one")
        XCTAssertEqual(sent.count, 1)

        type("", into: restartedView.threadPane.composer)
        restartedView.threadPane.typed()
        XCTAssertFalse(restartedView.threadPane.composer.isHeld)
        XCTAssertNil(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).draft(for: .thread("t2")))
    }

    func testLateLoadedThreadRestoresSavedDraftWithoutErasingWhileOffline() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let initial = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        initial.set(SavedDraft(text: "Waiting for T3 to load", updatedAt: baseDate), for: .thread("t-late"))

        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        view.draftStore = store

        let emptyBook = makeBook(threads: [])
        view.show(emptyBook)
        view.open(thread: "t-late", from: .channel(.of(steve)))
        XCTAssertNil(view.threadPane.composer.target)
        XCTAssertEqual(store.draft(for: .thread("t-late"))?.text, "Waiting for T3 to load")

        let loadedThread = AgentThread(id: "t-late", title: "Late", projectTitle: "Steve", status: .completed, model: "m", updatedAt: baseDate, projectPath: "/k/steve")
        view.show(makeBook(threads: [loadedThread]))
        XCTAssertEqual(view.threadPane.composer.textView.string, "Waiting for T3 to load")
    }

    func testChannelsWindowFlushesDraftOnResignActiveAndClose() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 60)

        let window = ChannelsWindow(defaults: nil)
        window.view.draftStore = store
        window.update(makeBook())
        window.view.select(.channel(.of(steve)))

        type("Saved on resign", into: window.view.kittenPage.composer)
        XCTAssertTrue(store.hasPendingWrite)
        NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(store.hasPendingWrite)
        XCTAssertEqual(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).draft(for: .place(.channel(.of(steve))))?.text, "Saved on resign")

        type("Saved on close", into: window.view.kittenPage.composer)
        XCTAssertTrue(store.hasPendingWrite)
        window.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window.window))
        XCTAssertFalse(store.hasPendingWrite)
        XCTAssertEqual(DraftStore(fileURL: file, keys: keys, now: { self.baseDate }).draft(for: .place(.channel(.of(steve))))?.text, "Saved on close")
    }

    func testPriorUnreadableBuildKeychainItemDoesNotBlockNewInstallWhenFileIsMissing() throws {
        let file = try tempFile()
        let oldKey = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let keychain = FakeDraftKeychain(build: "build-b", items: [("key.old", oldKey, "build-a")])
        keychain.readsOtherBuilds = false

        let store = DraftStore(fileURL: file, keys: KeychainDraftKeys(keychain: keychain), now: { self.baseDate }, debounce: 0)
        store.set(SavedDraft(text: "Draft typed in Build B", updatedAt: baseDate), for: .place(.channel(.of(steve))))

        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let reloaded = DraftStore(fileURL: file, keys: KeychainDraftKeys(keychain: keychain), now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(reloaded.draft(for: .place(.channel(.of(steve))))?.text, "Draft typed in Build B")
    }

    func testABuildThatCantReadTheOldKeyPutsTheOldFileAsideAndKeepsSaving() throws {
        let file = try tempFile()
        let keychain = FakeDraftKeychain(build: "build-a")
        keychain.readsOtherBuilds = false
        func store() -> DraftStore {
            DraftStore(fileURL: file, keys: KeychainDraftKeys(keychain: keychain), now: { self.baseDate }, debounce: 0)
        }
        store().set(SavedDraft(text: "Typed in build A", updatedAt: baseDate), for: .thread("t1"))
        let old = try Data(contentsOf: file)

        keychain.build = "build-b"
        keychain.allowAdd = false
        let locked = store()
        locked.set(SavedDraft(text: "Typed in build B", updatedAt: baseDate), for: .thread("t2"))
        XCTAssertEqual(try Data(contentsOf: file), old, "a locked Keychain, which takes no new key, leaves the file alone")

        keychain.allowAdd = true
        locked.flush()
        XCTAssertEqual(store().draft(for: .thread("t2"))?.text, "Typed in build B")
        XCTAssertEqual(try Data(contentsOf: DraftStore.setAside(file)), old, "the drafts it can't open are kept")

        store().set(SavedDraft(text: "And again", updatedAt: baseDate), for: .thread("t3"))
        XCTAssertEqual(store().draft(for: .thread("t2"))?.text, "Typed in build B")
        XCTAssertEqual(store().draft(for: .thread("t3"))?.text, "And again")
        XCTAssertEqual(keychain.added.count, 2, "one key a build, not one a launch")
    }

    private func set(_ text: String, for thread: String, in store: DraftStore, at time: Date? = nil) {
        store.set(SavedDraft(text: text, updatedAt: time ?? baseDate), for: .thread(thread))
    }

    private func files(beside file: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).sorted()
    }

    func testGoingBackToABuildBringsBackWhatYouTypedInItAndLosesNothingFromTheOther() throws {
        let file = try tempFile()
        let keychain = FakeDraftKeychain(build: "build-a")
        keychain.readsOtherBuilds = false
        func store(_ build: String) -> DraftStore {
            keychain.build = build
            return DraftStore(fileURL: file, keys: KeychainDraftKeys(keychain: keychain), now: { self.baseDate }, debounce: 0)
        }
        set("First in A", for: "t1", in: store("build-a"))
        set("First in B", for: "t2", in: store("build-b"))

        let backInA = store("build-a")
        XCTAssertEqual(backInA.draft(for: .thread("t1"))?.text, "First in A")
        XCTAssertNil(backInA.draft(for: .thread("t2")))
        set("Second in A", for: "t3", in: backInA)
        XCTAssertEqual(try files(beside: file).count, 2, "what was read back in isn't kept twice")

        let backInB = store("build-b")
        XCTAssertEqual(backInB.draft(for: .thread("t2"))?.text, "First in B")
        XCTAssertEqual(try files(beside: file).count, 2)

        let again = store("build-a")
        XCTAssertEqual(again.draft(for: .thread("t1"))?.text, "First in A")
        XCTAssertEqual(again.draft(for: .thread("t3"))?.text, "Second in A")
        for name in try files(beside: file) {
            let saved = file.deletingLastPathComponent().appendingPathComponent(name)
            let mode = try FileManager.default.attributesOfItem(atPath: saved.path)[.posixPermissions] as? Int
            XCTAssertEqual(mode, 0o600, name)
            XCTAssertNil(try Data(contentsOf: saved).range(of: Data("First in".utf8)), "\(name) isn't encrypted")
        }
        XCTAssertEqual(keychain.added.count, 2, "no key is added for reading back")
    }

    func testDraftsPutAsideAreNeverWrittenOver() throws {
        let file = try tempFile()
        let keychain = FakeDraftKeychain(build: "")
        keychain.readsOtherBuilds = false
        var left: [Data] = []
        for build in ["build-a", "build-b", "build-c"] {
            keychain.build = build
            let store = DraftStore(fileURL: file, keys: KeychainDraftKeys(keychain: keychain), now: { self.baseDate }, debounce: 0)
            set("Typed in \(build)", for: "t1", in: store)
            left.append(try Data(contentsOf: file))
        }
        let folder = file.deletingLastPathComponent()
        let kept = try files(beside: file).map { try Data(contentsOf: folder.appendingPathComponent($0)) }
        XCTAssertEqual(Set(kept), Set(left))
    }

    func testDraftsNoBuildComesBackForGoAfterThirtyDays() throws {
        let day: TimeInterval = 24 * 60 * 60
        for isRunning in [false, true] {
            let file = try tempFile()
            let keychain = FakeDraftKeychain(build: "build-a")
            keychain.readsOtherBuilds = false
            var clock = Date()
            func store() -> DraftStore {
                DraftStore(fileURL: file, keys: KeychainDraftKeys(keychain: keychain), now: { clock }, debounce: 0)
            }
            set("Typed in A", for: "t1", in: store(), at: clock)
            keychain.build = "build-b"
            let running = store()
            set("Typed in B", for: "t2", in: running, at: clock)
            let old = DraftStore.setAside(file).path

            clock += 29 * day
            if isRunning { running.flush() } else { _ = store() }
            XCTAssertTrue(FileManager.default.fileExists(atPath: old), "still running: \(isRunning)")
            clock += 2 * day
            if isRunning { running.flush() } else { _ = store() }
            XCTAssertFalse(FileManager.default.fileExists(atPath: old), "still running: \(isRunning)")
        }
    }

    func testDraftsPutAsideComeBackOnceALockedKeychainOpens() throws {
        let file = try tempFile()
        let keychain = FakeDraftKeychain(build: "build-a")
        keychain.readsOtherBuilds = false
        func store() -> DraftStore {
            DraftStore(fileURL: file, keys: KeychainDraftKeys(keychain: keychain), now: { self.baseDate }, debounce: 0)
        }
        set("Typed in A", for: "t1", in: store())
        keychain.build = "build-b"
        let other = store()
        set("Typed in B", for: "t2", in: other)
        other.set(nil, for: .thread("t2"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        keychain.build = "locked"
        keychain.allowAdd = false
        let locked = store()
        XCTAssertNil(locked.draft(for: .thread("t1")))
        keychain.build = "build-a"
        set("Typed once it opened", for: "t3", in: locked)
        XCTAssertEqual(locked.draft(for: .thread("t1"))?.text, "Typed in A")
        XCTAssertEqual(store().draft(for: .thread("t1"))?.text, "Typed in A")
        XCTAssertEqual(try files(beside: file), ["drafts.enc"])
    }

    func testSwitchingAwayWhileKeychainLockedPreservesPreExistingEncryptedDraftOnUnlock() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let initial = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        initial.set(SavedDraft(text: "Important draft in Steve", updatedAt: baseDate), for: .place(.channel(.of(steve))))

        keys.cantRead = true
        let lockedStore = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        view.draftStore = lockedStore
        view.show(makeBook())

        view.select(.channel(.of(steve)))
        view.select(.channel(.of(pepper)))
        type("Draft in Pepper", into: view.kittenPage.composer)

        keys.cantRead = false
        view.flushDrafts()

        let reloaded = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(reloaded.draft(for: .place(.channel(.of(steve))))?.text, "Important draft in Steve")
        XCTAssertEqual(reloaded.draft(for: .place(.channel(.of(pepper))))?.text, "Draft in Pepper")
    }

    func testStartingThreadDraftSurvivesRestartWhenPaneClosedBeforeThreadStarts() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)

        let topicID = "topic-pending"
        let starting = SentMessage(
            channel: .of(steve),
            message: ChannelMessage(exchangeID: topicID, kind: .ask, speaker: .you, text: "Start work", at: baseDate, threadID: "", threadTitle: ""),
            startsThread: true
        )
        let startingBook = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [],
            transcripts: [:],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            sent: [starting]
        )

        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        view.draftStore = store
        view.show(startingBook)
        view.open(thread: topicID, from: .channel(.of(steve)))
        type("Follow-up typed while starting", into: view.threadPane.composer)

        view.closeThread()

        let realThread = AgentThread(id: "real-1", title: "Start work", projectTitle: "Steve", status: .completed, model: "m", updatedAt: baseDate, projectPath: "/k/steve")
        let started = SentMessage(
            channel: .of(steve),
            message: ChannelMessage(exchangeID: topicID, kind: .ask, speaker: .you, text: "Start work", at: baseDate, threadID: "real-1", threadTitle: "Start work"),
            startsThread: true
        )
        let startedBook = ChannelBook.build(
            kittens: [steve, pepper],
            threads: [realThread],
            transcripts: ["real-1": [Exchange(id: "e-real", asker: .you, askedAt: baseDate, ask: "Start work", reply: "On it", repliedAt: baseDate)]],
            isReading: false,
            unreadable: 0,
            cantReachT3: false,
            sent: [started]
        )
        view.show(startedBook)
        view.flushDrafts()

        let restarted = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(restarted.draft(for: .thread("real-1"))?.text, "Follow-up typed while starting")
    }

    func testMultiPartQuestionPart1DraftRestoresHeldOnPart0AfterRestart() throws {
        let file = try tempFile()
        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)

        let form = AnswerForm(parts: [
            .init(key: "env", text: "Which environment?", options: ["Prod", "Staging"], values: ["Prod", "Staging"], takesOwnWords: true),
            .init(key: "why", text: "Why?", options: [], values: [], takesOwnWords: true),
        ])
        let q1 = AgentQuestion(id: "q1", threadID: "t2", threadTitle: "Second", text: "Which environment?", form: form)
        let book = makeBook(questions: [q1])

        let view = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        view.draftStore = store
        view.show(book)
        view.open(thread: "t2", from: .channel(.of(pepper)))

        XCTAssertTrue(view.threadPane.composer.questionDrawer.answerCurrentPart(with: "Prod"))
        XCTAssertEqual(view.threadPane.composer.questionDrawer.partIndex, 1)
        type("Because billing rounds wrong", into: view.threadPane.composer)
        view.flushDrafts()

        let restartedStore = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        let restartedView = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        restartedView.draftStore = restartedStore
        restartedView.show(book)
        restartedView.open(thread: "t2", from: .channel(.of(pepper)))

        XCTAssertEqual(restartedView.threadPane.composer.textView.string, "Because billing rounds wrong")
        XCTAssertTrue(restartedView.threadPane.composer.isHeld)
        restartedView.threadPane.composer.send("Because billing rounds wrong")
        XCTAssertNil(restartedView.threadPane.composer.questionDrawer.selections[0])

        restartedView.open(thread: "t1", from: .channel(.of(steve)))
        restartedView.open(thread: "t2", from: .channel(.of(pepper)))
        XCTAssertEqual(restartedView.threadPane.composer.textView.string, "Because billing rounds wrong")
        XCTAssertTrue(restartedView.threadPane.composer.isHeld)

        let secondRestartStore = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        let secondRestartView = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        secondRestartView.draftStore = secondRestartStore
        secondRestartView.show(book)
        secondRestartView.open(thread: "t2", from: .channel(.of(pepper)))
        XCTAssertTrue(secondRestartView.threadPane.composer.isHeld)

        type("", into: secondRestartView.threadPane.composer)
        secondRestartView.threadPane.typed()
        XCTAssertFalse(secondRestartView.threadPane.composer.isHeld)
        type("Prod", into: secondRestartView.threadPane.composer)
        secondRestartView.flushDrafts()

        let part0Store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        let part0View = ChannelsView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
        part0View.draftStore = part0Store
        part0View.show(book)
        part0View.open(thread: "t2", from: .channel(.of(pepper)))
        XCTAssertEqual(part0View.threadPane.composer.textView.string, "Prod")
        XCTAssertFalse(part0View.threadPane.composer.isHeld)
    }

    func testFIFOAtDraftsPathDoesNotBlockStartup() throws {
        let file = try tempFile()
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)

        let keys = MemoryDraftKeys()
        let store = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(store.count, 0)

        store.set(SavedDraft(text: "Replaced FIFO", updatedAt: baseDate), for: .thread("t1"))
        let reloaded = DraftStore(fileURL: file, keys: keys, now: { self.baseDate }, debounce: 0)
        XCTAssertEqual(reloaded.draft(for: .thread("t1"))?.text, "Replaced FIFO")
    }
}
