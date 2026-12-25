# The Kitty Litter's design

The Kitty Litter is laid out, built and animated the way [OpenBot](https://github.com/CopilotKit/OpenBot) is, in Opal Horizon's colours. From OpenBot come the layout, the components, the type steps, the spacing, the corners and the motion. From Opal come every colour and light in the few places it means something. The default face is Avenir Next on both Mac and phone. It's dark only, on the Mac and on the phone.

OpenBot is MIT licensed, copyright 2026 CopilotKit. Everything here is rebuilt in AppKit and CSS from its measurements, at commit `887e6d9`, and none of its code or drawings is copied. If that changes, its notice goes in a third-party notices file that ships with the app.

This page is the spec. Every surface is built from it, and nobody picks a size, a corner, a shadow, a time or a curve by hand. `DesignTests`, `OpalRoleTests` and `OpalScaleTests` hold the parts a test can.

- [Principles](#principles)
- [Colour](#colour)
- [Kittens](#kittens)
- [Type](#type)
- [Space, corners, shadows and icons](#space-corners-shadows-and-icons)
- [Light](#light)
- [Layout](#layout)
- [Controls](#controls)
- [Motion](#motion)
- [The phone](#the-phone)
- [Conventions](#conventions)
- [Don't](#dont)
- [Not there yet](#not-there-yet)
- [In code](#in-code)

## Principles

- **One calm column.** The conversation is the page. Nothing sits beside it until you ask for it.
- **Two sizes of words, 14 and 12,** with 15 for the conversation. Weight does the ranking, and size hardly ever does.
- **A flat page and opaque surfaces,** with one strength of hairline. A shadow only says how far something floats. Nothing in the page has one.
- **Colour enters only as light, and light means something.** The box glows while you type. A bar marks the open section. A line marks what's new. Nothing else in the window glows.
- **One filled button in a view,** for the thing you most likely want.
- **High contrast.** Names and titles are white, and everything you read holds 4.5:1.
- **Highlights are instant.** In a menu or a list the fill is under the pointer the moment the pointer is. Only buttons and cards ease.
- **The keyboard never waits.** What a key opens is open, with no animation.
- **Room is kept before something shows,** so nothing jumps when it does.
- **Do what the apps you use do.** Where Slack, Discord, iMessage or macOS has a settled way, that's the way here. See [Conventions](#conventions).

## Colour

Every value here is a token in `Opal.swift`. Use the role, never a raw hex.

### Surfaces

| Role | Token | Colour | For |
|---|---|---|---|
| Chrome | `chrome` | `#0A080D` | A main window's frame and sidebar, which sit flush on it |
| Page | `page` | `#0C0A10` | The page, and an outlined button or a tile on it |
| Raised | `raised` | `#15121B` | The message box, fields, a hovered row, cards, menus and dialogs |
| Control | `control` | `#1B1723` | A quiet button, a segmented track, a badge, code in a line of words |
| Control hover | `controlHover` | `#262030` | A hovered control, the chosen segment, the picked row of a menu |
| Selected | `selected` | `#1E1830` | A selected row, your own message |
| Border | `border` | `#241F2E` | Hairlines between things in content |
| Chrome border | `chromeBorder` | `#1F1B27` | Hairlines on the chrome |
| Field edge | `fieldEdge` | `#2B2536` | A control's edge, and the edge of what floats |

What OpenBot calls `background` is `page` here, `card` and `popover` are `raised`, `secondary` and `muted` are `control`, `accent` is `controlHover`, `sidebar` is `chrome`, `border` is `border`, `input` is `fieldEdge`, `muted-foreground` is `secondary`, `ring` is `violet`, `primary` is `primary`, `destructive` is `error`, and the sidebar's one tinted row is `selected`.

### Words

| Role | Token | Colour | Sits on |
|---|---|---|---|
| Title, figure | `white` | `#FFFFFF` | Anything, including the primary button |
| On a kitten's own colour | `black` | `#000000` | A kitten's colour where black reads better than white. Also what a fade cuts away, and a shadow |
| Body | `body` | `#E7E4EC` | Any surface |
| Secondary: times, names, captions | `secondary` | `#A09AAD` | Any surface, hover and selected included |
| Dim | `dim` | `#837D90` | Opaque chrome, page, raised and cards only. On a control, a hovered or selected row, it's under 4.5:1, so use secondary there. A control's edge, such as an unticked box, can be dim, since it needs 3:1 |
| Faint | `faint` | `#5E586B` | Words on a disarmed control only, which don't need to read |
| Label | white at 55% | | A group's label, on any surface (5.7:1 or better) |

### Light

| Role | Token | Colour |
|---|---|---|
| Accent: focus ring, selection, a ticked box, an unread bar | `violet` | `#8A6CFF` |
| Primary button | `primary` | `#7458E8` |
| Primary button, hovered | `primaryHover` | `#7A5DEE` |
| Primary button, pressed | `primaryPressed` | `#664DCC` |
| "Now", working, links, reply counts, hover ink | `lilac` | `#B9A6FF` |

Violet isn't for words: it falls under 4.5:1 on a hovered row. Words in the accent use lilac. White on the primary is 4.88:1, so the primary's hover moves only a quarter of the way toward violet, the furthest white still reads at 4.5:1, and pressing darkens it.

Selected words in a message are drawn the other way round, so they read whatever they sit on: light words go to `page` on violet (5.3:1), and black words on a kitten's bubble go to `body` on `page`, since violet can be as light as that bubble. They look the same with or without the keyboard. Without it, AppKit swaps in its own grey, which black words disappeared under, so The Kitty Litter keeps Opal's.

### Status

| Role | Token | Colour | Tinted surface |
|---|---|---|---|
| Info | `info` | `#7FD6FF` | `infoSurface` `#132430` |
| Good, done | `good` | `#7FE3C4` | |
| Warning | `warning` | `#F3E6A8` | `warningSurface` `#26231A` |
| Error, needs you | `error` | `#FF7A9A`, as words `errorText` `#FF97B1` | `errorSurface` `#2A1420` |

- **No orange anywhere, warnings included.** The only warm warning colour is pale yellow. `DesignTests` fails on any orange in the code.
- Status colours and kitten colours never stand in for each other. A kitten's colour says who, and a status colour says how it's doing.
- A count of what needs you is a rose capsule with page-coloured figures in it (8:1).
- Unfinished work that isn't running has a `secondary` dot, or a `warning` one, with its line in `warning` too, when nothing will wake it.
- The cat's glint and a kitten's status dot use the same four: lilac while it works, rose when it needs you or failed, mint when it's done. Its glint flashes the rim's cyan when it celebrates.

### The rim

`rimCyan` `#45CFFF` → `rimViolet` `#805CFF` → `rimPink` `#FF4FB8`, left to right or top to bottom. It's the only gradient, and only ever a line or a glow: along the foot of the box while you type, beside the open section, under an open tab, in the New line and in a meter.

## Kittens

Each kitten has one soft identity colour from this palette, in its `kitten.json` as `color`. It's the kitten's jacket on the pixel cat, its tile's light, the cat's bubble when that kitten speaks, and anywhere else it's picked out. Shades wears the black jacket, and its light is the [card's](#the-rimlit-card) hue 245.

| Name | Colour | OKLCH |
|---|---|---|
| Teal | `#56AFB3` | 0.70 0.085 199 |
| Sky | `#7FBDE4` | 0.77 0.085 237 |
| Cornflower | `#6A8BCF` | 0.64 0.109 264 |
| Indigo | `#706CBB` | 0.57 0.120 284 |
| Orchid | `#B777BB` | 0.66 0.121 325 |
| Plum | `#9E5B82` | 0.56 0.101 345 |
| Rosewood | `#D799B1` | 0.75 0.080 354 |
| Sage | `#94B68C` | 0.74 0.070 140 |

Why these:

- They follow Opal's rimlit hues, teal through violet to pink, and add a sage, so eight kittens can be told apart at a glance.
- Chroma stays at about 0.07 to 0.12 in OKLCH, about what Opal's lilac and cyan carry, and well under the 0.15 to 0.21 that read as loud.
- Lightness stays between 0.55 and 0.77. Any lighter and a jacket washes into the cat's white fur. Any darker and it goes muddy on the near-black.
- None is orange, and none sits near a status colour: each is at least 0.06 away in OKLab from mint, pale yellow, rose, cyan and lilac, and each pair is at least 0.08 apart. `DesignTests` holds all of that.

**For a new kitten,** pick the first colour in the table that no other kitten wears. Once all eight are taken, pick the one worn by the kitten it's least often seen beside. A kitten with no `color` gets one from this palette picked from its folder, so it's the same every time, though it may share one. Never invent a colour outside the palette: a new colour comes into the palette first, through this page and `DesignTests`.

## Type

The face is Avenir Next unless you pick another in Settings (including SF Pro and the other system faces), which every role then uses across both Mac and phone, except code (SF Mono / `ui-monospace`). Each role in `TypeRole.swift` carries its size, its line height, its weight and its tracking together, so nobody can set one without the others. Words are centred in their line, as CSS does it.

| Role | Size/line | Weight | Tracking | For |
|---|---|---|---|---|
| `caption` | 12/16 | Regular | | The line under a name, captions |
| `time` | 12/16 | Regular, tabular | | Times, ages |
| `label` | 12/16 | Medium | | A group's label, a field's name, a badge |
| `count` | 12/16 | Medium, tabular | | Counts |
| `section` | 12/16 | Medium | −0.025 em | A section's name in the strip |
| `keys` | 12/16 | Regular | +0.1 em | Shortcuts |
| `body` | 14/20 | Regular | | Descriptions, menu rows, everything without a role of its own |
| `name` | 14/20 | Medium | | A row's name, a button, a tab, a section's title |
| `thread` | 14/20 | Regular | −0.01 em | A thread in a list |
| `unread` | 14/20 | Semibold | −0.01 em | The same, unread |
| `said` | 15/22.5 | Regular | | What you say, and the box |
| `reply` | 15/25.5 | Regular | | What a kitten says |
| `heading1`, `heading2`, `heading3` | 20/26, 18/25, 16/23.5 | Semibold | | Headings in a reply |
| `title` | 16/24 | Medium | | A dialog's title, the header's |
| `panel` | 16/24 | Semibold | −0.025 em | The sidebar panel's title |
| `page` | 24/32 | Semibold | −0.025 em | A page's title |
| `intro` | 30/36 | Bold | −0.025 em | A kitten's name at the top of its page |
| `figure` | 30/36 | Semibold, tabular | +0.05 em | A code to type, such as your phone's |
| `code`, `smallCode` | 14/20, 12/16 | Regular, SF Mono | | A command, a path |

- **It's a 14 and 12 product.** 15 is for the conversation, 16 and up for titles, one a page, and for headings inside a reply.
- **Weight ranks, colour doesn't.** A name is `name` in white, what's under it `body` or `caption` in secondary. Unread is semibold and a violet dot, never another colour.
- **Nothing is in capitals,** and nothing is a light figure. A label is 12 medium in secondary.
- Counts, times and amounts use tabular figures, so a changing number holds still.
- **Text size in Settings** scales every role together, line and tracking with it: Small 93%, Default, Large 114% and Larger 129%, to the nearest half point. So 14 becomes 13, 14, 16 and 18. A control or a row that holds words grows with them.
- A face whose own lines are taller than a role's keeps its own, so nothing is cut.
- Strong words in a reply are the role's own at semibold, and code in a line of words is SF Mono at 14 on the line's own spacing.

## Space, corners, shadows and icons

### Space

One scale, in `Opal.Space`:

| | Points | For |
|---|---|---|
| `hair` | 2 | Between a name and the line under it |
| `tight` | 4 | Round a menu's rows, between a trigger and what it opens, icon to words in a small button |
| `snug` | 6 | Icon to words in a button, a menu row's sides, between a card's buttons |
| `small` | 8 | Icon to words in a row, the window's inset, a row above and below |
| `cozy` | 10 | A button's sides, a field's, a panel row's |
| `medium` | 12 | Between a row's picture, words and controls, inside the box |
| `large` | 16 | A page's sides, a card's inside |
| `roomy` | 20 | Inside a dialog |
| `row` | 24 | Between any two things in a conversation |
| `block` | 32 | A page's title to what's under it |
| `section` | 48 | Between a page's sections |

### Corners

`Opal.Corner`, through `NSBezierPath(_:_:inset:)`, which also keeps a small shape from being rounder than a capsule:

| | Points | For |
|---|---|---|
| `code` | 4 | Code in a line of words |
| `tick` | 6 | A checkbox |
| `control` | 8 | Buttons, fields, rows in a menu, tiles of 28 and 32 |
| `group` | 10 | Cards and boxes on a page, rows in the sidebar, tiles of 36, a segmented control |
| `card` | 14 | The message box, a bubble, menus, popovers, dialogs, a card in a conversation |
| `panel` | 15 | The window's inset panel, which keeps macOS's own window corner |

Counts, dots, switches and the send button are fully round: `NSBezierPath(capsule:inset:)`. Where one shape sits inside another, the outside corner is the inside one and the space between them.

### Lines

Every line is 1 point, `border` on the page and `chromeBorder` on the chrome. A control's own edge is `fieldEdge`, and one that's nothing but its edge, such as an empty checkbox, is `dim`, so it reads at 3:1.

### Shadows

`Opal.Lift` says how far something floats, and that's all a shadow is for: `Opal.Lift.menu.raise(view)`. They're black, so on these surfaces they barely show and the edge does the separating.

| | Shadow | On |
|---|---|---|
| `control` | 0 1 2, black 5% | An outlined button, a checkbox, a switch's knob, the chosen segment |
| `menu` | 0 10 15, black 10% | Menus, popovers, tooltips, a toolbar over a row |
| `dialog` | 0 25 50, black 25% | Dialogs, the command box |

Nothing in the page has one. What floats on your desktop has macOS's window shadow.

### Icons

SF Symbols, always at regular weight, in the colour of the words they're beside, through `Icon`. Beside secondary words an icon is secondary, and it takes its row's colour when the row is picked.

| | Points | For |
|---|---|---|
| `tiny` | 12 | Badges, the smallest buttons, Stop |
| `small` | 14 | A fold's chevron, Send's arrow |
| `standard` | 16 | Buttons, menus, fields, rows, tiles |
| `bar` | 18 | Buttons in a page's header |
| `strip` | 20 | The strip, the box's attach |

Filled only for what's on: a pinned pin, a mic that's listening, Stop.

## Light

Colour enters as light in these places, and nowhere else:

- **The message box** while you type in it: its violet glow, with the rim's light along its foot.
- **The bar beside the open section** in the strip, and the rim line under an open tab.
- **The New line** over what came in while you were away.
- **The cat's bubble,** a rimlit card, since it sits on your desktop like an Opal widget.
- **A kitten's tile,** from 32 points up. Smaller, the cat stands on no tile.

The recipes are exact. `OpalLight.swift` draws each one, so a view calls the helper rather than drawing its own.

### The rimlit card

True black glass, lit only along its bottom edge. It's Opal's desktop widget card, the one the cat's bubble copies, since both float on the desktop. As CSS:

```css
.card { border-radius: 14px; background: linear-gradient(#141318e8, #060508f0);
        box-shadow: inset 0 0 0 1px rgba(255,255,255,.07); padding: 16px; }
.card::before { /* the glow rising from the bottom edge */
  inset: auto 0 0 0; height: 72%;
  background: radial-gradient(70% 90% at 50% 112%, hsla(var(--h),100%,60%,.3), transparent 72%); }
.card::after { /* the rim, brightening up the lower sides into the bottom edge */
  border-radius: 14px; padding: 1.2px;
  background: linear-gradient(transparent 58%, hsla(var(--h),100%,68%,.55) 82%, hsl(var(--h),100%,68%)); }
```

- **Body:** `#141318` at 91% at the top to `#060508` at 94% at the bottom, with a 1-point white-7% hairline just inside the edge.
- **Glow:** over the bottom 72% of the card, an ellipse centred 12% below the bottom edge, 70% of the card wide and 90% of the glow's height tall in radius, from the light at 30% to clear at 72% of the way out.
- **Rim:** a 1.2-point line around the edge, clear down to 58% of the height, the light at 55% by 82%, and full at the bottom.
- **Its light:** a hue as `hsl(h, 100%, 68%)` for the rim and `hsl(h, 100%, 60%)` for the glow. Shades' is hue 245. A kitten's card uses its own colour for both.
- `Opal.card(in:corner:light:)`. It keeps what it draws by size, place between pixels and light, since every message in sight draws its card again on each step of a scroll: drawn afresh, a card costs about forty plain fills, and kept, about one. A card with a shape of its own, such as the bubble's with its tail, is drawn afresh. While the window is resized, or the sidebar's or a thread's edge is dragged, a message's card is drawn as its plain glass and hairline (`Opal.quickCard`), and only the messages in sight are measured again. Letting go draws everything in full, once, and the message at the top of what you were reading stays where it was. What's kept is drawn in the screen's colours, or in a picture's while `PictureDrawing` draws one, so it looks the same as drawing afresh, and it never asks the window's context, which isn't a bitmap and would log an error on every draw. What's kept stays under 16 MB and goes when The Kitty Litter closes.

### The Rimlight tile

A white glyph on a black tile, lit from below in its hue: an Opal Dock icon, and the frame for a kitten's cat.

- A rounded square with corners 22.5% of its side.
- The body is the card's black gradient. A glow of its light rises from the bottom centre: an ellipse centred on the bottom edge, as wide as the tile and 60% as tall in radius, from the light at 45% to clear.
- The rim is 1.5 points at a 40-point tile, scaled with it, and an app icon's is 1.4% of its side, as thin as other Dock icons': white at 22% across the top, clear down the sides, brightening into the light along the bottom.
- The glyph is white. In the app, a pixel cat goes on it as it is.
- A kitten's tile takes the kitten's colour. A tile that isn't a kitten's, such as a section's in a sidebar, takes a hue drifting down the list from 172° to 344°, teal to pink.
- `Opal.tile(in:light:)`, kept the same way as the card.

![Two Rimlight tiles drawn for reference, then The Kitty Litter's icon in the Dock and on a phone's Home Screen](images/app-icon.png)

The Kitty Litter's own icon is one, so it sits with the other Rimlight icons in a Dock. `AppIcon` draws it, from the cat's own art and `Opal.drawTile`, for every place it shows: the Dock while the app runs, the phone page's Home Screen icon, and `assets/AppIcon.icns`, which `swift run shades --draw-icon assets` redraws and a test keeps equal to the drawing.

- Its light is hue 161°, the mint of `good`, which is the cat's listening glint. A Dock of Rimlight icons drifts from teal to pink, about 13° a step, so a hue inside that run would sit one step from a neighbour. 161° sits just past the teal end, apart from all of them.
- The cat is white, as a Dock icon's glyph is: fur and outline `white`, the jacket `secondary`, and the shades and nose cut out so the tile shows through. Toward its foot it takes a wash of the light, clear at 57% down the tile, 26% at 70%, 65% from 80% on.
- The cat's 16-cell grid is 62% of the tile, in whole pixels per cell, so it stays sharp.
- In the Dock, the tile sits 100 pixels in from each side of 1,024, as Apple's icon grid has it. On the phone, it fills its square with no margin, since iOS rounds the corners itself.
- The running app shows the icon itself, which macOS draws as given, while a tinted icon style greys the copy in the app's bundle. Nothing is pasted onto the app, which would break its signature.

### The rim gradient

The rim's three stops as a line: under the open tab (2 points, under the label's width), the unread line (1 point, across the pane), and a meter's fill. `Opal.rim` is the gradient, and `Opal.rimLine(in:)` draws a line of it.

### The meter

A 3-point capsule track in white at 16%. Its fill runs cyan to violet while it's on plan, and violet to pink once it's past. A 1.5-point white tick, 9 points tall, marks where it should be. `Opal.meter(in:fraction:over:tick:)`.

## Layout

### The window

Three things on one ground of chrome:

- **The strip,** 56 wide, 8 in from the window's left: Activity, Kittens, Threads and Routines, each an icon with its name under it, and your picture at the foot, which opens Do Not Disturb, Lockdown, the shortcuts and Settings. It never moves.
- **The panel** beside it, for a section that's a list: its title, a search field, then each kitten with its threads hanging under it. It can be dragged wider, dragged or clicked shut, and opened again from the page's header or with ⌘B. The strip lights the panel while it's open, and Activity again once it's shut over Activity. Folding a kitten in a search lasts for that search.
- **The page,** one panel in `page` with a `panel` corner and a `chromeBorder` line, inset 8 from the window on its free sides. It's the only surface with an edge.

The window never scrolls. What's in the page scrolls inside it.

**One section** of the strip is 56 wide and 60 tall: a 36 tile in a `group` corner with a `strip` icon, then its name in `section`. At rest both are body at 75%. Hovered they're body, and the tile fills with body at 5%. Open, they're white on body at 7%, with the bar at the strip's left edge: 3 wide, 20 tall, in the rim's light, level with the tile. There's one bar, and it slides to the next section. A count of what needs you sits on the tile's top right corner, 16 tall.

**The panel's rows:** Shades sits first as a featured card (52 tall, `card` corner, rimlit tile, `"Routes to the right kitten"` subtitle, and a hairline separating it from specialist kittens). Each specialist kitten is 36 tall, with its cat at 24 and its name in `body`, and a thread under it 32, in `thread`, with its age or what it's doing at the right in `caption`. The open one is `selected`. A kitten with something waiting on you has a `warning` dot of 8. The order is fixed, so nothing moves under your pointer.

### A conversation

- The open thread is the page. Its header is 48 tall: the kitten's cat at 24, its name in `name`, the thread's title after it in secondary, and its buttons at the right with `bar` icons.
- One column, centred, with words at most **736** wide and 16 at each side. The box is at most **768**, so it stands 16 wider than the words.
- `row`, 24, between any two things: your message, an answer, a step's line, a card.
- **Yours** is a quiet bubble on the right: `selected`, a `card` corner, 12 at the sides and 8 above and below, at most 80% of the column, in `said`.
- **A kitten's answer is plain words,** the column's full width, in `reply`, with no bubble, no card and no fill. 15 between its blocks.
- What it did on the way is one line, "Worked for 12m", that opens.
- There are no faces, names or times in the column. The header says who, and the side says which of you. A day change is one centred `caption`.

### The box

- Centred at most **768** wide (scaling with Text Size) and 16 from the pane's sides and foot, in `raised` with a `card` corner and a 1-point `border` edge.
- **Flat at rest, even with the caret in it.** Only when it has the keyboard and words or attachments does its Opal glow light over 150 ms (instant under Reduce Motion).
- Words in `said` open 2 lines tall and grow up to 160 points (scaled with Text Size) before scrolling inside. Its controls sit on their own 32-point row 8 below the words so they never shift: `+` at the left (omitted where files can't go) and the round mic and filled Send/Queue/Stop button at the right.
- **Attachments:** up to 8 per message via `+`, paste or drag anywhere on the box, shown in a horizontal strip above the words as 80×80 pictures or 160×80 file chips with a 20-point round `×` 4 inside the corner. Refused files list in one dashed destructive box above the composer with one `×`.
- **Notices and links:** notices are a plain `body` line 8 above the box in `secondary` or `errorText`; links and web pictures still confirm in a floating bar aligned to the box's column before opening.
- **Question drawer:** when a kitten waits on an answer, a `control` drawer tucked 16 behind the box (20 narrower each side, top `card` corners, no bottom edge, scrolling past 320) lists choices with radio/checkbox marks and `1`–`9` keys, never pre-selecting or letting bare Return confirm, while the box placeholder switches to "Type your answer…".
- **Queueing, stop, and dictation:** typing while a kitten works stays open; with an empty box on a working thread, the round Send button switches to Stop (a filled square) and switches back to Send/Queue the moment you type or attach a file, while the thread header also offers Stop. Queued follow-ups sit above the box as 60% bubbles with "Queued · Send now · Remove" and join with line breaks when the turn finishes, with all their files: past ten, the rest follow in messages of their own, in order. They belong to the thread you queued them in: go somewhere else and they wait there, and they still go to that thread when its turn finishes, once, wherever you are in the window. Dictation streams into the box while the mic turns into a `control` Stop with a pulsing `MotionLoop` ring (stopped under Reduce Motion or when hidden); Return stops and keeps the words, Send stops and sends.
- **Stopped and Carry on:** a failed or cut-off thread shows a `StoppedNoticeRow` with **Carry on** (and `×` to dismiss, or Esc for the newest one in sight while you aren't typing, before Esc closes the thread); a thread you stopped shows a muted **Stopped** state in `secondary` (never error red) and, when child threads it launched are still working, a quiet notice row naming them with **Stop it too** / **Stop them too**. In **Activity**, In progress rows offer **Stop** while working and **Carry on** when failed or cut off, and the In progress header offers **Carry on all (N)** when two or more recent non-user-stopped failures are eligible. The phone mirrors Stop in the empty composer, Stop/Carry on on Activity rows, Carry on all (N) in the In progress header, and stopped/child notices in threads.

### A page

- One column of 736, centred, 48 above and 64 below, with the scroll bar at the page's own edge.
- Its title in `page` with its one action at the right, a sentence in secondary 8 under it, then 32 to what's under that.
- A section is its label in `name`, its count after it in secondary, and its action at the right, with 48 between sections.
- What's under it is flat rows split by lines, with no card round them. A row's words line up with its section's label. The row itself reaches 8 further on both sides, so its fill has room round the words.
- **Activity** groups what waits on you by who's asking: a board per kitten in a `group` corner, its header on `raised`. The count by the title, and `waiting` with an age on a board, are only for what waits on you: a reply or a report that came in while you were away sits in its own section with a plain age.
- **Shades' page** (`ShadesChannelView`) opens with a 40-point Rimlight tile Shades cat, the `"Shades"` title in `intro` beside a neutral `"Router"` badge, its subtitle in `body`, and its Notifications menu at the right, followed by a row of active-kitten mention chips (each inserting `@slug ` into the composer), the centred message box targeting the router without looking at your screen, a **Routing** section of structured routing cards (live status, direct answers, retryable failures, and rimlit destination cards in the target kitten's colour that open the exact thread in-app), and a **Recent** section for any Mac threads not covered by a routing card. Ages on the cards and in Recent keep up once a minute while the page is showing, changing in place, and are right as soon as you come back to it.
- **A kitten's page** opens with a 40-point Rimlight tile cat, the kitten's name in `intro`, its purpose and state in `body`, and its Notifications menu at the right, followed by the centred message box to start a thread, then **In progress**, up to five **Routines** (with Run now and a pause switch, plus **All routines (N)** when there are more), **Recent** flat thread rows (each with the first lines of its newest answer in plain words, with no Markdown marks, and its status badge, unread dot, pin mark and age) and an inline **Backlog** (`Doing`, `Next`, `Ideas`). Ages, and when a routine last ran or runs next, keep up once a minute while the page is showing, changing in place, and are right as soon as you come back to it.
- **Routines** lists every scheduled task across this Mac and your server grouped by kitten (24-point sharp cat, kitten name and count, 32 between groups) plus an **Other** bucket for non-kitten tasks. Each flat row has a 32-point status tile (clock, pause, warning, or a `MotionLoop` spinner while running), a clickable title that opens its bound thread, one factual status line derived from its bound thread's real latest run alongside its machine (`Mac` or `server`), **Run now**, and a `QuietSwitch`. There is no routine-creation composer; a quiet note explains that system timers (cron, systemd timers, git sync) aren't T3 tasks and that pausing and resuming an interval routine can shift its next run.
- **Usage** opens from the account menu's **Usage** row, whose shortcut column says how much of Claude's week is left (`29% left`), and takes the page like Routines, with no section of the strip lit. **Limits** is a `card` surface (`raised`, `border` edge, 12 inside) for each provider: its name in `name` and how fresh in `caption` at the right, then a row per window with its label in `body`, `71% used, resets Tue 8 PM` in `count` at the right, the meter under them with its tick where the window's time has got to, so passing the tick turns the fill violet to pink, and a projection in `caption` secondary. Banked resets and a provider T3 couldn't check follow in `caption`. **At API prices** has two `QuietSegments` (This week, 5 weeks, This month; Cost, Tokens) and **Show all** at the right while a filter is on, the total in `figure`, a secondary line with the range, what caching saved and the period before, and tokens without an API price in `warning`, never as $0. The bar chart reads like a meter standing up: a `body` line saying exactly what the shown bar holds, bars in `faint` with a `code` corner, the current period's in `dim` and the shown one in `body`, days still to come as a 2-point `control` line, and labels in `caption` secondary with the shown one white. Pointing shows a bar, a click pins it, and ← and → move it. Each breakdown row is 40 tall: the name in `name`, its value in `count` at the right, and a meter under them for its share of the largest. A model or provider row filters the page and sits on `tintOpen` while it does. A `caption` note at the foot says where the prices come from and how fresh they are, that claude.ai isn't counted, and how long T3 took.

### Widths

The window opens at 1120 by 860 and is never under 720 by 560. The sidebar panel defaults to 360 wide and drags between 236 and 480 (capped at 40% of the window); below 768 it moves into a 288-wide sheet over the page dimmed by chrome at 55%. With the panel shut the page takes its room, and any open thread renders as the full inset page (its transcript rail appearing automatically from 896 up). Words stop growing at 736, so a wide window has more room round them and not longer lines.

## Controls

Every control is one view, drawn in every state by the design sheet, and nobody draws one of their own. A control with a name says it to VoiceOver, and everything you can press you can press with the keyboard.

### States

- **Hover** changes a fill, never a size. On a button or a card it eases over 150 ms. In a menu or a list it's there at once.
- **Pressed,** a button gives to 97% while you hold it, and no colour changes. One that opens a menu doesn't give.
- **Keyboard focus** turns the control's edge violet and puts a 3-point band of violet at 50% outside it. It shows only when the keyboard moved there, except on a field, where typing is the point, and it goes as soon as the keyboard moves on or the window gives the keyboard up. On a row it's a 2-point violet line just inside.
- **Selected** is `selected` in a list, `controlHover` in a menu or a segmented control, and violet in a checkbox or a switch.
- **Disarmed** is the whole control at 50%. It takes no presses, and the pointer does nothing to it.

### Buttons

`QuietButton` is every button: a `control` corner, its words in `name` on one line, and an icon 6 before them. `large` is 40 tall, `standard` 36, `small` 28 and `tiny` 24. The smaller two have their words in `label`. On its own an icon's button is square: 36, 32, 28 and 24.

| Style | At rest | Hovered | Words |
|---|---|---|---|
| `filled`, the primary | `primary` | `primaryHover` | White |
| `outlined` | `page` with a `fieldEdge` line and a `control` shadow | `control` | Body |
| `quiet` | `control` | `controlHover` | Body |
| `text` | Nothing | `control` | Secondary, body when hovered |
| `danger` | `errorSurface` | `errorSurface`, a quarter of the way to `error` | `errorText` |

- One `filled` in a view, and one `danger` at most, only for what can't be undone.
- A button that picks one value from a menu says what's picked, with up and down chevrons after it. That's a select.
- Space presses a button that has the keyboard, and Return never does. A card's buttons start disarmed for a moment, so a click on its way somewhere else can't press one.

### Fields

36 tall, a `control` corner, `raised`, a `fieldEdge` line, 10 at the sides, words in `body` and a placeholder in secondary, since it's often the field's only label. While you type in it the edge is violet with the band outside it. What's wrong with a field is said under it in `errorText`, with the edge in `error`. The insertion point is lilac. A **search field** has a magnifier 8 in, the words 6 after it, and its shortcut at the right in `keys`.

### Switch, checkbox, segmented control

- **A switch** is 32 by 18, for a setting that acts at once. Off it's `control` with a `dim` edge and a secondary knob, and on it's `primary` with a white one. The knob slides over 150 ms.
- **A checkbox** is 16 square in a `tick` corner, for one of several choices or an option beside other things. Empty it has a `dim` edge, and ticked it's `primary` with a white tick of 12.
- **A segmented control** is a 32-tall `control` track in a `group` corner, 3 inside, its words in `name`. The chosen one is raised in `controlHover` with a line. Nothing slides between them.

### Badge and count

- **A badge** is 20 tall, 8 at the sides, in `label`, for a state in words. Neutral ones are secondary on `control`. A state that's yours to act on is `warning` on `warningSurface`, a failure `errorText` on `errorSurface`, and an outlined one is for a link such as a pull request.
- **A count** of what needs you is a rose capsule with page-coloured figures: 20 tall in a list, 16 on a tile. Unread is a violet dot of 8 and never a count of its own.

### Tooltip

An icon's name, above it, after half a second of hovering: body for its fill and page for its words, in `caption`, 28 tall, in a `control` corner. Once one is up, the next one along shows at once. It's never for a name that's already on screen.

### Menu and popover

- `raised` with a `fieldEdge` line, a `card` corner, 6 inside for a dropdown and 4 for a context menu, and the `menu` shadow, 4 from what opened it.
- A dropdown row is 32 tall in `body` in a `control` corner, 8 at its sides, a `standard` icon and 8; a context menu row is 28 tall with 6 at its sides and 6 after the icon. The picked one is `controlHover` at once. What deletes is `errorText` on `errorSurface`. A tick sits at the right, and a shortcut is there in `keys`.
- Groups have a `label` and a line between them. A menu under a row opens beside it, its first row level.
- The arrow keys move, a letter goes to the next row that starts with it, Return and Space pick, Escape closes, and Home and End go to the ends.
- **A popover** is the same surface, 288 wide and 10 inside, for a little more than a list.
- The menu bar's and the cat's own menus are the system's, since they open outside any window.

### Dialog

For what can't be undone, and for a new name. Anything else is a page. At most 512 wide and 85% of the window tall, `raised` in a `card` corner with the `dialog` shadow, over the window dimmed by the chrome at 55%: 20 inside, its title in `title`, a sentence in secondary, and its buttons at the bottom right, Cancel first and then the act by its name. It says what goes and what stays. Escape and a press outside close it, and Return never does the act.

### Banner

One line across the top of the page for what's true of the whole app, such as T3 Code not answering: 40 tall, `raised`, a line under it, an icon, the words in `body`, and its action as a `text` button. It keeps its height whatever it says.

### Empty state

Where the rows would be: a 1-point dashed line in a `card` corner, 24 inside, centred, a 32 tile in a `group` corner with a `standard` icon, what's missing in `name`, one sentence on how the first one arrives in secondary, and an `outlined` button if there's something to press.

### Rows and cards

- **The section's label:** `name` in white, its count in secondary 8 after it, its action at the right end.
- **The flat row:** at least 48 tall, 8 above and below. A 32 tile in a `control` corner, `page` with a line and a `standard` icon in secondary, a dot of 8 on its corner for a state. Then 12, its name in `name` over one or two lines in secondary, and its age at the right in `time`. A hovered row is `raised`.
- **The board row,** for something that waits on you: a 28 tile, 12 and 14 inside, its name, a line of detail, and its buttons at the right, 28 tall and 6 apart. The tile is `warning` on `warningSurface` where a kitten has stopped for you. In a narrow page its buttons go under the words.
- **The board** it sits on: a `group` corner and a line, its header on `raised` with the kitten's cat at 24, its name and how long it's waited.
- **The card,** for something in a conversation: `raised`, a line, a `card` corner, 16 inside, with lines between its parts. It has no shadow.
- **The sent-file card,** under a kitten's reply (`SentFileCardView` on Mac, `.sent-file` on phone): at most 384 wide, `card` corner (14), `control` at 40% with a 1-point `border` edge, `medium` (12) inside, a 40-point `group`-corner file-type tile (`strip` icon), the filename in `name`, its kind and folder in `caption`, and a `small` (28-point) `outlined` Open button.
- **The in-app file previewer** (`FilePreviewOverlay` on Mac, `#filesheet` on phone): opens over the conversation when you click any attached file tile (`AttachedFileTileButton` / `.file-btn` / `.picture-btn`), inline workspace file link (`.channelFile` / `.file-link`), workspace file card, or **Preview** in `LinkBar` / `#linksheet` for a public `https://` direct file link. On Mac it uses an Opal `dialog` scrim and `page` card (`card` corner, 1-point `border` edge) with a header bar (file icon, filename, format/size/folder subtitle, `QuietSegments` mode switcher for Markdown Rendered/Raw, JSON Pretty/Raw, or CSV/TSV Table/Raw, **Copy**, **Open** or **Open in Browser**, and Close), native `PDFKit` page view with page counter and zoom controls for PDFs, whose percentage is the size the page is really shown at (it opens fitted to the width, and pressing the percentage goes back to that), Opal-coloured JSON highlighting (with **Not valid JSON** over a file only when it can't be read, **Too large to format** over a large one, and **Showing the start of a large file** over one that's cut), a virtualized `OverlayScrollView` table for CSV/TSV, monospace text/code (including dynamic UTF-8 fallback for safe unknown extensions), images, and a binary summary with a primary **Open in default app** button. On phone it opens a bottom sheet with safe DOM construction, Rendered/Pretty/Table/Wrap toggles, Copy, Share/Save, and Mac-rendered PDF page images.

### Scrollers

The system's overlay scrollers, on every Mac and with a mouse plugged in too. They float over what they scroll, so its right edge is the same with the bar and without it. `OverlayScrollView` and `OverlayScroller`.

## Motion

`Motion` is the only way anything moves. It's a few names over Core Animation, so the app itself sleeps while things move.

| Name | Time | Curve | For |
|---|---|---|---|
| `open` | 150 ms | House | What opens from something you pressed: menus, popovers, tooltips |
| `change` | 150 ms | House | A button's fill, its edge and its give |
| `arrive` | 200 ms | House | Something new: a message, a row, a file, a card |
| `fold` | 220 ms | House | An answered decision card folding to its one-line summary |
| `sidebar` | 200 ms | In and out, `(.77, 0, .175, 1)` | The panel |
| `sheet` | 250 ms | Sheet, `(.32, .72, 0, 1)` | A sheet, 40 in from its edge |
| `pane` | 300 ms | House | A pane beside the page |
| `settle` | 150 ms | Plain ease-out, `(0, 0, .2, 1)` | A dialog, a switch, a window that comes or goes |
| `glow` | 150 ms | Plain ease-out | The box's glow |
| `slide` | A spring with no bounce, 250 ms to the eye | | The bar beside the open section |

The house curve is `cubic-bezier(.23, 1, .32, 1)`: 68% done at a fifth of the time, so it answers at once and settles softly.

- **What floats** comes in over `open` from 95% with a slide of 8 out of what opened it, and goes the same time back with no slide. A dialog grows from 98% over `settle` and slides nowhere.
- **What's new** fades in and rises 8 over `arrive`, once. Rows on a list's first build rise 6, 40 ms apart, twelve at most. A conversation you open brings in its newest eight rows, 30 ms apart.
- **Working is one look:** a soft band of light crosses the words in 2.4 s, never under 55%, for every kind of waiting. A working cat runs. Never both dots and a running cat.
- **The box's glow:** with the keyboard and words in it, the box's edge goes to violet at 60%, a 4-point band of violet at 15% goes round it, violet at 20% falls under it, and the rim's light lies along its foot.
- **Everything carries on from where it is.** Reverse something halfway and it turns round there, in proportion to how far it had got. Nothing jumps and nothing restarts.
- **What a key opened is just there.** ⌘K, ⌘B, ⌘[ and the rest don't animate. What arrives does, whatever you pressed, and so does the box's glow, since typing is what lights it.
- **A button gives to 97% while it's held,** unless it opens a menu, which opens under it without a give.
- **What you closed is gone at once.** It takes no more clicks, Tab or VoiceOver from the moment it's closed, and only a picture of it plays out.
- **Words you're reading never move.** An answer isn't faded in word by word, following it never scrolls smoothly, and search results never animate.
- **Loops are for work under way,** and they stop when the window is covered.
- **Reduce Motion** drops every move, stagger and loop, and keeps a fade where one helps.

## The phone

The page in your phone's browser is the same design at a phone's sizes, on the phone's own black. Its stylesheet uses Avenir Next by default (`--font`, following Settings on your Mac, with code staying `ui-monospace`), takes these as variables, and sizes its type in `em`, so everything grows with the phone's own text size.

| Variable | Value | For |
|---|---|---|
| `--type-tab` | 28/34, 700, −0.02 em | A tab's title |
| `--type-page` | 24/32, 600, −0.025 em | A kitten's name on its page |
| `--type-bar` | 17/22, 600 | A pushed page's name |
| `--type-body` | 16/24 | What you say, and the box |
| `--type-reply` | 16/25 | What a kitten says |
| `--type-name` | 16/22, 500, 600 unread | A row's name |
| `--type-line` | 14/20 | The line under it |
| `--type-caption` | 12/16, 500 over a group | Times, labels |
| `--space-tight`, `-small`, `-medium`, `-large`, `-row`, `-block` | 4, 8, 12, 16, 24, 32 | The Mac's scale, with 16 at the page's sides |
| `--corner-control`, `-group`, `-card`, `-box` | 8, 10, 14, 22 | The Mac's, and the box's own, which is rounder at a phone's size |
| `--ease` | `cubic-bezier(.23, 1, .32, 1)` | The house curve |
| `--ease-page` | `cubic-bezier(.32, .72, 0, 1)` | Pages and sheets |
| `--time-open`, `--time-arrive`, `--time-page` | 150, 200, 280 ms | What opens, what arrives, going between pages |

- Everything you can press is 44 tall or has 44 to press. A row fills `raised` across the whole width the moment a finger lands.
- Nothing has a hover look, and what waits for hover on the Mac is always shown.
- Its tab bar and its header are the only glass, since they float over what scrolls.
- A kitten's reply is bare full-width prose (16/24) with no bubble or card, 16 between blocks, 8-radius code blocks whose sideways scroll survives live updates, and an expandable steps line beside the running `work` cat when working or after tool use. Your messages sit right-aligned in a quiet bubble (at most 85%, 12 corner, 10×14 padding) with no avatar or time; centred time dividers show only on gaps of 30 minutes or more, speaker headers show only when multiple kittens speak, reactions open on long press (or via the keyboard `.react` control), new rows rise 8 px over 200 ms, and upward scroll pauses following or loads older posts near the top.
- **The box** is a rounded-24 `raised` composer sitting in normal flex flow at the foot of the locked `#app` shell beneath `#scroll` (never `position: fixed`, so the feed never scrolls behind it and iOS WebKit's caret stays pinned inside `#words`; 12 px side padding, 1 px `border` turning `violet` on focus, 94 px tall at rest with a 40–144 px auto-growing textarea above a 32 px tools row; growing vertically advances `#scroll` only by the height gained so typing never touches `window.scrollTo` or flickers the viewport). Attach (`+`) opens `#attachsheet`, and the optional "Also send to" pill sits beside it, while the round mic and filled send arrow sit at the right (all 32 px with 44 px hit slop via `::after`); attachments sit in a horizontal strip above the words as 12-corner `control` chips capped at 208 px (photo thumbnails shrunk to JPEG up to 10 MB, video poster thumbnails with a play badge or a `selected` video icon tile, and file-type icon tiles with extension and size metadata for videos and general files up to 50 MB); tapping Send keeps the keyboard open (`pointerdown` prevents default), bare Return makes a new line, and ⌘Return / Ctrl-Return submits. Tapping the mic swaps the 32 px tools row in place for a recording bar (violet border, cancel `×`, breathing violet dot, five live lilac level bars, tabular elapsed time, and a filled stop/done button; Reduce Motion holds the dot and bars still) and then a quiet "Transcribing…" state before appending the cleaned text into the box without auto-sending.
- **Locked viewport and scroll stability:** `html` and `body` lock root scrolling (`overflow: hidden`) while `#app` stretches edge-to-edge (`top: var(--app-top, 0px); bottom: 0`, with `@media (display-mode: standalone)` setting `height: 100vh` on `html`, `body`, and `#app` to bypass WebKit Bug 237961's ~59 px bottom gap in `black-translucent` `viewport-fit=cover` Home Screen PWAs, and `html.keyboard #app` switching to `bottom: auto; height: var(--app-h, 100%)` while a keyboard or accessory bar is up) and `#scroll` owns all vertical scrolling with `overscroll-behavior-y: contain` (plus a 1 px `#stage` overflow while the keyboard is up so short feeds still trap scroll chaining on iOS Safari). Scrolling, sending, and rubber-band bounce never move `window`, never shift `#top` or `#box`, and header hide/show ignores rubber-band overscroll past the top or bottom of `#scroll`. Dragging down from `#scroll` across `#box`, pulling down on `#box` itself, or swiping down at the top of a short thread dismisses the keyboard without interrupting normal reading scrolls or voice recording.
- **Decisions, Activity and Backlog:** in-chat requests (approvals, asks, and `choose` cards) draw a `raised` 12-corner card with a `warning` badge, radio rows (`label` over `does`) that start unchecked, and a bottom-right primary capsule that stays disabled until picked (Return never confirms). Activity rows sit edge-to-edge on `page` with bottom hairlines, a lit kitten tile, equal-width 40 px Deny/Allow buttons (44 px hit slop, Return blocked on Allow) or unchecked radio choice lists with a disabled-until-picked capsule, no-fill secondary links underneath, and an edge-to-edge "Allow notifications" row with a native `<input type="checkbox" switch>`. At the foot of Activity, kittens' `idea` blocks sit in a quiet unbadged **Ideas** section (never counted in badges or pushes, up to 3 shown per kitten with "Show N more", explicit **Do it** [Return blocked], **Later**, and **No** buttons). Backlog sections group rows in `raised` 8-corner cards with 56 px rows and inset hairlines.
- **Shades on the phone (`PageShades`):** Shades stays pinned at the top of the Kittens tab as an inset `card`-corner rimlit card (`.row.place.featured`). Opening it shows the centred rimlit Shades hero, a horizontal scrollable strip of active-kitten mention chips (`.kchip`, 44 px touch targets that insert `@slug ` into the composer), the active bottom composer targeting the router without touching the Mac's screen, and the live routing feed where direct answers sit as bare prose and routed handoffs render as tappable Opal rimlit cards (`.routed.lit`) in the destination kitten's colour.
- **Mac asleep on the phone (`#macstatus`, `.offline`, `#box.paused`):** when the Always-On Mobile Hub serves Standby-Live views while the Mac sleeps, `#macstatus` sits above content in `var(--error-text)` on `var(--error-surface)` with a `var(--error-edge)` hairline without overlapping `#usage` or `#top`; paused Mac routines (`.routine.offline`) show the pause glyph and `Paused · Mac asleep · Mac` in `var(--error-text)`; Mac-only kittens on Home (`.place.offline`, `.dot.offline`) show `Mac asleep` and their dot in `var(--error-text)`; and paused Mac-only composers (`#box.paused`) disable input and buttons with `var(--error-text)` placeholder text.
- **Usage on the phone (`PageUsage`):** **Usage** sits on the Kittens list with the `usage` bars icon and Claude's week left as its state. Its page draws the Mac's added-up board: a `raised` 20-corner card per provider with each window's line, a 3 px meter in the rim's light with a white tick where its time has got to, and its projection in `secondary`; then 44 px tall `control` switches for the range and Cost or Tokens, the total at 30 px semibold, its line in `secondary`, the unpriced line in `warning`, and a 144 px bar chart (bars in `dim`, the current period's in `secondary`, the shown one `white`, days to come as a 2 px `control` line). A tap, a drag across it, or ← and → shows a bar's exact numbers in the line above it, and rows by model and provider carry a meter for their share. It's drawn again only when something on it changed, keeping the focus where it was, and it goes with the rows when you search or go back. While the Mac sleeps, a `secondary` line at the top says when your Mac added the numbers up. Nothing on it is see-through.
- **Sheets and swipes:** `#attachsheet` (three 52 px rows with `control` icon wells and `lilac` glyphs: Photos & Videos, Take Photo or Video, and Choose Files, each invoking its hidden `<input type="file">` synchronously before dismissing so iOS Safari keeps the user gesture), `#linksheet` (still confirming every link and web picture before opening) and `#reactsheet` slide up as 24-corner bottom sheets with a 36×5 grab handle, locking page scroll while open and dismissing via drag (past a third of height or 500 px/s), Escape, or backdrop tap. Unread channels, done reports and ignorable Activity rows also support a leftward swipe (with a 24 px right-edge guard) alongside their visible buttons.
- `prefers-reduced-motion` keeps the fades and drops the rest.

## Conventions

Where an app you use every day has a settled way of doing something, do it that way.

- **A message's actions never sit above it.** They're icons under it or at its edge, shown on hover in room that's already there. Reactions sit under the message.
- **A list of messages is one stop for Tab.** The arrow keys move between them, with the ring round the one you're on, and Tab goes on into its buttons, as in Slack.
- **Return sends** in a box, and Shift-Return is a new line, as in Slack.
- **Escape closes** what floats: the Ask box, a menu, the kittens view, the pairing code. ⌘W closes Settings too, as it does any window.
- **A menu** ends with Settings… and Quit in a group of their own, as every Mac app's does. Its items are in Title Case, with … only where more is asked before it happens.
- **A notification** names who in its title and says what in its body, as Messages and Slack do, and Notification Center groups it with the rest of its thread.
- **Destructive actions** say what they do ("Delete", not "OK") and are never the filled button.
- **A card's buttons** sit at its right with the filled one last, as in a macOS alert. An option that does more, such as Allow for this session, sits apart.
- **Nothing is allowed for you.** An approval has nothing picked to start with, and Return never allows anything.
- **An error that needs a setting changed** says which, and **Open System Settings** goes to that page.
- **A link says where it goes** before it opens.
- **A long answer** in the cat's bubble opens at its start, its last line fading to say there's more.
- **Words you select** are drawn the other way round, so they read whatever they sit on, and look the same with or without the keyboard.
- **On the phone**, an iPhone's ways: a floating tab bar, a chat header that slides away as you drag down and returns as you drag up, a message's reactions in a sheet from the foot, + and an arrow in the box, and Return making a new line. Every row of a conversation is laid out at its real height, with a long message already cut to Show more, before it's placed, so scrolling up never moves the words you're reading. Safari keeps nothing in place for you when a row above you changes height.

## Don't

- Don't use orange, or any warm warning colour but pale yellow.
- Don't tint a surface or wash it in a gradient. Colour is light, and only in the places [Light](#light) names.
- Don't let the glow get loud.
- Don't put a shadow on anything in the page.
- Don't draw a control of your own, or give one a look the sheet doesn't have.
- Don't mix kitten colours with status colours.
- Don't use violet for words. Use lilac.
- Don't put dim words on a control, a hovered row or a selected one.
- Don't make a size, a corner, a space, a shadow, a time or a curve by hand. If none fits, add one here, then to the code, then to the sheet. `OpalRoleTests` says which one to use instead.
- Don't animate anything a key did, anything you're reading, or a list because it was read.
- Don't follow the system's light appearance. This is dark only, and `NSApp.appearance` stays dark.

### The cat's windows

- **The bubble:** a rimlit card (`card` corner, 16 at the sides and 12 above and below, at most 340 wide). Answers use `reply`, notices and status lines use `body`, and commands to approve sit in `smallCode` inside a `control` surface. Long answers fade smoothly over their last line, streaming answers hold room for their buttons from the start, errors carry a rose dot, and approvals and questions separate their action row with a hairline, a warning badge, `outlined` Deny and `filled` Allow (never pre-selected, and Return never confirms).
- **The Ask box:** the one-line composer on `BoxSurface` (420 wide, growing up to five lines, with 32-point round mic and primary Send pinned to the bottom right). Flat at rest even with the insertion point in it, lighting only when it has both keyboard focus and words. Dropped files open above the line as 80×80 picture thumbnails or 160×80 file chips (with a 20-point round `×` when removable), and live dictation turns the mic into a Stop button with a pulsing ring driven by `MotionLoop`.
- **The kittens view:** a `raised` popover in fixed kitten order, with 24-point pixel-sharp cats on no tile (GPU `MotionLoop` frames only while working or needing you, zero wakeups when idle or hidden) and a trailing `OpalDot` for state.
- **The word over the cat (`SayPill`):** a 28-point `raised` capsule in `label` with a mint dot while listening, rising and fading over `Motion`.
- **The region picker hint:** matches `OpalTooltip` (`body` fill, `page` words in `caption`, `control` corner).

## Not there yet

The window is being rebuilt to this page a piece at a time, and each piece looks right on its own. Until its piece lands, a place keeps its own layout on these scales:

- A menu and a pane don't move yet, a list's rows don't come in one by one, and a conversation's newest rows are there when you open it.

A change that finishes one of these takes its line out.

## In code

- `Sources/Shades/UI/Opal.swift`: every colour token, the kitten palette, the rim's stops, and the colour arithmetic (mixing, luminance, contrast).
- `Sources/Shades/UI/OpalScale.swift`: `Opal.Space`, `Opal.Corner`, `Opal.Lift` and `Opal.line`, and the two ways to make a rounded shape.
- `Sources/Shades/UI/TypeRole.swift`: every type role. `TypeRole.body.words(text, color)` makes words, `.line([…])` puts several roles on one line, and `textView.set(.said, color)` sets a box.
- `Sources/Shades/UI/Icon.swift`: the icon sizes, and drawing an SF Symbol in one.
- `Sources/Shades/UI/OpalLight.swift`: the drawing helpers: `surface`, `dashedSurface`, `floating`, `card`, `tile`, `rim` and `rimLine`, `meter`, `field`, `drawFocus` and `rowFocus`.
- `Sources/Shades/UI/MessagesInk.swift`: the colour roles views draw with, such as `paper`, `text`, `soft` and `link`, mapped onto Opal's tokens.
- `Sources/Shades/UI/QuietButton.swift` and `QuietPanel.swift`: `QuietButton` (all five styles and eight sizes), `QuietFocus` (outer 3-point focus band and row ring), and the floating panels.
- `Sources/Shades/UI/SettingsControls.swift`: `SettingsTab`, `QuietSegments`, `QuietSwitch`, `QuietCheckbox`, `OpalField`, `OpalFieldGroup` and `OpalSearchField`.
- `Sources/Shades/UI/OpalBadge.swift`: `OpalBadge`, `OpalCount` and `OpalDot`.
- `Sources/Shades/UI/OpalTooltip.swift`: `OpalTooltipView` and `OpalTooltip` (500 ms first hover, 400 ms instant neighbour window).
- `Sources/Shades/UI/OpalMenu.swift`: `OpalMenu`, `OpalMenuView` (dropdown and context densities, submenus, keyboard navigation), `OpalSelect` and `OpalPopover`. However a menu, a submenu or a popover closes, the keyboard goes back to what had it, with the caret where it was.
- `Sources/Shades/UI/OpalDialog.swift`: `OpalDialogCard` and `OpalDialog`.
- `Sources/Shades/UI/OpalBanner.swift`: `OpalBanner` and `OpalEmptyState`.
- `Sources/Shades/UI/OpalRows.swift`: `OpalSectionLabel`, `OpalFlatRow`, `OpalBoardRow`, `OpalBoard` and `OpalCard`.
- `Sources/Shades/UI/SectionStrip.swift`, `KittensPanel.swift`, `ThreadsPanel.swift`, `WindowBanners.swift`, `ChannelsWindow.swift`: the 56-wide section strip with sliding rim bar and account menu, fixed-order Kittens panel with hanging threads, Pinned + Recents Threads panel, window-level banners, draggable/collapsible sidebar, narrow-window sheet and inset page frame.
- `Sources/Shades/UI/PageShell.swift`, `ShadesChannelView.swift`, `KittenPageView.swift`, `ActivityPageView.swift`, `ChannelHeader.swift`: the centred 736-wide page shell, Shades' dedicated routing page (hero, `"Router"` badge, active-kitten chips, composer and rimlit routing cards), each kitten's page (header, composer, In progress, Recent and inline Backlog), the grouped Activity board (While you were away, Waiting on you, Shipped/Notes, In progress with pulsing status dots, and Ideas slot), and the 48-tall full-page thread header.
- `Sources/Shades/Phone/Page/PageShades.swift`: the mobile featured Shades Home card, scrollable `@kitten` mention chips and tappable Opal rimlit routed-handoff cards.
- `Sources/Shades/UI/DecisionCardView.swift`, `AnswerDialogView.swift`: the max-672 inline decision card (never pre-selected, Return never confirms, 220 ms fold to an expandable summary step line, one for all of a question's parts, with every answer) and the 576 floating answer dialog.
- `Sources/Shades/UI/MessagesShortcuts.swift`: the unified ⌘K/⌘F command menu (576 wide, 12% top, max 76% tall, instant open with zero animation, Places / Kittens / Threads / 250 ms-debounced two-line Messages, wrap-around arrows, Home/End, move-only pointer hover) and keyboard shortcuts.
- `Sources/Shades/UI/InWindowSettingsView.swift`: in-window Settings replacing the sidebar at the same width (`← Back to app`, three groups, 36-tall rows with issue count badges) and `PageShell` flat-row pages with instant-apply controls and read-only Shortcuts drawn from the live registry.
- `Sources/Shades/UI/Motion.swift`: the times and curves, as `Motion.Time`. `Motion.change(layer, .change, .fill(color))` eases a layer's opacity, fill, edge, shape or position from wherever it is, `Motion.fade` does a window, and `Motion.give` is a button's give. `Motion.during(event)` is how a window says a key is the cause, so nothing else has to ask, and Reduce Motion is in here too. `Motion.layout(.sidebar, in: root) { … }` moves views around, such as the sidebar opening or a card folding: it does the work at once, then moves only the views directly under `root` that were showing before and after from where they were. Anything made or first shown inside it is just there at its own size, so a page built as the sidebar moves is laid out once, at its own width. Nothing turns on AppKit's implicit animation, which starts every view made inside it at a zero frame, and `ImplicitAnimationTests` fails any code that does.
- `Sources/Shades/UI/Entrance.swift`: `Motion.show`, `hide` and `remove` with an entrance: `.menu(from:)`, `.dialog`, `.arriving`, `.listed`, `.popping`, `.sheet` or `.appearing`, a plain fade. `Motion.list` brings rows in one after another.
- `Sources/Shades/UI/MotionLoop.swift`: anything that repeats. It runs only while it's wanted, its window can be seen and Reduce Motion is off.
- `Sources/Shades/UI/Shimmer.swift`: the band of light over working words. `Shimmer(on: view).isOn = true`.
- `Sources/Shades/UI/BoxSurface.swift`: the box's surface and its glow. `isLit` and `isDropTarget` are the whole of it.
- `Sources/Shades/UI/ChannelComposer.swift`, `ComposerAttachmentStrip.swift`, `ComposerNoticeView.swift`, `ComposerQueueView.swift`, `QuestionDrawerView.swift`, `LinkBar.swift`: the centred message box, controls row, attachments and refused files, notices, two-step link bar, tucked question drawer, local follow-up queue and in-place dictation button.
- `Sources/Shades/Demo/OpalSections.swift`: the design sheet. A new section is one more `OpalSheet.Section` in `all(jackets:)`.
- `Tests/RepoChecks/OpalRoleTests.swift`: fails on a colour or text size drawn outside Opal's own files: a hex, an `NSColor` of its own, a literal `ofSize:`, or a hex on the phone page outside its roles. What's left is counted file by file, and can only go down.
- `Tests/RepoChecks/OpalScaleTests.swift`: the same for a text style, a corner, a shadow, an icon, a space, a time and a curve picked by hand, and says which token to use instead.
- `Tests/ShadesTests/OpalControlsTests.swift`: hit-test click, keyboard and state tests for every control.
- `Tests/ShadesTests/ActivityAndDecisionsTests.swift`: unchecked-radio, Return-never-confirms, 1–9 newest-card targeting, fold/expand, kitten grouping, narrow action wrapping, non-overlap + hit-test across all `TextSize` values and widths, and downstream hooks.
- `Tests/ShadesTests/CommandMenuAndSettingsTests.swift`: hit-test click and keyboard tests for the unified ⌘K/⌘F command menu and in-window Settings.
- `Tests/ShadesTests/ComposerTests.swift`: hit-test click, keyboard, IME, glow, attachment, question drawer, queue, dictation and link-bar tests for the Mac composer.
- `Tests/ShadesTests/MotionTests.swift`: fails if something reversed jumps, if what you closed still takes a click, if a key animates what it opened, or if a loop runs where nobody can see it.
- `Tests/ShadesTests/TypeRoleTests.swift`: fails if a role's words don't fill its line or sit off its middle, at any text size or in any face.
- `Tests/ShadesTests/SelectionTests.swift`: fails on selected words under 4.5:1 or hard to see on any surface, and on a selection drawn differently without the keyboard.
- `Tests/ShadesTests/DesignTests.swift`: fails on any orange in `Sources/`, on any word role under 4.5:1 on a surface it sits on, on a kitten colour that's too loud, too pale, too close to another or to a status, and on a token that drifts from Opal's value.

`swift run shades --demo --no-script --commands .agents/skills/verify-shades/journeys/opal.txt` draws the design sheet to `.verify/shades/opal/`. `journeys/motion.txt` films each motion as a strip of frames with their times.
