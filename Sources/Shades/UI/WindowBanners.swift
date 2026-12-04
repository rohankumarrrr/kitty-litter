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

    private(set) var entries: [Entry] = []
    private(set) var banners: [OpalBanner] = []

    var naturalHeight: CGFloat {
        CGFloat(banners.count) * OpalBanner.height
    }

    func show(book: ChannelBook, focus: String?) {
        var next: [Entry] = []
        if book.cantReachT3 {
            next.append(Entry(
                id: "offline",
                message: "\(CatWords.cantReachT3). \(CatWords.appName) will reconnect on its own.",
                symbol: "wifi.slash",
                tone: .warning
            ))
        }
        if let lockdown = book.waiting.lockdown {
            let name = book.name(of: ChannelID.kitten(lockdown.kitten))
            next.append(Entry(
                id: "lockdown",
                message: "Lockdown: \(name)",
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
        if let focus, !focus.isEmpty {
            next.append(Entry(
                id: "focus",
                message: focus,
                symbol: "target",
                tone: .neutral
            ))
        }
        guard next != entries else { return }
        entries = next
        rebuild()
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
