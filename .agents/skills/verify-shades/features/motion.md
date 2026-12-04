# Motion

How things move, with the times and curves in `docs/design.md`. The box lights while you type in it: its edge goes violet, a soft band goes round it, violet light falls under it and the rim's colours lie along its foot. A message fades in and rises as it arrives, and the one you send keeps rising while "Sending…" turns into the real thing. A band of light crosses the words of anything that's working. The shortcuts fade in when you press the button for them, and are just there when you press ⌘/. A button gives a little while you hold it, unless it opens a menu.

## Sub-features

- `motion-box` lights the box only while it has the keyboard and something in it.
- `motion-arrive` brings a new message in once, whoever sent it and whatever you pressed.
- `motion-working` crosses "Thinking" and a thread's working line with light, never under 55%, and stops while the window is covered.
- `motion-keys` has what a key opened there in one frame.
- `motion-turn` turns round partway, from wherever it had got to.
- `motion-reduced` drops every move and loop under Reduce Motion, and keeps the fades.

## How to get to it (user POV)

- Click into a thread's box and type, then send it.
- Press ⌘/ Shortcuts at the foot of the sidebar, then Escape, then ⌘/ on the keyboard.
- Ask the cat something and watch "Thinking".

## Driving it with the demo

Journey: `journeys/motion.txt`, about 35 seconds. `film` writes one strip for each, in `.verify/shades/motion/`, with the time under each frame.

- **The box.** `box-lights.png` starts flat and is lit by about 150 ms. `draft` puts the words in.
- **A message.** `message-arrives.png` shows what you sent fading in and rising 8, done by about 200 ms, with no jump when "Sending…" goes.
- **Working.** `working.png` and `thinking.png` show the band in a different place in each frame, over 2.4 seconds, on a busy demo thread whose reply hasn't come and in the bubble.
- **The shortcuts.** `shortcuts-by-mouse.png` fades in over 150 ms. In `shortcuts-by-key.png` no frame is partway: it isn't there, then it is.
- Run it again with `--reduce-motion` after `swift run shades --demo`. The fades stay, nothing rises, and the words under "Thinking" hold still.
- **What it costs.** `journeys/perf-idle.txt`, in a release build, times the window with a thread working in it and fails past 0.5% CPU.

## Gotchas

- `film` draws the layers as they are on their way, on the app's own main thread, so its frames are 10 to 40 ms apart and it can't time a frame. `perf` does that.
- A run is out of sight, so its windows are never covered. `MotionTests` holds loops stopping.
