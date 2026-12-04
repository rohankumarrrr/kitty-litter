import AppKit
import CoreServices
import UniformTypeIdentifiers

@MainActor
final class RecentFiles: NSObject {
    nonisolated static let shown = 8

    private(set) var openMenu: OpalMenuView?
    var pickFiles: (_ window: NSWindow?, _ mediaOnly: Bool, _ done: @escaping ([URL]) -> Void) -> Void = RecentFiles.runOpenPanel

    func show(_ files: [URL], under anchor: NSView, onPick: @escaping ([URL]) -> Void) {
        if let existing = openMenu {
            existing.dismiss()
            openMenu = nil
            return
        }
        let window = anchor.window
        let menuEntries = entries(
            files,
            onChooseFiles: { [weak self, weak window] in
                self?.pickFiles(window, false, onPick)
            },
            onChooseMedia: { [weak self, weak window] in
                self?.pickFiles(window, true, onPick)
            },
            onPick: { file in
                onPick([file])
            }
        )
        let menu = OpalMenuView(
            menuEntries,
            density: .dropdown,
            minWidth: Opal.Space.block * 7,
            maxWidth: Opal.Space.block * 9
        )
        menu.onDismiss = { [weak self, weak menu] in
            if self?.openMenu === menu { self?.openMenu = nil }
        }
        openMenu = menu
        menu.present(from: anchor)
    }

    func entries(
        _ files: [URL],
        onChooseFiles: @escaping () -> Void = {},
        onChooseMedia: @escaping () -> Void = {},
        onPick: @escaping (URL) -> Void = { _ in }
    ) -> [OpalMenu.Entry] {
        var list: [OpalMenu.Entry] = [
            .action(OpalMenu.Action(title: CatWords.chooseFiles, symbol: "folder", run: onChooseFiles)),
            .action(OpalMenu.Action(title: CatWords.chooseMedia, symbol: "photo.on.rectangle.angled", run: onChooseMedia)),
            .separator,
            .label(CatWords.recentSection),
        ]
        let recent = files.prefix(Self.shown)
        if recent.isEmpty {
            list.append(.action(OpalMenu.Action(title: CatWords.noRecentFiles, isArmed: false)))
        } else {
            for file in recent {
                list.append(.action(OpalMenu.Action(
                    title: file.lastPathComponent,
                    symbol: FilePresentation.symbol(for: file.lastPathComponent),
                    run: { onPick(file) }
                )))
            }
        }
        return list
    }

    private static func runOpenPanel(window: NSWindow?, mediaOnly: Bool, done: @escaping ([URL]) -> Void) {
        guard !Offstage.isOn else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.resolvesAliases = true
        panel.title = mediaOnly ? CatWords.chooseMedia : CatWords.chooseFiles
        if mediaOnly {
            panel.allowedContentTypes = [.image, .movie, .video]
            let home = FileManager.default.homeDirectoryForCurrentUser
            let pictures = home.appendingPathComponent("Pictures")
            let desktop = home.appendingPathComponent("Desktop")
            if FileManager.default.fileExists(atPath: pictures.path) {
                panel.directoryURL = pictures
            } else if FileManager.default.fileExists(atPath: desktop.path) {
                panel.directoryURL = desktop
            }
        }
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            done(panel.urls)
        }
        if let window, !NeverInFront.isKept {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    nonisolated static func find(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let types = [
            "public.image",
            "public.movie",
            "com.adobe.pdf",
            "public.text",
            "public.spreadsheet",
            "public.presentation",
            "org.openxmlformats.wordprocessingml.document",
            "com.microsoft.word.doc",
            "public.json",
            "public.archive",
        ].map { #"kMDItemContentTypeTree == "\#($0)""# }.joined(separator: " || ")
        let text = "(\(types)) && kMDItemLastUsedDate >= $time.today(-30)"
        guard let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, [home.path] as CFArray, 0)
        MDQuerySetMaxCount(query, 500)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        var found: [(url: URL, used: Date)] = []
        for index in 0..<MDQueryGetResultCount(query) {
            guard let raw = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
                  let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            else { continue }
            found.append((URL(fileURLWithPath: path), used))
        }
        return kept(found, home: home)
    }

    nonisolated static func kept(_ found: [(url: URL, used: Date)], home: URL) -> [URL] {
        let left = ["Library", ".t3"].map { home.appendingPathComponent($0).path + "/" }
        return found
            .filter { file in
                !file.url.pathComponents.contains { $0.hasPrefix(".") && $0 != "." } && !left.contains { file.url.path.hasPrefix($0) }
            }
            .sorted { $0.used > $1.used }
            .prefix(shown)
            .map(\.url)
    }
}
