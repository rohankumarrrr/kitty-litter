import AppKit
import ShadesCore

final class WindowBanners: QuietView {
    struct Entry: Equatable {
        var id: String
        var message: String
        var symbol: String
        var tone: OpalBanner.Tone
        var actionTitle: String?
    }

    var onDoNotDisturb: (() -> Void)?
    var onLockdownOff: (() -> Void)?

    private var usageEntry: Entry?
    private var usageAction: (() -> Void)?
    private var lastBook: ChannelBook?
    private var lastFocus: String?

    private(set) var entries: [Entry] = []
    private(set) var banners: [OpalBanner] = []

    override var wantsUpdateLayer: Bool { true }

    var naturalHeight: CGFloat {
        CGFloat(banners.count) * OpalBanner.height
    }

    @discardableResult
    func setUsageLine(
        _ message: String?,
        symbol: String = "gauge.with.needle",
        tone: OpalBanner.Tone = .neutral,
        action: (title: String, run: () -> Void)? = nil
    ) -> Bool {
        if let message, !message.isEmpty {
            usageEntry = Entry(
                id: "usage",
                message: message,
                symbol: symbol,
                tone: tone,
                actionTitle: action?.title
            )
            usageAction = action?.run
        } else {
            usageEntry = nil
            usageAction = nil
        }
        return apply(book: lastBook, focus: lastFocus)
    }

    func show(book: ChannelBook, focus: String?) {
        lastBook = book
        lastFocus = focus
        _ = apply(book: book, focus: focus)
    }

    @discardableResult
    private func apply(book: ChannelBook?, focus: String?) -> Bool {
        var next: [Entry] = []
        if let book {
            if book.cantReachT3 {
                next.append(Entry(
                    id: "offline",
                    message: "\(CatWords.cantReachT3). \(CatWords.appName) will reconnect on its own.",
                    symbol: "wifi.slash",
                    tone: .warning
                ))
            }
            if let lockdown = book.waiting.lockdown {
                next.append(Entry(
                    id: "lockdown",
                    message: book.kitten(lockdown.kitten).map { CatWords.lockdownOn($0.name) } ?? CatWords.lockdownHoldsEverything,
                    symbol: "lock.fill",
                    tone: .warning,
                    actionTitle: "Turn off"
                ))
            }
            if book.waiting.doNotDisturb {
                next.append(Entry(
                    id: "dnd",
                    message: CatWords.doNotDisturbOn,
                    symbol: "moon.fill",
                    tone: .neutral,
                    actionTitle: "Turn off"
                ))
            }
        }
        if let focus, !focus.isEmpty {
            next.append(Entry(
                id: "focus",
                message: focus,
                symbol: "target",
                tone: .neutral
            ))
        }
        if let usageEntry {
            next.append(usageEntry)
        }
        guard next != entries else { return false }
        entries = next
        rebuild()
        return true
    }

    func restyle() {
        rebuild()
    }

    private func rebuild() {
        banners.forEach { $0.removeFromSuperview() }
        banners = entries.map { entry in
            let action: (title: String, run: () -> Void)? = entry.actionTitle.map { title in
                (title, { [weak self] in
                    switch entry.id {
                    case "dnd": self?.onDoNotDisturb?()
                    case "lockdown": self?.onLockdownOff?()
                    case "usage": self?.usageAction?()
                    default: break
                    }
                })
            }
            let banner = OpalBanner(entry.message, symbol: entry.symbol, tone: entry.tone, action: action)
            addSubview(banner)
            return banner
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        var y: CGFloat = 0
        for banner in banners {
            banner.frame = NSRect(x: 0, y: y, width: bounds.width, height: OpalBanner.height)
            y += OpalBanner.height
        }
    }
}
