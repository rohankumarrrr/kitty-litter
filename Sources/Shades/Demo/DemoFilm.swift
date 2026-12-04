import AppKit

@MainActor
final class DemoFilm {
    private static let scale: CGFloat = 2
    private static let mostFrames = 12
    private static let width: CGFloat = 1600

    private let view: NSView
    private let part: NSRect
    private let file: URL
    private var frames: [(image: CGImage, at: TimeInterval)] = []

    init(of view: NSView, part: NSRect?, to file: URL) {
        self.view = view
        self.part = part ?? view.bounds
        self.file = file
    }

    func shoot(for seconds: TimeInterval) async -> String {
        let started = Date()
        while Date().timeIntervalSince(started) < seconds {
            if let image = frame() { frames.append((image, Date().timeIntervalSince(started))) }
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
        guard let strip = strip(), (try? strip.write(to: file)) != nil else { return "couldn't film" }
        return "filmed \(file.path) \(frames.count) frames in \(String(format: "%.0f", seconds * 1000))ms"
    }

    private func frame() -> CGImage? {
        view.window?.displayIfNeeded()
        CATransaction.flush()
        guard let layer = view.layer?.presentation() ?? view.layer, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(part.width * Self.scale), height: Int(part.height * Self.scale), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: Self.scale, y: Self.scale)
        if view.isFlipped {
            context.translateBy(x: -part.minX, y: part.maxY)
            context.scaleBy(x: 1, y: -1)
        } else {
            context.translateBy(x: -part.minX, y: -part.minY)
        }
        layer.render(in: context)
        return context.makeImage()
    }

    private func strip() -> Data? {
        guard !frames.isEmpty else { return nil }
        let count = min(frames.count, Self.mostFrames)
        let shown = (0..<count).map { frames[$0 * (frames.count - 1) / max(count - 1, 1)] }
        let gap = Opal.Space.small
        let cell = NSSize(width: part.width + gap, height: part.height + gap + TypeRole.time.line)
        let columns = min(max(Int((Self.width - gap) / cell.width), 1), count)
        let rows = (count + columns - 1) / columns
        let size = NSSize(width: cell.width * CGFloat(columns) + gap, height: (cell.height + gap) * CGFloat(rows) + gap)
        let picture = SheetDrawing(height: size.height) { view in
            MessagesInk.sidebar.setFill()
            view.bounds.fill()
            for (index, frame) in shown.enumerated() {
                let box = NSRect(x: gap + cell.width * CGFloat(index % columns), y: gap + (cell.height + gap) * CGFloat(index / columns), width: self.part.width, height: self.part.height)
                NSImage(cgImage: frame.image, size: box.size).draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                TypeRole.time.words("\(Int(frame.at * 1000)) ms", MessagesInk.soft).draw(at: NSPoint(x: box.minX, y: box.maxY + Opal.Space.tight))
            }
        }
        picture.setFrameSize(size)
        return ChannelImages.png(of: picture, scale: 1)
    }
}
