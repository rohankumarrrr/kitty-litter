---
name: verify-phone-stream
description: Check every order in which the phone page's stream, what you type and send from it, going between kittens, and the Mac letting go can happen, by running the page's own script in JavaScriptCore against a stand-in Mac inside swift test, so nothing you send is lost silently, sent twice or sent to another kitten, and the page always gets a live stream back. Use for any change to PhonePage.script's listen, request, act, revive, go, show, drafts or the box's send, to PhoneLink's watch, perform or letting go, or to PhoneStream's pings.
---

# Verify the phone stream

## What it proves

What you send from your phone reaches the Mac exactly once if the network is fine from when you press send. If the network fails after you press it, your words either reach the Mac once or stay in your box. The page never says something changed when nothing had. However the connection dies, once the network is fine again the page ends up on one live stream with no error showing.

Every word you type is with the kitten you typed it to or in that kitten's box, once, however you move between them, whatever fails, and however often the phone throws the page away.

The harm it guards against: words you sent that silently never arrive, arrive twice, or bring up "That's changed since" however often you try, as before #109, a page stuck on what it last showed after the lock screen, as before #108, and words half typed for one kitten going to the next, as before each place had a draft.

## How

`Tests/ShadesTests/PhoneStreamModelTests.swift` loads the real `PhonePage.script` into `PhoneScript` (`Tests/ShadesTests/PhoneScript.swift`), a JavaScriptCore page with a stand-in browser, on a thread's page that's open and live. `walkEveryOrder` in `Tests/ShadesTests/PhoneModel.swift` then tries every order of these events, five deep, replaying each order from a fresh page and skipping orders that end where another already did. There are two walks, since trying both sets at once takes about three minutes. The first is the stream:

| Event | What it stands for in the code |
|---|---|
| you send "Ship it" | Typing in `#words` and pressing the arrow, `$('box').onsubmit`, then `act` and `request` |
| the Mac answers the page's /hello, /events, seen or send | Each waiting request, in any order. The stand-in follows `PhoneLink.respond`: `watch` closes the page's older streams and holds Messages, `perform` says 503 while nothing holds it and takes the rest through the real `PhoneAsk.action` |
| the connection under the page's stream goes dead | An iPhone after the lock screen, another app or a new network: the page hears nothing more on it, and the Mac doesn't know yet. At most twice |
| the Mac notices the dead connection and closes its end | `PhoneStream.close` after a failed write, then `onClose` |
| 20 seconds pass with no stream, and the Mac lets go | `letting` in `PhoneLink.watch` after `phoneGrace`, then `forget`. The page's clock moves the 20 seconds with it |
| something changes and the Mac sends it | `PhoneLink.publish` sending a view on each live stream. At most once more |
| N seconds pass | The page's next timer fires: the 5-second quiet check, the 3-second check after a send, the 10-second wait after a 503, or a retry. Each live stream pings first, as `PhoneStream` does every 10 seconds. At most three times |
| you leave the page and come back | `visibilitychange`, which marks the thread seen and revives a stream quiet for 15 seconds |

The second is drafts, between one kitten's thread and another's channel, six deep:

| Event | What it stands for in the code |
|---|---|
| you send, and send again | Typing that place's words in `#words`, if you haven't yet, and pressing the arrow. The second can come while the first is on its way. The stream's walk sends once |
| you type and don't send | Typing other words in the box that's showing, which can be empty, half written or holding words on their way. Once in each place |
| you go to the other place | `go`, by the phone's own back. It can come before the last page has. The box goes with the page, so nothing's typed until the next one is there. At most twice |
| the Mac answers the page's first or second waiting request | As above |
| the page's oldest request doesn't get through | `post` giving nothing back, so a send fails. Once |
| the phone throws the page away and loads it again | A new page with the same storage, the old one's requests gone with it. Once |

The Mac answers time passing only once every request is answered, so it's never slower than the page's own timers.

After every event it checks that the Mac got each thing you typed at most once and at the place you typed it in, that no box shows what you typed in another, that the page doesn't say "That's changed since", that the page reads at most one stream, and that the page threw nothing. Then it lets the network be fine for 60 seconds: the Mac notices every dead connection, answers every request, and pings every live stream. After that, what you sent is on the Mac once and out of your box, unless the network went wrong after you pressed send and your words are still in the box. The page is on one live stream, with nothing in its banner, or only a failed send's. Then it goes to each place you typed in, and everything you typed there is either with that kitten or in the box, and never both.

Swift and `swift test` were chosen over TLA+ because the question is whether the page's real script mishandles some order of a few events. This runs that script, needs no browser or Java, and runs in CI with everything else.

## Run it

```bash
swift test --filter PhoneStreamModelTests
```

Run `swift` on its own, with no pipe and no `cd`. It takes about 30 seconds and passes with `Executed 5 tests, with 0 failures`. The stream's walk sees about 800 states and the drafts' about 1,600.

## Proving it can fail

| Broken on purpose | What failed |
|---|---|
| `PhonePage.swift` from before #108 (`git show 1afe65e4^:Sources/Shades/Phone/PhonePage.swift`), with no quiet check | "1. the connection under the page's stream goes dead … Then, with the network fine from here on: the page isn't listening on a live stream" |
| `PhonePage.swift` from before #109 (`git show 1afe65e4:…`), which gives up on a 503 | "1. the connection … goes dead 2. the Mac notices … 3. 20 seconds pass … and the Mac lets go 4. you send … Then …: the Mac never got "Ship it.", though the network was fine from when you pressed send" |
| The same page, with the stand-in Mac saying 409 for nobody looking, as `PhoneLink.perform` did before #109 | "1. you send … 2–4. the connection dies, the Mac notices and lets go. Then: the page says it changed, though nothing had" |
| `go` and `show` without `fill()`, which is the one box for every place from before drafts | "1. you send "Ship it." from Steve's thread 2. you go to Pepper's channel. Then: Pepper's channel's box has "Ship it.", which you typed in Steve's thread", and `testWordsHalfTypedForOneKittenNeverGoToTheNext` says they went to `c:%2Fk%2Fpepper` |
| `go` alone without `fill()`, so the words change only once the next page is here | The same two steps, since Send would take them to the next place until then |
| `onsubmit` and `sendable` without `going` | "1. you send "Ship it." 2. you send "Ship it." Then, with the network fine from here on: the Mac got "Ship it." 2 times". A page from before drafts did that too, once a letter typed or an update from the Mac had lit Send again |
| A send that worked emptying the box, whatever's in it by then | "1. you send "Ship it." 2. you type "Not the last page." … and don't send it. Then …: "Not the last page." is neither with the kitten nor in Steve's thread's box" |
| `show` without `moveStarted`, so words for a new thread the Mac never hears about stay in its box | "1. you go to Pepper's channel 2. the Mac answers … 3. you send "How much is left?" 4. you type "And the rent?" … 5. the Mac answers the page's send 6. you go to Pepper's channel. Then …: "And the rent?" is neither with the kitten nor in Pepper's channel's box" |
| The draft dropped as you press send, rather than once the Mac has it | "1. you send "Ship it." 2. the phone throws the page away and loads it again. Then …: "Ship it." is neither with the kitten nor in Steve's thread's box" |

To repeat one with an old `PhonePage.swift`, copy it over the current one. Those hold the whole page, so the parts in `Sources/Shades/Phone/Page` go unused. For the rest, change `PagePlaces.swift` or `PageBox.swift` as it says. Run the command, then restore what you changed with `git checkout Sources/Shades/Phone`.

Removing `if (began < sent) listen();` from `request` breaks nothing here. With the Mac's 20 seconds of grace and the page's 10-second wait, the 25-second quiet check always starts a stream in time, so that line only makes a send go sooner.

## Reading a failure

A failure prints the shortest order that breaks it, as numbered steps in the words above, then what was wrong. Step through it with `PhoneScript` in a test of your own, which can stop after any step and read the page with `phone.read`. If the code does what `docs/kittens.md` says under the phone's stream and the model disagrees, that's a modeling error, so fix the stand-in Mac and say why in the pull request. Otherwise it's a bug, so fix the code and don't weaken the check.

## What it leaves out

- **Layout and taps.** `PhoneScript` has no CSS or layout. `PressPhoneTests` runs the page in WebKit for those.
- **A send the Mac got and the page never heard about.** If the phone throws the page away, or the answer is lost, after the Mac has the words, they're in the conversation and still in the box. Keeping them is the choice, since the other way loses words that never arrived. The walk's requests either reach the Mac and are heard, or do neither.
- **A new thread starting.** The stand-in Mac never starts one, so the walk only covers the words going back to the kitten's box, as they do when The Kitty Litter restarts on the Mac. The rest is `PhonePageTests`: `testWordsTypedWhileANewThreadStartsAreInTheThreadItBecomes`, `testWordsFromWhileAThreadStartedJoinWhatsInItsBoxAndNeverTakeItsPlace` and `testWhatYouGoOnTypingAfterSendComesAlongToTheNewThread`. A report that's gone is `testWordsForAReportThatsDealtWithMeanwhileAreInItsThreadsBox`.
- **A second tab, and changing words that are on their way.** `testTwoTabsOnAThreadShareItsDraftSoNeitherSendsItAgainOrWritesOverIt`, which copies storage by hand as a browser would share it, `testClearingTheBoxWhileAMessageGoesLeavesWhatYouTypeInsteadWhole`, and `PressPhoneTests.testPastingOverAMessageThatsOnItsWayLeavesWhatYouPastedWhole`.
- **Pairing.** The stand-in Mac admits the phone's key. What happens when it doesn't is pairing's to check.
- **A slow Mac.** Time only passes while nothing waits on the Mac, so a request the Mac takes more than the page's timers to answer isn't tried. The 10-second wait after a 503 running out is left out with it.
- **The real `PhoneLink`.** The stand-in follows its rules, as the table says, but the real one needs a socket. `PhoneServerTests` checks its 503, its grace and its closing a page's older streams over loopback.
- **Bounds.** Two sends, two dead connections, one more update, three waits, one trip away, five events deep from a live page, which holds the longest bug it replays. For drafts, two sends, one thing typed and not sent in each place, two trips, one failure and one reload, six deep.

## Sync

**Sync commit:** the commit that adds this skill. `git log -1 --format=%h -- .agents/skills/verify-phone-stream` finds it, and `git diff <that> -- Sources/Shades/Phone/Page Sources/Shades/Phone/PhonePage.swift Sources/Shades/Phone/PhoneLink.swift Sources/Shades/Phone/PhoneServer.swift Sources/Shades/App/AppController.swift` shows what has changed since. Move it forward only after reading those changes and confirming the events above still describe them.
