import AppKit

final class OlderRowView: ChannelRowView {
    private let button: QuietButton

    init(isLoading: Bool, onPress: @escaping () -> Void) {
        button = QuietButton(isLoading ? CatWords.loadingOlder : CatWords.loadOlder, style: .text, onPress: onPress)
        button.isArmed = !isLoading
        super.init(frame: .zero)
        addSubview(button)
    }

    override var isPressable: Bool { button.isArmed }
    override func press() { button.onPress?() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func fit(width: CGFloat) -> CGFloat {
        button.frame.origin = NSPoint(x: ((width - button.frame.width) / 2).rounded(), y: 6)
        return button.frame.height + 12
    }

    override func draw(_ dirtyRect: NSRect) {
        if showsRing { QuietFocus.ring(button.frame, radius: button.frame.height / 2) }
    }
}
