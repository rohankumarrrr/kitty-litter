# Inbox

A kitten with `inbox: true` keeps its reports in one place instead of a bubble each. One bubble says whose and what about, such as "Clawde needs a decision on “Fix login”.", and the reports wait in The Kitty Litter in Activity, each with Reply or Ask, Open in T3 and Done.

## Sub-features

- `inbox-arrive` sorts a finished run's report into a row, and the bubble counts it.
- `inbox-earlier` marks what a thread said before its newest report **Earlier:**, on the same row or an older one.
- `inbox-open` shows the rows in The Kitty Litter's Activity under Waiting on you, Shipped and Also.
- `inbox-reply` opens that row's thread beside its channel, and sends your own words there, marking that row and no other.
- `inbox-done` takes a row away without telling any agent.
- `inbox-asks` files what a kitten without an inbox needs you to do, and leaves the rest of its report to the bubble.
- `inbox-scheduled` opens a report from a run a schedule started with the kitten's words in it, and takes your reply.
- `inbox-change` shows a settings change a kitten asked for as a card with Shades' look at it, and Allow, Deny and Ignore.
- `inbox-unreadable` sends a block The Kitty Litter can't read back to its thread with no card, and shows a Deny-only card naming its kind when the block written in answer can't be read either.
- `inbox-stale` takes away an approval or a request card with Ignore, replaces a card when the same thread asks again for the same place, stops offering Allow on a card whose file changed, and lets the thread that asked withdraw it.
- `inbox-ask` shows what a kitten asks your yes for, in the form or read from a decision in plain words, and sends only The Kitty Litter's note on Allow or Deny.
- `inbox-needs-mac` starts a kitten again on this Mac, in your words, when its thread on the server says it needs the Mac.
- `inbox-yours` files what a thread of your own needs you to decide, named for the thread, and takes your reply.
- `inbox-waiting` reads a run whose turn ended while it watches its pull request, and only calls it done once the watch is over.

## How to get to it (user POV)

- Click the inbox bubble's Open, press ⌃⌘B, or choose The Kitty Litter from the cat's menu.
- Press a row's buttons.

## Driving it with the demo

Preconditions:

- A fresh demo, where the inbox is empty and Clawde is the kitten with an inbox.

Journey: `journeys/inbox.txt`.

- **Arrive.** `report decision`, then `wait 7`. `[demo] started demo-1 ... Below is the final report` is the sorting. `bubble.png` in `0-bubble` says "The Kitty Litter" over "Clawde needs a decision on “Fix login”.", with Open drawn as a button, the same as Open after a hand-off.
- **Open.** `inbox`, then `wait 1`. `channels.png` in `1-open` shows The Kitty Litter at Activity, with "Ship the login fix?" from "Clawde · Fix login", and Reply, Done and Open in T3.
- **Reply.** `inbox reply`, then `wait 1`. `channels.png` in `2-reply` shows the "Fix login" thread in the pane beside #clawde, with Open in T3 and ✕ at the top and "Replies in Fix login" over the box.
- **Send.** `send Go ahead`, then `wait 2`. `[demo] forwarded to demo-login with 0 attachments, to steer: Go ahead / --- / Passed on` shows only your words went to that thread. `channels.png` in `3-sent` shows "Go ahead" as your bubble in the pane, and Activity has no count left.
- **Done.** `channel activity`, `inbox done`, then `wait 1`. `channels.png` in `4-done` shows Activity with the row gone.
- **Scheduled.** `report scheduled`, `wait 7`, `inbox reply`, then `wait 1`. A schedule starts "Clawde: Morning check" and it files a decision. `channels.png` in `5-scheduled` shows #clawde with the "Morning check" thread in the pane beside it, Clawde's report, "Two packages have updates...", as its parent without the schedule's prompt, and "Replies in Morning check" over the box. Nobody else is in it.
- **Reply to it.** `send Go ahead`, then `wait 2`. `[demo] forwarded to demo-morning with 0 attachments, to steer: Go ahead` shows only your words went to that thread. `channels.png` in `6-scheduled-sent` shows "Go ahead" under the report in the pane.

Journey: `journeys/inbox-earlier.txt`.

- **Shipped.** `report shipped`, `wait 7`, `inbox`, then `wait 1`. `channels.png` in `0-shipped` shows "The new icon is live and healthy." under Shipped, with nothing before it.
- **A later note.** `report shipped-note`, then `wait 7`. `1-note` shows "Earlier: The new icon is live and healthy." with "The new icon was too dark, so the old one is back until Monday." under it.
- **A later shipped line.** `report shipped-again`, then `wait 7`. `2-again` shows "A lighter new icon is live." as a row of its own, and both lines of the older row start "Earlier:".

Journey: `journeys/inbox-asks.txt`.

- **Asks.** `report asks`, then `wait 7`. Pepper, who has no inbox, finishes "Tidy the budget" with a report that asks you to sign in again. `[demo] started ... Below is the final report` is the sorting, with no summary after it. The output has one `[demo] notified:` line for Pepper needing you, and none saying it finished. `bubble.png` in `0-bubble` shows "Pepper: Tidy the budget" over the demo's report, "Moved the pricing page...", as it was written, since it's short.
- **Open.** `inbox`, then `wait 1`. `channels.png` in `1-open` shows Activity with "Sign in to the bank again, since it logged me out." from "Pepper · Tidy the budget" under Waiting on you, and nothing under Shipped.

Journey: `journeys/inbox-change.txt`.

- **Asks.** `report change`, then `wait 8`. Clawde finishes "Fix the install" with two `shades-request` blocks. The output has the sorting, then two `[demo] started ... A kitten, one of the user's AI agents, asked for a change` lines, one look at each request, then two `[demo] notified: Clawde needs a decision` lines. The demo's home folder is a throwaway one in the temporary folder, made fresh each run, so nothing real is changed.
- **Cards.** `inbox`, then `wait 1`. `channels.png` in `0-cards` shows Activity with a count of 2. The first card, "Clawde · Fix the install", starts with **This widens what agents can do.** and two lines adding device tools to `permissions.allow`, then "Makes `~/.t3/worktrees/app/t3-demo/.claude/settings.local.json`:" over the new file with `+` on each line, "Clawde's reason: ...", "I looked into it. ..." in the reply's place, and Deny, Allow and Open in T3. Under it, the second card says "This widens what agents can do." and that it adds `Bash(swift build)` to `permissions.allow`, since Claude Code can't read the file while it has the comma, over a `-` and a `+` line for the comma.
- **Allow.** `card Allow`, then `wait 2`. It presses the first card's Allow. The output has `[demo] took back 1 notification` and `[demo] forwarded to demo-settings with 0 attachments, to queue: --- / The Kitty Litter wrote this, not the user`. `channels.png` in `1-allowed` shows only the comma's card left, with a count of 1, and the new file is in the demo's home folder.
- **Deny.** `card Deny`, then `wait 2`. The output has another forward to queue, saying they pressed Deny, and `channels.png` in `2-denied` shows no card left under Waiting on you. The comma is still in the demo's `shades/.claude/settings.json`.

Journey: `journeys/inbox-unreadable.txt`.

- **Sent back.** `report unreadable`, `wait 8`, `inbox`, then `wait 1`. Clawde finishes "Plan the release" with a `choose` block whose first option's `does` is too long. The output has `[demo] delivered to demo-release: --- / The Kitty Litter wrote this, not the user` and no `[demo] notified:` line, and `channels.png` in `0-sent-back` says "Nothing needs you."
- **Again.** `report unreadable`, then `wait 8`. The block Clawde writes in answer can't be read either, so the output has `[demo] notified: Clawde needs a decision` and no second `delivered` line. `1-card` shows **Unreadable choice** under Waiting on you, saying "The Kitty Litter can't read this choice." with the option's length and limit, and only Deny.
- **Deny.** `card Deny`, then `wait 2`. The output has `[demo] took back 1 notification` and a forward to demo-release saying they pressed Deny on its `choose` block.

Journey: `journeys/inbox-stale.txt`.

- **An approval.** `approval command npm test`, `wait 4`, `inbox`, then `wait 1`. `channels.png` in `0-approval` shows Steve's `npm test` card with "Ignore leaves it waiting in T3." under it, and Deny, Allow, Allow for this session, Ignore and View thread.
- **Ignore it.** `card Ignore`, then `wait 1`. The output has `[demo] took back 1 notification` and no `[demo] accept:` or `[demo] decline:` line, since T3 is told nothing, and `1-approval-ignored` has no approval card.
- **Ignore a request.** `report change`, `wait 8`, `card Ignore`, then `wait 2`. `2-cards` shows both of Clawde's cards with Deny, Allow, Ignore and Open in T3. The output has `[demo] took back 1 notification` and no forward, and `3-ignored` shows only the comma's card.
- **Asked again.** `report again`, then `wait 10`. Clawde asks for the comma again, and to add `Bash(swift test)` at another place in the same file. `4-again` shows a count of 2, not 3: the new comma card took the old one's place, under the card adding `Bash(swift test)`.
- **Stale.** `card Allow`, then `wait 2`. It allows the `Bash(swift test)` card, and the output has a forward to queue saying they pressed Allow. `5-stale` shows the comma's card saying **This can't be done as asked.** The file changed after it asked, with only Deny, Ignore and Open in T3.
- **Withdrawn.** `report withdraw`, then `wait 8`. Clawde's next report has `{"withdraw": "~/shades/.claude/settings.json"}`. The output has the sorting and `[demo] took back 1 notification`, and no forward, and `6-withdrawn` says "Nothing needs you."

Journey: `journeys/inbox-ask.txt`.

- **Asks.** `report ask`, `wait 8`, `report plain`, then `wait 8`. "Clawde: Invite the tester" finishes with a `shades-request` block holding an `ask`, and "Steve Pawsniak: Tidy the docs" with a decision in plain words. Clawde's plain words never get an Allow, since he's kept off the screen. The output has a look at the ask, `A kitten, one of the user's AI agents, asked for the user's yes`, and a reading of the decision, `A kitten, one of the user's AI agents, finished some work and needs something`, and a `[demo] notified:` line for each.
- **Cards.** `inbox`, then `wait 1`. `channels.png` in `0-cards` shows "Steve Pawsniak · Tidy the docs" starting "**If you allow it, Steve Pawsniak will:** Merge pull request #12 in the site's repo, which tidies the docs.", then "Its report said:" and the decision in quotes, "I looked into it. ..." in the reply's place, and Deny, Allow, Reply and Open in T3. Under it, "Clawde · Invite the tester" starts "**If you allow it, Clawde will:** Email the invite to tester@example.com.", then its reason in quotes and Shades' look, with Deny, Allow and Open in T3.
- **Allow.** `card Allow`, then `wait 2`. It presses the first card's Allow. The output has `[demo] forwarded to demo-docs with 0 attachments, to queue: --- / The Kitty Litter wrote this, not the user`, and `1-allowed` shows only the invite's card left.
- **Deny.** `card Deny`, then `wait 2`. The output has a forward to `demo-invite`, and `2-denied` shows "Nothing needs you."

Journey: `journeys/needs-mac.txt`.

- **Not yours.** `report mac`, then `wait 8`. "Steve Pawsniak: Draft the notes", a thread on the server nobody here wrote to, ends with a `shades-request` block that `needs` the Mac. The only thing started is the reading of its report.
- **Yours.** Open that thread, `send Put the notes in my notes app`, then `report mac` again. The output has one `[demo] started ... Put the notes in my notes app / --- / Shades, the user's desktop cat`, with 0 attachments and no second reading of the report. `bubble.png` in `0-came-here` says "Steve Pawsniak needs this Mac for that, so it's carrying on here."
- **Once.** `report mac` a third time, with nothing new from you, starts nothing but the reading of its report.

Journey: `journeys/inbox-yours.txt`.

- **Asks.** `report yours`, then `wait 8`. "Compare pixel fonts", which no kitten owns and you wrote in, finishes. The output has one `[demo] started ... Below is the final report`, which is the sorting, and `[demo] notified: An agent needs a decision`. `channels.png` in `0-activity` shows "Compare pixel fonts" under Waiting on you, with Reply, Done and Open in T3, and nothing under Shipped or Also.
- **Reply.** `card Open in T3` prints `[demo] would open demo-research in T3`. `card Reply`, then `wait 2`. `1-reply` shows the same card beside Shades, over a box that says "Replies in Compare pixel fonts".
- **Send.** `send The round one`, then `wait 4`. The output has one `[demo] forwarded to demo-research`, and `2-sent` shows "The round one", sent, with no count on Activity.
- **Done.** `channel activity`, then `card Done`. `3-answered` shows the row with "Sent" under it, and `4-done` shows it gone.

Journey: `journeys/inbox-waiting.txt`.

- **Waiting.** `notify-finished on`, `report asks waiting`, then `wait 7`. Pepper's turn ends on "Tidy the budget" while it watches its pull request. The output has the sorting and `[demo] notified: Pepper needs a decision`, and no line saying it finished. `0-waiting` draws only the cat, since no bubble is up.
- **Still working.** `kittens`, then `wait 1`. `kittens.png` in `1-kittens` shows Pepper as Working.
- **Done.** `finish demo-budget`, then `wait 7`, which is the watch ending in the same run. The output has `[demo] notified: Pepper finished` and no second sorting, and `bubble.png` in `2-done` shows "Pepper: Tidy the budget" over "Moved the pricing page...".
- **Filed while waiting.** `report ask waiting`, `wait 9`, `inbox`, then `wait 3`. Clawde's turn ends on "Invite the tester" the same way. The output has a look at its ask and `[demo] notified: Clawde needs a decision`, and no line saying it finished. `channels.png` in `3-activity` shows its card with Deny and Allow under Waiting on you, beside Pepper's "Sign in to the bank again..." decision.

## Gotchas

- A finished run is read 5 seconds after it ends (`reportDelay`), and the demo takes 0.8 seconds more to read it. Draw any sooner and Activity still says nothing needs you.
- `report` also takes `shipped`, `note`, `long`, `scheduled` and `asks`, and any of them followed by `waiting` ends the turn while it watches its pull request. `finish` on that thread then ends the watch.
- `inbox reply` gives The Kitty Litter's box the run's keyboard without bringing the app to the front, the same as pressing Reply, so `channels ... key=true` shows until something else takes it. `active=false` and `front` still say your own app has your keyboard.
- The demo has no words for "Fix login", so its thread says its messages are in T3.
