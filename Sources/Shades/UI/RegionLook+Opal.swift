import AppKit
import ShadesContext

extension RegionLook {
    @MainActor static var opal: RegionLook {
        RegionLook(
            dim: Ink.hex(Opal.page).withAlphaComponent(0.42),
            halo: Ink.hex(Opal.white).withAlphaComponent(0.85),
            edge: Ink.hex(Opal.error),
            pillFill: MessagesInk.text,
            pillEdge: .clear,
            pillWords: MessagesInk.paper,
            hintFont: TypeRole.caption.font,
            sizeFont: TypeRole.count.font,
            pillCorner: Opal.Corner.control.rawValue
        )
    }
}
