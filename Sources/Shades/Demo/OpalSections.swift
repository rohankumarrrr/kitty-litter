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
            OpalSheet.Section(title: "Buttons", note: "QuietButton: all five styles across rest, hover, pressed, focused and disarmed, plus all eight sizes.", view: buttons),
            OpalSheet.Section(title: "Fields and picks", note: "OpalField, OpalFieldGroup, OpalSearchField, OpalSelect, QuietSwitch, QuietCheckbox and QuietSegments.", view: fieldsAndPicks),
            OpalSheet.Section(title: "Badges, counts and tooltip", note: "OpalBadge, OpalCount, OpalDot and OpalTooltipView.", view: badgesAndTooltip),
            OpalSheet.Section(title: "Menus, popover and dialog", note: "OpalMenuView (dropdown and context densities), OpalPopover and OpalDialogCard.", view: overlays),
            OpalSheet.Section(title: "Banner, empty state, rows and cards", note: "OpalBanner, OpalEmptyState, OpalSectionLabel, OpalFlatRow, OpalBoard and OpalCard.", view: surfaces),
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

    private static var buttons: NSView {
        let styles: [(String, QuietButton.Style)] = [
            ("filled", .filled), ("outlined", .outlined), ("quiet", .quiet), ("text", .text), ("danger", .danger),
        ]
        let states = ["Rest", "Hover", "Pressed", "Focused", "Disarmed"]
        let rowStep: CGFloat = 52
        let colLeft: CGFloat = 110
        let colStep: CGFloat = 148
        let sizesTop = CGFloat(styles.count) * rowStep + 32
        let view = SheetDrawing(height: sizesTop + 104) { _ in
            for (col, state) in states.enumerated() {
                TypeRole.label.words(state, MessagesInk.soft).draw(at: NSPoint(x: colLeft + CGFloat(col) * colStep, y: 0))
            }
            for (row, (name, _)) in styles.enumerated() {
                let y = 26 + CGFloat(row) * rowStep
                TypeRole.smallCode.words(name, MessagesInk.soft).draw(at: NSPoint(x: 0, y: y + 10))
            }
            TypeRole.label.words("Sizes and icon buttons", MessagesInk.soft).draw(at: NSPoint(x: 0, y: sizesTop))
        }
        for (row, (_, style)) in styles.enumerated() {
            let y = 26 + CGFloat(row) * rowStep
            for col in 0..<states.count {
                let title = style == .danger ? "Delete" : style == .filled ? "Allow" : "Action"
                let button = QuietButton(title, style: style, size: .standard)
                if col == 1 { button.forcedHover = true }
                if col == 2 { button.forcedPress = true }
                if col == 3 { button.forcedFocus = true }
                if col == 4 { button.isArmed = false }
                button.setFrameOrigin(NSPoint(x: colLeft + CGFloat(col) * colStep, y: y))
                view.addSubview(button)
            }
        }
        let withIcon = QuietButton("New kitten", style: .filled, size: .standard, leadingSymbol: "plus")
        let iconButtons: [QuietButton] = [
            (.iconLarge, "bell"), (.icon, "paperclip"), (.iconSmall, "xmark"), (.iconTiny, "stop.fill"),
        ].map { size, symbol in
            let button = QuietButton(symbol, style: .outlined, size: size)
            button.symbol = symbol
            return button
        }
        let listening = QuietButton.mic()
        listening.showListening(true)
        let sizeRow: [NSView] = [
            QuietButton("Large", style: .outlined, size: .large),
            QuietButton("Standard", style: .outlined, size: .standard),
            QuietButton("Small", style: .outlined, size: .small),
            QuietButton("Tiny", style: .outlined, size: .tiny),
            withIcon,
        ] + iconButtons + [listening]
        var x: CGFloat = 0
        for control in sizeRow {
            control.setFrameOrigin(NSPoint(x: x, y: sizesTop + 28 + (40 - control.frame.height) / 2))
            view.addSubview(control)
            x = control.frame.maxX + Opal.Space.medium
        }
        return view
    }

    private static var fieldsAndPicks: NSView {
        let view = SheetDrawing(height: 268) { _ in }
        let rest = OpalField("", placeholder: "Message Shades")
        rest.usesSingleLineMode = true
        rest.frame = NSRect(x: 0, y: 0, width: 240, height: OpalField.height)

        let focused = OpalField("Release notes", placeholder: "Title")
        focused.usesSingleLineMode = true
        focused.forcedFocus = true
        focused.frame = NSRect(x: 260, y: 0, width: 240, height: OpalField.height)

        let disarmed = OpalField("Read only", placeholder: "")
        disarmed.usesSingleLineMode = true
        disarmed.isArmed = false
        disarmed.frame = NSRect(x: 520, y: 0, width: 200, height: OpalField.height)

        let search = OpalSearchField(placeholder: "Search threads", shortcut: "⌘K")
        search.frame = NSRect(x: 740, y: 0, width: 260, height: OpalSearchField.height)

        let errorGroup = OpalFieldGroup(label: "Kitten name", value: "", placeholder: "Mittens", error: "Pick a name before saving.")
        errorGroup.frame = NSRect(x: 0, y: 56, width: 280, height: errorGroup.naturalHeight)

        let select = OpalSelect(["Avenir Next", "SF Pro", "New York"], selected: 0, size: .standard)
        select.setFrameOrigin(NSPoint(x: 304, y: 80))

        let smallSelect = OpalSelect(["Ask before everything", "Accept edits", "Auto"], selected: 1, size: .small)
        smallSelect.setFrameOrigin(NSPoint(x: select.frame.maxX + Opal.Space.large, y: 84))

        let focusedSelect = OpalSelect(["Small", "Default", "Large"], selected: 1, size: .standard)
        focusedSelect.forcedFocus = true
        focusedSelect.setFrameOrigin(NSPoint(x: smallSelect.frame.maxX + Opal.Space.large, y: 80))

        let swOff = QuietSwitch()
        let swOn = QuietSwitch()
        swOn.isOn = true
        let swFocused = QuietSwitch()
        swFocused.isOn = true
        swFocused.forcedFocus = true
        let swSmall = QuietSwitch(size: .small)
        swSmall.isOn = true
        let swDisarmed = QuietSwitch()
        swDisarmed.isOn = true
        swDisarmed.isArmed = false

        let cbEmpty = QuietCheckbox()
        cbEmpty.title = "Empty"
        cbEmpty.role = .body
        cbEmpty.sizeToFit()
        let cbTicked = QuietCheckbox()
        cbTicked.title = "Also send to Steve"
        cbTicked.role = .body
        cbTicked.isOn = true
        cbTicked.sizeToFit()
        let cbFocused = QuietCheckbox()
        cbFocused.title = "Focused"
        cbFocused.role = .body
        cbFocused.isOn = true
        cbFocused.forcedFocus = true
        cbFocused.sizeToFit()
        let cbDisarmed = QuietCheckbox()
        cbDisarmed.title = "Disarmed"
        cbDisarmed.role = .body
        cbDisarmed.isArmed = false
        cbDisarmed.sizeToFit()

        let segments = QuietSegments(["Small", "Default", "Large"], selected: 1)
        let focusedSegments = QuietSegments(["Steer", "Queue"], selected: 0)
        focusedSegments.forcedFocus = true

        let toggles: [NSView] = [swOff, swOn, swFocused, swSmall, swDisarmed, cbEmpty, cbTicked, cbFocused, cbDisarmed]
        var x: CGFloat = 0
        for control in toggles {
            control.setFrameOrigin(NSPoint(x: x, y: 172 + (28 - control.frame.height) / 2))
            view.addSubview(control)
            x = control.frame.maxX + Opal.Space.large
        }
        segments.setFrameOrigin(NSPoint(x: 0, y: 224))
        focusedSegments.setFrameOrigin(NSPoint(x: segments.frame.maxX + Opal.Space.row, y: 224))
        [rest, focused, disarmed, search, errorGroup, select, smallSelect, focusedSelect, segments, focusedSegments].forEach(view.addSubview)
        return view
    }

    private static var badgesAndTooltip: NSView {
        let view = SheetDrawing(height: 44) { _ in }
        let items: [NSView] = [
            OpalBadge("Neutral", style: .neutral),
            OpalBadge("Running", style: .neutral, symbol: "sparkles"),
            OpalBadge("Waiting on you", style: .warning, symbol: "exclamationmark.circle"),
            OpalBadge("Failed", style: .error, symbol: "xmark.circle"),
            OpalBadge("PR 205", style: .outlined, symbol: "arrow.triangle.pull"),
            OpalCount(3, size: .list),
            OpalCount(12, size: .tile),
            OpalDot(.unread),
            OpalDot(.working),
            OpalDot(.needsYou),
            OpalDot(.done),
            OpalDot(.warning),
            OpalTooltipView("Open in T3 Code"),
        ]
        var x: CGFloat = 0
        for item in items {
            item.setFrameOrigin(NSPoint(x: x, y: (36 - item.frame.height) / 2))
            view.addSubview(item)
            x = item.frame.maxX + Opal.Space.large
        }
        return view
    }

    private static var overlays: NSView {
        let dropdown = OpalMenuView([
            .label("Thread"),
            .action(OpalMenu.Action(title: "Open in T3 Code", symbol: "arrow.up.forward.app", shortcut: "⌘O")),
            .action(OpalMenu.Action(title: "Pin to top", symbol: "pin", isChecked: true)),
            .action(OpalMenu.Action(title: "Move to…", symbol: "folder", submenu: [.action(OpalMenu.Action(title: "Archive"))])),
            .separator,
            .action(OpalMenu.Action(title: "Delete thread", symbol: "trash", isDestructive: true)),
        ], density: .dropdown, minWidth: 236)
        dropdown.highlighted = 1

        let context = OpalMenuView([
            .action(OpalMenu.Action(title: "Copy link", symbol: "link")),
            .action(OpalMenu.Action(title: "Mark unread", symbol: "circle.fill")),
            .action(OpalMenu.Action(title: "Disabled", symbol: "slash.circle", isArmed: false)),
            .separator,
            .action(OpalMenu.Action(title: "Remove", symbol: "trash", isDestructive: true)),
        ], density: .context, minWidth: 188)
        context.highlighted = 4

        let popover = OpalPopover(title: "Notifications", note: "Mute this kitten on Mac while keeping alerts on your phone.")

        let renameField = OpalField("Release polish", placeholder: "Thread name")
        renameField.usesSingleLineMode = true
        renameField.frame = NSRect(x: 0, y: 0, width: 420, height: OpalField.height)
        let dialog = OpalDialogCard(
            title: "Delete this thread?",
            message: "Its messages go from The Kitty Litter. Files in your workspace stay where they are.",
            confirmTitle: "Delete",
            isDestructive: true,
            body: renameField,
            onCancel: {},
            onConfirm: {}
        )
        let dialogWidth: CGFloat = 460
        dialog.frame = NSRect(x: 560, y: 0, width: dialogWidth, height: dialog.naturalHeight(width: dialogWidth))

        dropdown.setFrameOrigin(NSPoint(x: 0, y: 0))
        context.setFrameOrigin(NSPoint(x: dropdown.frame.maxX + Opal.Space.row, y: 0))
        popover.setFrameOrigin(NSPoint(x: dropdown.frame.maxX + Opal.Space.row, y: context.frame.maxY + Opal.Space.large))

        let height = max(dropdown.frame.maxY, popover.frame.maxY, dialog.frame.maxY) + Opal.Space.large
        let view = SheetDrawing(height: height) { _ in }
        [dropdown, context, popover, dialog].forEach(view.addSubview)
        return view
    }

    private static var surfaces: NSView {
        let columnWidth: CGFloat = 736
        let banner = OpalBanner("T3 Code isn't answering. Your messages will send once it's back.", symbol: "wifi.exclamationmark", tone: .warning, action: ("Try again", {}))
        banner.frame = NSRect(x: 0, y: 0, width: columnWidth, height: OpalBanner.height)

        let section = OpalSectionLabel("Waiting on you", count: 2, action: ("Clear", {}))
        section.frame = NSRect(x: 0, y: banner.frame.maxY + Opal.Space.row, width: columnWidth, height: OpalSectionLabel.height)

        let rowRest = OpalFlatRow(symbol: "bubble.left", title: "Pricing page copy", detail: "Updated the hero headline and added the FAQ rows.", time: "4m", dot: .unread)
        rowRest.frame = NSRect(x: -OpalFlatRow.horizontalBleed, y: section.frame.maxY + Opal.Space.small, width: columnWidth + OpalFlatRow.horizontalBleed * 2, height: rowRest.naturalHeight(width: columnWidth + OpalFlatRow.horizontalBleed * 2))

        let rowHover = OpalFlatRow(symbol: "wrench.and.screwdriver", title: "Hover row", detail: "Fills raised at once under the pointer.", time: "12m", dot: .working)
        rowHover.forcedHover = true
        rowHover.frame = NSRect(x: -OpalFlatRow.horizontalBleed, y: rowRest.frame.maxY, width: columnWidth + OpalFlatRow.horizontalBleed * 2, height: rowHover.naturalHeight(width: columnWidth + OpalFlatRow.horizontalBleed * 2))

        let rowSelected = OpalFlatRow(symbol: "checkmark.circle", title: "Selected and focused row", detail: "Shows selected fill and the 2-point violet line inside.", time: "1h")
        rowSelected.isSelected = true
        rowSelected.forcedFocus = true
        rowSelected.showsDivider = false
        rowSelected.frame = NSRect(x: -OpalFlatRow.horizontalBleed, y: rowHover.frame.maxY, width: columnWidth + OpalFlatRow.horizontalBleed * 2, height: rowSelected.naturalHeight(width: columnWidth + OpalFlatRow.horizontalBleed * 2))

        let board = OpalBoard(name: "Steve Pawsniak", jacket: Opal.kittens[0], age: "2m ago", rows: [
            OpalBoardRow(symbol: "hand.raised", title: "Run: swift test", detail: "Waiting for your approval to run the test suite.", isStopped: true, actions: [
                OpalBoardRow.Action(title: "Deny", style: .outlined) {},
                OpalBoardRow.Action(title: "Allow", style: .filled) {},
            ]),
            OpalBoardRow(symbol: "questionmark.circle", title: "Which colour for the new tile?", detail: "Teal or Sage.", isStopped: false, actions: [
                OpalBoardRow.Action(title: "Answer", style: .outlined) {},
            ]),
        ])
        board.frame = NSRect(x: 0, y: rowSelected.frame.maxY + Opal.Space.row, width: columnWidth, height: board.naturalHeight(width: columnWidth))

        let narrowBoard = OpalBoard(name: "Narrow wrap", jacket: Opal.kittens[1], age: "5m ago", rows: [
            OpalBoardRow(symbol: "hand.raised", title: "Approve deploy", detail: "Buttons wrap under the words when narrow.", isStopped: true, actions: [
                OpalBoardRow.Action(title: "Deny", style: .outlined) {},
                OpalBoardRow.Action(title: "Allow", style: .filled) {},
            ]),
        ])
        let rightX = columnWidth + Opal.Space.row
        let rightWidth = OpalSheet.room - rightX
        narrowBoard.frame = NSRect(x: rightX, y: 0, width: rightWidth, height: narrowBoard.naturalHeight(width: rightWidth))

        let empty = OpalEmptyState(symbol: "tray", title: "Nothing waiting on you", message: "When a kitten stops to ask a question or needs approval, it lands here.", action: ("New thread", {}))
        empty.frame = NSRect(x: 0, y: board.frame.maxY + Opal.Space.row, width: columnWidth, height: empty.naturalHeight(width: columnWidth))

        let part1 = SheetDrawing(height: TypeRole.name.line + Opal.Space.hair + TypeRole.body.line) { _ in
            TypeRole.name.words("Approval card", MessagesInk.strong).draw(at: .zero)
            TypeRole.body.words("Raised surface, 14 corner, 16 inside, no shadow.", MessagesInk.soft).draw(at: NSPoint(x: 0, y: TypeRole.name.line + Opal.Space.hair))
        }
        let part2 = SheetDrawing(height: TypeRole.body.line) { _ in
            TypeRole.body.words("Parts split by a 1-point border hairline.", MessagesInk.text).draw(at: .zero)
        }
        let card = OpalCard(parts: [part1, part2])
        card.frame = NSRect(x: rightX, y: narrowBoard.frame.maxY + Opal.Space.row, width: rightWidth, height: card.naturalHeight(width: rightWidth))

        let height = max(empty.frame.maxY, card.frame.maxY)
        let view = SheetDrawing(height: height) { _ in }
        [banner, section, rowRest, rowHover, rowSelected, board, narrowBoard, empty, card].forEach(view.addSubview)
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
