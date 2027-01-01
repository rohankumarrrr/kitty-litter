# Settings

Every setting lives in-window inside The Kitty Litter, replacing the sidebar at the same width with `← Back to app` at the top and three sidebar groups (**You**: General, Notifications, Appearance, Shortcuts; **Every kitten**: Models, Approvals & Privacy, Phone, Health; **The Kitty Litter**: Setup, About). It opens from Settings... in the cat's menu, under the menu bar icon, or from Settings at the foot of The Kitty Litter's sidebar or ⌘, inside the window. A change takes as you make it, with nothing to save, and never activates the app.

## Sub-features

- `settings-pages` switches between the ten sections from the Settings sidebar (`← Back to app`, Esc, or the sidebar button in narrow mode returns to the app).
- `settings-now` takes a change at once: an Opal menu, a segmented control, or a switch when you pick or flip it, and a typed box when you press Return or leave the field.
- `settings-same-switch` is Do Not Disturb and each channel's notifications going through the same switch and the same menu as the menu bar and a channel's header. A change made there while Settings is open shows in it, and a change made in Settings never sets them back.
- `settings-text-size` draws everything The Kitty Litter says at Small, Default, Large or Larger: messages, who said them and when, Activity's cards, Threads, search, the link bar and the box you type in. Who, when and how many grow half as fast as what's said. The sidebar, buttons, files and the ⌘/ list keep their size, and numbers that change keep every digit one width. `testWhoSaidItWhenAndWhatsOverItGrowWithTheTextSize` and `testNumbersThatChangeHoldStillInEveryFace` in `ChannelRowsTests` check both.
- `settings-font` draws The Kitty Litter's words in Avenir Next by default, or in SF Pro, New York, SF Pro Rounded, SF Mono or any family on the Mac, from a menu with each drawn in itself. A family written into the file by hand that isn't on the Mac draws in the default face, and shows greyed in the menu.
- `settings-open` sends the bubble's Open, a click on a notification and a click on a kitten to The Kitty Litter wherever it has the thread, or always to T3.
- `settings-look` draws every section in `PageShell` flat rows with hairlines between rows: switches in Opal violet, segmented controls for close choices (Text size, Open threads in, Replies while it works), quiet pop-up buttons with chevrons for Opal dropdown menus, and Opal text fields for models, extra words, and private apps.

## How to get to it (user POV)

- Click the menu bar item, or right-click the cat, and choose Settings....
- Or press Settings at the bottom of The Kitty Litter's sidebar, or ⌘, while the window has the keyboard.
- Pick a section from the sidebar. Press `← Back to app` or Esc to leave Settings.

## Driving it with the demo

Preconditions:

- A fresh demo. Demo mode doesn't save settings, and prints `[demo] settings aren't saved in demo mode` for each change instead.

`settings [section]` opens Settings (or switches to a section by name/slug, including legacy aliases `agents` -> Models, `voice` -> General, `messages` -> Appearance; `settings back` or `settings close` closes it). `setting <row> [choice]` changes the control on the open section, found by its identifier or label: it picks from an Opal menu or segmented control, types into a box and submits, or flips a switch or presses a button, then prints the open section's controls.

- **Models.** `settings models` (or `settings agents`), then `draw`. `channels.png` shows Front door, Frontier, and Summaries models and modes. `setting Front door mode Accept edits` updates the mode and prints `Front door mode: Accept edits`.
- **General.** `settings general` shows Open threads in, Replies while it works, Hold to talk, Hold to dictate, and Extra words.
- **Notifications.** `settings notifications` shows Do Not Disturb, When a session finishes, and each kitten's notification level under Kittens. `notifications steve mute` updates Steve Pawsniak to Muted.
- **Appearance.** `settings appearance` shows Font and Text size (`fonts` and `font New York` drive the font menu in demo mode).
- **Phone.** `settings phone` toggles the phone switch and exposes `Pair…`.
- **Approvals & Privacy.** `settings privacy` shows Lockdown and Private apps (`setting Private apps com.example.vault, com.example.diary`).
- **Health, Setup, About & Shortcuts.** `settings health`, `settings setup`, `settings about`, `settings shortcuts` show live permission states, settings folder / CLI server note, version/design, and the live shortcut registry.

## Gotchas

- `font` and `notifications` stand in for picking from the dynamically populated Font and channel Notifications menus, and Settings shows the result.
- `front` must stay whatever was in front before the run.
