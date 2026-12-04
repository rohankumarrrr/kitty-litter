import AppKit

final class OlderRowView: ChannelRowView {
    private let button: QuietButton

    init(isLoading: Bool, onPress: @escaping () -> Void) {
        button = QuietButton(isLoading ? CatWords.loadingOlder : CatWords.loadOlder, style: .text, size: .small, onPress: onPress)
        button.isArmed = !isLoading
        super.init(frame: .zero)
        addSubview(button)
    }

    override var isPressable: Bool { button.isArmed }
    override func press() { button.onPress?() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat) -> CGFloat {
        button.frame.origin = NSPoint(x: ((width - button.frame.width) / 2).rounded(), y: Opal.Space.snug)
        return button.frame.height + Opal.Space.snug * 2
    }

    override func draw(_ dirtyRect: NSRect) {
        if showsRing { QuietFocus.ring(capsule: button.frame) }
    }
}
