import Foundation
import ShadesCore

enum PhonePage {
    static let html = PageMarkup.html

    private static let styleParts = [
        PageStart.style,
        PagePlaces.style,
        PageHeader.barStyle,
        PageSearch.style,
        PageHeader.headStyle,
        PageArt.style,
        PagePairing.notifyStyle,
        PageHome.style,
        PageHome.tabsStyle,
        PageShades.style,
        PageArt.facesStyle,
        PageMessage.style,
        PageRows.style,
        PageBox.alsoStyle,
        PageRows.listsStyle,
        PageSearch.hitsStyle,
        PageCards.style,
        PageUsage.style,
        PageBox.style,
        PageVoice.style,
        PageMessage.picturesStyle,
        PageSheets.style,
        PageFilePreview.style,
        PagePairing.style,
    ]
    static let style = styleParts.joined(separator: "\n\n") + "\n"

    static let colors: String = {
        let hex = Opal.hex
        let rgba = { (color: UInt32, alpha: CGFloat) in
            "rgba(\(color >> 16 & 0xff), \(color >> 8 & 0xff), \(color & 0xff), \(alpha))"
        }
        return """

            :root { color-scheme: dark;
              --page: #000000; --white: #ffffff; --body: rgba(255, 255, 255, 0.8); --secondary: rgba(255, 255, 255, 0.62); --label: rgba(255, 255, 255, 0.62);
              --dim: \(hex(Opal.dim)); --raised: \(hex(Opal.raised)); --control: \(hex(Opal.control)); --control-hover: \(hex(Opal.controlHover));
              --selected: \(hex(Opal.selected)); --border: \(hex(Opal.border)); --field-edge: \(hex(Opal.fieldEdge));
              --violet: \(hex(Opal.violet)); --primary: \(hex(Opal.primary)); --primary-pressed: \(hex(Opal.primaryPressed)); --lilac: \(hex(Opal.lilac));
              --good: \(hex(Opal.good)); --warning: \(hex(Opal.warning)); --warning-surface: \(hex(Opal.warningSurface)); --error: \(hex(Opal.error)); --error-text: \(hex(Opal.errorText)); --error-surface: \(hex(Opal.errorSurface)); --error-edge: \(rgba(Opal.error, 0.3));
              --glass: \(rgba(Opal.raised, 0.94)); --glass-surface: \(rgba(Opal.raised, 0.82)); --glass-edge: rgba(255, 255, 255, 0.08);
              --card-top: \(rgba(Opal.cardTop, Opal.cardTopAlpha)); --card-bottom: \(rgba(Opal.cardBottom, Opal.cardBottomAlpha));
              --card-top-solid: \(hex(Opal.cardTop)); --card-bottom-solid: \(hex(Opal.cardBottom));
              --shades: \(hex(Opal.hue(Opal.shadesHue, lightness: 0.68)));
              --rim-line: linear-gradient(90deg, \(hex(Opal.rimCyan)), \(hex(Opal.rimViolet)), \(hex(Opal.rimPink))); }

            """
    }()

    static func size(_ size: TextSize) -> String {
        guard size != .standard else { return "" }
        return "\n:root { --size: calc(100% * \(TypeRole.bodySize(at: size)) / \(TypeRole.bodySize(at: .standard))); }\n"
    }

    static func font(_ family: String?) -> String {
        guard let family, !family.isEmpty, family != Settings.defaultMessagesFont else { return "" }
        let stack: String
        switch family {
        case "SF Pro":
            stack = #"-apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif"#
        case "New York":
            stack = "ui-serif, Georgia, serif"
        case "SF Pro Rounded":
            stack = "ui-rounded, -apple-system, BlinkMacSystemFont, sans-serif"
        case "SF Mono":
            stack = "ui-monospace, Menlo, monospace"
        default:
            let safe = family
                .unicodeScalars
                .filter { $0.value >= 0x20 && $0.value != 0x7F }
                .map { scalar -> String in
                    switch scalar {
                    case "\\": return #"\\"#
                    case "\"": return #"\""#
                    default: return String(scalar)
                    }
                }
                .joined()
            guard !safe.isEmpty else { return "" }
            stack = #""\#(safe)", -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif"#
        }
        return "\n:root { --font: \(stack); }\n"
    }

    private static let scriptParts = [
        PageStart.script,
        PageAsks.script,
        PagePairing.script,
        PageStream.script,
        PagePlaces.script,
        PageMessage.cutScript,
        PageScroll.script,
        PageHeader.marksScript,
        PageSearch.script,
        PageArt.script,
        PageHome.script,
        PageShades.script,
        PageRows.script,
        PageMessage.script,
        PageSheets.reactScript,
        PageMessage.markupScript,
        PageSheets.linkScript,
        PageCards.script,
        PageUsage.script,
        PageHeader.script,
        PageSheets.script,
        PageFilePreview.script,
        PageBox.script,
        PageVoice.script,
        PagePairing.codeScript,
        PageStart.lastScript,
    ]
    static let script = scriptParts.joined(separator: "\n\n")

    static let manifest = """
        {"name": "The Kitty Litter", "short_name": "Kitty Litter", "start_url": "/?key=home", "scope": "/", "display": "standalone",
         "background_color": "#000000", "theme_color": "#000000", "icons": [{"src": "/icon.png", "sizes": "180x180", "type": "image/png"}]}
        """

    static let worker = #"""
        'use strict';
        self.addEventListener('push', (event) => {
          let message = {};
          try { message = event.data ? event.data.json() : {}; } catch (error) {}
          event.waitUntil(self.registration.showNotification(message.title || 'The Kitty Litter', { tag: message.tag, icon: '/icon.png', data: { key: message.key } }));
        });
        self.addEventListener('notificationclick', (event) => {
          event.notification.close();
          const url = '/?key=' + encodeURIComponent((event.notification.data && event.notification.data.key) || 'activity');
          event.waitUntil((async () => {
            for (const client of await clients.matchAll({ type: 'window', includeUncontrolled: true })) {
              await client.navigate(url);
              return client.focus();
            }
            return clients.openWindow(url);
          })());
        });
        """#
}
