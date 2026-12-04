import AppKit

@MainActor
enum OpalSections {
    static func all(jackets: [UInt32]) -> [OpalSheet.Section] {
        [
            OpalSheet.Section(title: "Type", note: "TypeRole. Each carries its size, line, weight and tracking.", view: type),
            OpalSheet.Section(title: "Space", note: "Opal.Space", view: space),
            OpalSheet.Section(title: "Corners", note: "Opal.Corner, and a capsule for what's fully round.", view: corners),
            OpalSheet.Section(title: "Shadows", note: "Opal.Lift, drawn on body so they show. On the page the edge does the separating.", view: shadows),
            OpalSheet.Section(title: "Icons", note: "Icon, always regular.", view: icons),
            OpalSheet.Section(title: "Light", note: "Only for the box, the open section's bar, the New line, the cat's bubble and a kitten's tile.", view: light),
            OpalSheet.Section(title: "Controls", note: "QuietButton, OpalField, QuietSwitch, QuietCheckbox and QuietSegments", view: controls),
            OpalSheet.Section(title: "Colour", note: "Opal, every token a window is built from.", view: colour),
            OpalSheet.Section(title: "Kittens", note: "Each on its tile, then as the cat on the chrome.", view: kittens(Opal.kittens + jackets)),
        ]
    }

    private static let gap = Opal.Space.row

    private static func caption(_ text: String, centredUnder rect: NSRect) {
        let words = TypeRole.caption.words(text, MessagesInk.soft)
        words.draw(at: NSPoint(x: (rect.midX - words.size().width / 2).rounded(), y: rect.maxY + Opal.Space.small))
    }

    private static func across(_ count: Int, side: NSSize, top: CGFloat = 0) -> [NSRect] {
        (0..<count).map { NSRect(x: CGFloat($0) * (side.width + gap), y: top, width: side.width, height: side.height) }
    }

    private static var type: NSView {
        let roles = TypeRole.all
        let tops = roles.reduce(into: [CGFloat(0)]) { $0.append($0.last! + max($1.role.line, TypeRole.body.line) + Opal.Space.small) }
        return SheetDrawing(height: tops.last!) { view in
            for ((name, role), top) in zip(roles, tops) {
                let box = NSRect(x: 220, y: top, width: view.bounds.width - 220, height: role.line)
                MessagesInk.raised.setFill()
                box.fill()
                TypeRole.smallCode.words(name, MessagesInk.text).draw(at: NSPoint(x: 0, y: top + (role.line - TypeRole.smallCode.line) / 2))
                TypeRole.time.words("\(points(role.font.pointSize))/\(points(role.line))", MessagesInk.soft).draw(at: NSPoint(x: 120, y: top + (role.line - TypeRole.time.line) / 2))
                role.words("The plans sit on a new grid now, 1,024 wide and up", MessagesInk.strong).draw(at: box.origin)
            }
        }
    }

    private static func points(_ value: CGFloat) -> String { Double(value).formatted(.number.precision(.fractionLength(0...1))) }

    private static var space: NSView {
        let steps: [(String, CGFloat)] = [
            ("hair", Opal.Space.hair), ("tight", Opal.Space.tight), ("snug", Opal.Space.snug), ("small", Opal.Space.small), ("cozy", Opal.Space.cozy), ("medium", Opal.Space.medium),
            ("large", Opal.Space.large), ("roomy", Opal.Space.roomy), ("row", Opal.Space.row), ("block", Opal.Space.block), ("section", Opal.Space.section),
        ]
        return SheetDrawing(height: 80) { _ in
            for ((name, step), box) in zip(steps, across(steps.count, side: NSSize(width: 68, height: 48))) {
                MessagesInk.accent.setFill()
                NSRect(x: box.midX - step / 2, y: box.maxY - step, width: step, height: step).fill()
                caption("\(name) \(points(step))", centredUnder: box)
            }
        }
    }

    private static var corners: NSView {
        SheetDrawing(height: 100) { _ in
            let boxes = across(Opal.Corner.allCases.count + 1, side: NSSize(width: 112, height: 68))
            for (corner, box) in zip(Opal.Corner.allCases, boxes) {
                Opal.surface(box, corner, fill: MessagesInk.raised, edge: Ink.hex(Opal.fieldEdge))
                caption("\(corner) \(points(corner.rawValue))", centredUnder: box)
            }
            let capsule = boxes.last!
            MessagesInk.raised.setFill()
            NSBezierPath(capsule: capsule).fill()
            Ink.hex(Opal.fieldEdge).setStroke()
            NSBezierPath(capsule: capsule, inset: Opal.line / 2).stroke()
            caption("capsule", centredUnder: capsule)
        }
    }

    private static var shadows: NSView {
        let view = SheetDrawing(height: 180) { view in
            Opal.surface(NSRect(x: 0, y: 0, width: view.bounds.width, height: 148), .group, fill: MessagesInk.text)
        }
        for (lift, box) in zip(Opal.Lift.allCases, across(Opal.Lift.allCases.count, side: NSSize(width: 200, height: 68), top: 40)) {
            let floating = SheetDrawing(height: box.height) { view in
                Opal.surface(view.bounds, .card, fill: MessagesInk.raised, edge: Ink.hex(Opal.fieldEdge))
                let name = TypeRole.name.words("\(lift)", MessagesInk.strong)
                name.draw(at: NSPoint(x: Opal.Space.large, y: (view.bounds.height - name.size().height) / 2))
            }
            floating.frame = box.offsetBy(dx: gap, dy: 0)
            lift.raise(floating)
            view.addSubview(floating)
        }
        return view
    }

    private static var icons: NSView {
        let symbols = ["bell", "pawprint", "bubble.left", "list.bullet", "magnifyingglass", "plus", "ellipsis", "arrow.up", "mic", "paperclip", "chevron.right", "doc.on.doc", "face.smiling", "arrow.up.forward.app"]
        let rowHeight = Opal.Space.block
        return SheetDrawing(height: rowHeight * CGFloat(Icon.allCases.count)) { _ in
            for (row, icon) in Icon.allCases.enumerated() {
                let y = CGFloat(row) * rowHeight
                TypeRole.time.words("\(icon) \(points(icon.rawValue))", MessagesInk.soft).draw(at: NSPoint(x: 0, y: y + (rowHeight - TypeRole.time.line) / 2))
                for (column, symbol) in symbols.enumerated() {
                    icon.draw(symbol, MessagesInk.text, in: NSRect(x: 120 + CGFloat(column) * 60, y: y, width: rowHeight, height: rowHeight))
                }
            }
        }
    }

    private static var light: NSView {
        SheetDrawing(height: 220) { _ in
            let cards = across(3, side: NSSize(width: 260, height: 140))
            for (box, (light, name)) in zip(cards, [(Opal.Light.shades, "Shades"), (.of(Opal.kittens[1]), "Sky"), (.of(Opal.kittens[7]), "Sage")]) {
                Opal.card(in: box, light: light)
                TypeRole.name.words(name, MessagesInk.strong).draw(at: NSPoint(x: box.minX + Opal.Space.large, y: box.minY + Opal.Space.large))
                TypeRole.body.words("The cat's bubble, lit in whoever's speaking", MessagesInk.text)
                    .draw(in: NSRect(x: box.minX + Opal.Space.large, y: box.minY + Opal.Space.large + TypeRole.name.line, width: box.width - Opal.Space.large * 2, height: TypeRole.body.line * 2))
            }
            let left = cards[2].maxX + gap
            for (index, words) in ["Open tab", "New"].enumerated() {
                let y = CGFloat(index) * 48
                TypeRole.name.words(words, MessagesInk.strong).draw(at: NSPoint(x: left, y: y))
                Opal.rimLine(in: NSRect(x: left, y: y + TypeRole.name.line + Opal.Space.tight, width: 160, height: index == 0 ? 2 : Opal.line))
            }
            Opal.meter(in: NSRect(x: left, y: 104, width: 160, height: 12), fraction: 0.42, tick: 0.5)
            Opal.meter(in: NSRect(x: left, y: 128, width: 160, height: 12), fraction: 0.8, over: true, tick: 0.6)
            let symbols = ["bell", "bubble.left", "number", "gearshape", "moon"]
            for (index, (symbol, box)) in zip(symbols, across(symbols.count, side: NSSize(width: 40, height: 40), top: 164)).enumerated() {
                Opal.tile(in: box, light: .drifting(index, of: symbols.count))
                Icon.strip.draw(symbol, MessagesInk.strong, in: box)
            }
        }
    }

    private static var controls: NSView {
        let view = SheetDrawing(height: 100) { _ in }
        let disarmed = QuietButton("Send", style: .plain)
        disarmed.isArmed = false
        let listening = QuietButton.mic()
        listening.showListening(true)
        let focused = QuietButton("Focused", style: .plain)
        let on = QuietSwitch()
        on.isOn = true
        let ticked = QuietCheckbox()
        ticked.title = "Also send to Steve"
        ticked.isOn = true
        ticked.sizeToFit()
        let row: [NSView] = [QuietButton("Allow", style: .filled), QuietButton("Open in T3", style: .plain), QuietButton("Copy", style: .text), disarmed, focused, listening, QuietSwitch(), on, ticked, QuietSegments(["Small", "Default", "Large"], selected: 1)]
        var x: CGFloat = 0
        for control in row {
            control.setFrameOrigin(NSPoint(x: x, y: 0))
            view.addSubview(control)
            x = control.frame.maxX + Opal.Space.large
        }
        // Outside the repo: AppKit only gives the keyboard to a view in the key window.
        view.addSubview(SheetRing(frame: focused.frame))
        let field = OpalField("", placeholder: "Message Shades")
        field.usesSingleLineMode = true
        field.frame = NSRect(x: 0, y: 48, width: 280, height: TypeRole.body.line + Opal.Space.medium)
        view.addSubview(field)
        return view
    }

    private static var colour: NSView {
        let surfaces = [Opal.chrome, Opal.page, Opal.raised, Opal.control, Opal.controlHover, Opal.selected, Opal.border, Opal.fieldEdge]
        let words = [Opal.white, Opal.body, Opal.secondary, Opal.dim, Opal.violet, Opal.primary, Opal.lilac]
        let states = [Opal.info, Opal.good, Opal.warning, Opal.error, Opal.rimCyan, Opal.rimViolet, Opal.rimPink]
        let rowHeight: CGFloat = 64
        return SheetDrawing(height: rowHeight * 3) { _ in
            for (row, colors) in [surfaces, words, states].enumerated() {
                for (color, box) in zip(colors, across(colors.count, side: NSSize(width: 92, height: 28), top: CGFloat(row) * rowHeight)) {
                    Opal.surface(box, .control, fill: Ink.hex(color), edge: Ink.hex(Opal.fieldEdge))
                    caption(Opal.hex(color).uppercased(), centredUnder: box)
                }
            }
        }
    }

    private static func kittens(_ colors: [UInt32]) -> NSView {
        let side = NSSize(width: 64, height: 64)
        let perRow = Int((OpalSheet.room + gap) / (side.width + gap))
        let rowHeight: CGFloat = 108
        let rows = (colors.count + perRow - 1) / perRow
        return SheetDrawing(height: rowHeight * CGFloat(rows) + 80) { view in
            for (index, color) in colors.enumerated() {
                let box = across(perRow, side: side, top: CGFloat(index / perRow) * rowHeight)[index % perRow]
                Opal.tile(in: box, light: .of(color))
                CatStamp.draw(CatPose(frame: .sit), jacket: color, in: box.insetBy(dx: Opal.Space.small, dy: Opal.Space.small), on: view)
                caption(Opal.hex(color).uppercased(), centredUnder: box)
            }
            let top = rowHeight * CGFloat(rows)
            Opal.surface(NSRect(x: 0, y: top, width: view.bounds.width, height: 80), .group, fill: MessagesInk.sidebar)
            var x = Opal.Space.large
            for size: CGFloat in [16, 24, 32, 40, 48] {
                CatStamp.draw(CatPose(frame: .sit), jacket: colors[0], in: NSRect(x: x, y: top + (80 - size) / 2, width: size, height: size), on: view)
                x += size + gap
            }
        }
    }
}

private final class SheetRing: NSView {
    override func draw(_ dirtyRect: NSRect) { QuietFocus.ring(capsule: bounds) }
}
