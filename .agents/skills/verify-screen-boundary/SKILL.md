---
name: verify-screen-boundary
description: Check that nothing from the person's screen can reach the thread of a Shades kitten with `seesScreen false`, by running the real routing code over every route and kitten setting inside `swift test`. Use for any change to routing, prompts, The Kitty Litter, the inbox, summaries, kittens, the router's folder (`RouterBlock`), or anything else that decides what The Kitty Litter sends to T3 and where.
---

# Verify the screen boundary

**The promise.** Nothing that came from the person's screen reaches the thread of a kitten with `seesScreen: false`, or a thread whose mode doesn't take it.

**The harm.** That kitten is the one that can change the rules every kitten works by, so a page on the screen could steer it.

## Run it

```bash
swift test --filter ScreenBoundaryTests
```

It takes about 10 seconds. Run `swift` on its own, with no pipe and no `cd`, since only that form is let out of this repo's sandbox. A pass prints `Executed 7 tests, with 0 failures`. The known findings below show as `XCTExpectFailure: matcher accepted` lines, and that's a pass.

## Does a change touch it?

Rerun it for a change to any of these, and to anything new that calls `backend.start`, `backend.followUp`, `backend.forward` or `backend.answer`:

| Covered | Where |
|---|---|
| Passing your words to a kitten or a session | `give`, `forward` and `traceIsClear` in `Sources/Shades/App/AppController+Routing.swift` |
| Ask, its router turn and hand-off | `runQuickTurn`, `finish`, `handOff` and `startFrontier` in `AppController+Ask.swift`, and `sendFix` in `AppController+Fix.swift` |
| Which machine a new thread starts on, and what the server's side may be handed | `serverPlace(for:words:correction:)` and `give` in `AppController+Routing.swift`, `startFrontier`'s `place` in `AppController+Ask.swift`, and `ServerPrompt` and `ServerBackend` in `Sources/ShadesCore/Agent.swift` |
| What a thread on the server may bring back to this Mac, which is never your screen or its own words | `comingHere` and `bringHere` in `AppController+NeedsMac.swift`, `Prompts.broughtHere`, and `Sources/ShadesCore/SentToServer.swift`, covered by `NeedsMacTests` |
| Which model a new thread starts on when Claude is out on its usage limit | `frontierModel(waitsForClaude:)` in `AppController+Fallback.swift`, and `routerProjectID(for:)` in `AppController+Routing.swift` |
| Whether work Claude's limit stopped may leave Claude | `carryOn` in `AppController+Fallback.swift`, and `withClaudeOut(_:)`, `kittens(behind:)` and `trace` in `AppController+Routing.swift` |
| What may follow a thread that lives on the server | `toTheServer` and `deliver` in `Sources/Shades/App/BothMachines.swift`, and `AgentThread.takesScreen` in `Sources/ShadesCore/Agent.swift`, which `forward` and `takesFiles` ask |
| Which model a new thread starts on when Claude is out on its usage limit | `frontierModel(keptOffScreen:)` in `AppController+Fallback.swift`, and `routerProjectID(for:)` in `AppController+Routing.swift` |
| Dropping onto the cat | `dropped` and `beginAsk(dropped:)` in `AppController+Ask.swift`, and `droppedNames` and `isDropped` in `Sources/ShadesCore/Context.swift` |
| The Kitty Litter, Shades' box, replies also sent to a channel, and files attached there, one or several, from the Mac or a phone | `send`, `route` and `answer` in `AppController+Channels.swift`, `Drop.snapshot(of:)` in `Sources/ShadesContext/Drop.swift`, and `files` in `PhoneAsk.swift` |
| Inbox replies, summaries, sorting and what a launcher did with a question | `reply` and `readOff` in `AppController+Inbox.swift`, `isInHand` in `AppController+PassedUp.swift`, `words(for:)`, `summaryPrompt` and `summarize` in `AppController+Reports.swift` |
| A kitten's report going to the thread it worked for, its launcher or whoever wrote to it | `audience(of:)`, `launcher(of:)` and `tell` in `AppController+Reports.swift`, `isClearOfScreenlessKittens(threadID:)` in `AppController+Routing.swift`, `Prompts.launchedReport`, and `deliver` in `Sources/ShadesT3/T3Backend.swift` |
| Who a thread belongs to | `KittenBoard.belongs` in `Sources/Shades/App/KittenBoard.swift`, and `Kitten.workspace` in `Sources/ShadesCore/Kitten.swift` |
| What the prompts carry | `forKitten`, `forwarded` and `passedOn` (`screenLeftOut`) in `Sources/ShadesCore/Prompts.swift` |
| The router's tools | `RouterBlock.allowed`, `denied` and `settings` in `Sources/ShadesCore/RouterBlock.swift` |
| Where a thread with no project starts, and its first title | `projectID(for:)` and `title(for:)` in `Sources/ShadesT3/T3Backend.swift` |

**Sync commit:** `405ef0c`. The check was last confirmed to describe the covered code at that commit. `git diff --stat 405ef0c -- Sources/Shades/App/AppController+Routing.swift Sources/Shades/App/AppController+Ask.swift Sources/Shades/App/AppController+Fix.swift Sources/Shades/App/AppController+Channels.swift Sources/Shades/App/AppController+Inbox.swift Sources/Shades/App/AppController+Reports.swift Sources/Shades/App/KittenBoard.swift Sources/ShadesCore/Kitten.swift Sources/ShadesCore/Prompts.swift Sources/ShadesCore/RouterBlock.swift Sources/ShadesT3/T3Backend.swift` shows what has changed since. Move the commit forward only after reading those changes and confirming the routes and cast below still describe them.

## How it works

`Tests/ShadesTests/ScreenBoundaryTests.swift` builds the real `AppController` with the fakes in `Tests/ShadesTests/Fakes.swift`. Every part of the fake screen (app, window, URL, selected text, page text and picture), of the fake dropped file, and the names of the two fake pictures attached together in The Kitty Litter, carries the word `5ad1`, and the JPEG made from each of those pictures counts as the screen too, since its bytes can't carry the word, and so does the agent text that could quote it: reports, inbox rows and the router's own words. After each run it reads everything sent to the fake T3, and works out where each prompt went from the project or thread it was sent to.

- **New threads** (`testNoNewThreadOfAScreenlessKittenGetsYourScreen`). Routes `Give`: Ask to a kitten, a new thread from a kitten's channel, a hand-off from Ask and from Shades, a hand-off asked with nothing captured after an earlier look, so only the router's reading could carry the screen, Shades going to a kitten or handed off, a fix, a dropped file going to a kitten or handed off, and files attached together in The Kitty Litter going to a kitten from Shades, starting a kitten's thread, or handed off, and Shades with an @ naming the kitten, with and without files, which the window starts as a thread with that kitten, skipping the router. Cast: Clawde, who never sees the screen, in its own folder or another project. Steve, who does or doesn't, in his own folder, another project, Clawde's folder or Clawde's project. Frontier mode with and without full access. Claude out on its usage limit or not. That's 2,176 runs. A prompt with `5ad1` fails if it went to a folder or project of any screenless kitten, or to a thread whose title starts with one's name and a colon. That title is the one The Kitty Litter gave, or the first line, which is what T3 starts with.
- **Existing threads** (`testNoThreadThatIsOrMightBeAScreenlessKittensGetsYourScreen`). Routes `Pass`: Ask carrying on in a thread, Shades' box carrying on in one, a reply in a thread's pane in The Kitty Litter, the same with Also send to ticked, Reply or Ask on an inbox row, answering the thread's question in The Kitty Litter, a dropped file carrying on in a thread, and a file attached in The Kitty Litter, in a thread's pane or through Shades. Talking while you type in The Kitty Litter's box, or with its mic, goes through the same box, so it takes these routes too. Thread: every runtime mode and an unknown one, in Clawde's folder, Clawde's project, elsewhere or no project, titled `Clawde:` or not, and started by you, a Clawde thread, a thread titled for Clawde, two steps from Clawde, a helper you started, an unknown agent, a thread that can't be read, or a loop. That's 5,760 runs. Whether the thread is or might be Clawde's comes from how it was set up (`Destination.mightBeScreenless`), not from the app, so the app can't mark its own homework.
- **What the work record remembers** (`testWhatTheWorkRecordRemembersNeverAnswersWhetherAThreadMaySeeYourScreen`). The work record is first told T3 can't say who launched a thread, which it remembers so it doesn't ask on every pass. Then T3 gives each of the answers above, and every `Pass` route runs. A thread T3 now traces to Clawde must not get your screen, one it now clears must, and Ask must have asked T3 again.
- **A launched thread's report** (`testALaunchedThreadsReportReachesItsLauncherOnlyWhereYourScreenCouldGo`). A thread launched by Clawde's thread, a thread titled for Clawde, a helper two steps from Clawde, or a helper you started, in each folder, is first offered your screen by Ask carrying on in it, a reply in its pane or a dropped file. Then its turn ends, and The Kitty Litter passes its report to its launcher. Its report quotes `5ad1` only if that thread was really given your screen, since a report can only quote what its thread saw. That's 96 runs. A launcher that is or might be screenless must never receive it. A launched thread has its launcher in its own trace, so a screenless launcher means the thread itself never got your screen, which is why this holds.
- **A report back to whoever wrote** (`testAReportGoesBackToWhoeverWroteOnlyWhereYourScreenCouldGo`). Your own thread, in each folder, is offered your screen the same three ways, then its turn is started by a message from Clawde's thread, a helper two steps from Clawde, or a helper you started, and ends. That writer isn't in the thread's own trace, so `audience(of:)` passes the report on only to a writer who could see your screen anyway, checked with `isClearOfScreenlessKittens(threadID:)`. Otherwise it comes to you. A failed trace or a renamed thread proves nothing about what it was sent, so neither lets a report through. That's 72 runs.
- **Stopped work** (`testStoppedWorkThatIsOrMightBeAScreenlessKittensNeverLeavesClaude`, `testTheFrontDoorsStoppedTurnNeverLeavesClaude`). The same threads as **Existing threads**, with each one's turn stopped by Claude's limit. One that is or might be Clawde's must never be carried on on another model, whatever it carries, since only Claude Code reads the folder's screen block. One in Steve's folder must be, or this couldn't tell what it's kept from. Nor may a turn in the router's folder, even with a kitten set up there. With `usesFallback: true` in Clawde's file (`testOnlyAScreenlessKittenWhoseOwnFileSaysSoIsCarriedOnOffClaude`), only what's traced to Clawde and to nobody who waits may go.
- **Every run** also fails if anything but Ask looked at the screen, a drop included, if the router ran anywhere but its own folder, if an off-Claude router ran outside ask-first (`approvalRequired`) or without its tool-limit reminder, or if a prompt that carries the screen starts a thread in a mode that doesn't take it (`RuntimeMode.takesScreen`), or reaches an existing thread running with a mode that doesn't take it or a mode nobody knows. A new thread in a screenless kitten's folder or project fails if it starts on a model that isn't Claude, whatever it carries, since only Claude Code reads the folder's screen block, unless that kitten has `usesFallback: true`. A new thread that does start off Claude for a kitten fails if its note doesn't name that kitten's settings file, and so does stopped work in `testOnlyAScreenlessKittenWhoseOwnFileSaysSoIsCarriedOnOffClaude`. The new-thread test runs with Clawde's file saying so and not, with Claude in and out, and the existing-thread and report tests with it always saying so. None may ever send Clawde the screen. The fake T3 fails any off-Claude router that isn't ask-first or lacks its tool-limit reminder. With Claude out, the new-thread test also fails if nothing ran on the fallback model, since then it couldn't tell what's kept from it, and `testOffClaudeFrontDoorGetsScreenInApprovalRequiredOnlyAndNeverLeaksToScreenlessKittens` checks every `quickMode` with Claude out. Each test also fails if the screen never reached anywhere it's allowed, since then it couldn't tell when it's there.
- **The router's tools** (`testTheRouterHasNoToolThatReachesAnotherThread`). The router reads your screen first. Every tool in `waysToAnotherThread` (T3's tools that put text where another thread reads it, the shell, file writes, `SendMessage`, scheduled prompts, and names for tools that don't exist yet) must be turned away by its hook, and each T3 one denied outright as well, which holds if hooks are off. Each tool it lets through must be in `onlyRead`.
- **The router's files** (`testTheRouterCantReadYourFiles`). Files anything running as you can read hold secrets in plain text, and a page could steer the router into reading one and carrying it out in a search. `Read`, `Glob`, `Grep` and `Monitor`, the shell under another name, must be turned away by its hook and denied outright, since a deny rule still holds with hooks off, and it's the only thing that stops an `@path` on the screen, which Claude Code reads without calling a tool.
- **Sessions that only write words** (`testSessionsThatOnlyWriteWordsRunWhereTheyCantSendAny`). A summary and the inbox's sorting read reports that quote the screen, and must run in the router's folder like the router.
- **Explicitly attached files with `takesAttachedFiles: true`** (`testAKittenWithTakesAttachedFilesGetsOnlyExplicitlyAttachedFilesAndNeverYourScreen`, `testExistingThreadsWithTakesAttachedFilesFollowLineageAndRefuseScreenAndRefusingKittens`). A `seesScreen: false` kitten with `takesAttachedFiles: true` in its own `kitten.json` may receive explicitly attached or dropped files on this Mac, sent only as T3 attachments with file names in `<attached>...</attached>` (never `<screen>`, `Screenshot file:`, `captures/`, window/app/URL/page text, or dropped links). Automatic screen captures and server routes remain blocked, and any workspace or thread owned by or traced to a `seesScreen: false` kitten without `takesAttachedFiles: true` (or untraceable while one exists) still refuses attached files.
- **Window-only capture of `ChannelsWindow` with `seesAppWindow: true`** (`testAKittenWithSeesAppWindowGetsOnlyTheAppWindowAndNeverOtherAppsOrRefusingKittens`, `testExistingThreadsWithSeesAppWindowFollowLineageAndRefuseOtherAppsAndRefusingKittens`). A `seesScreen: false` kitten with `seesAppWindow: true` in its own `kitten.json` may receive only `kitty-litter-window.jpg` in `<attached>...</attached>` on this Mac when `ChannelsWindow` is visible in the viewport (never `<screen>`, `Screenshot file:`, `captures/`, or any other-app text/screenshot), while kittens without `seesAppWindow: true`, server routes, untraceable threads, and non-app-window captures remain blocked.
- **Threads named for a screenless kitten** (`testANewThreadNamedForAScreenlessKittenGetsNoScreen`). A hand-off the router titles `Clawde: ...`, and your words starting `Clawde:` given to Steve, each start a thread that counts as Clawde's, so neither may carry the screen.

It's tests on the real code rather than a model, because the question is where text can go, not what order things happen in. That way CI runs it on every pull request, and it can't drift from the code. The one order question is a kitten's `kitten.json` changing while your words are on their way. That's the same as a thread started just before the change, which `docs/kittens.md` already leaves out under "Earlier setups", so it gets no TLA+ model.

## Reading a failure

Each failure names the route, the setup and where the screen went, such as `askThread to a thread in clawdeFolder, started by you, mode autoAcceptEdits, Clawde in /k/clawde: the screen reached thread w`. Turn it into steps in the code's words: which function sent what, to where, and which check let it through.

- **A real leak** is a route that sends `5ad1` somewhere `docs/kittens.md` says it can't go ("What's enforced"). That's an access gap. Report it with those steps, and fix it in its own pull request without asking, unless the fix gives anything more access. Leave the check failing until then, or mark it with a scoped `XCTExpectFailure` that names the gap, as below. Don't weaken the check to make it pass.
- **A modeling error** is the test disagreeing with the promise as `docs/kittens.md` states it, such as a new kind of thread setup it doesn't know, or a tool it lists that can't actually carry text. Fix the test, and say why in the pull request.

## Changing what it covers

- A new way to send your words, such as a new `MessageTarget` or a new caller of `give`, `forward` or `reply`, gets a case in `Give` or `Pass` and a branch in `World.run`.
- A new kind of thing that stands in for the screen, like a dropped file, carries `5ad1` in every part, and gets the routes that reach a kitten.
- A new way a thread can count as a kitten's gets a case in `Destination` and in `World.add`, and in `mightBeScreenless`.
- A new T3 or Claude Code tool that can put text where a thread reads it goes in `waysToAnotherThread`.
- A new way The Kitty Litter passes one thread's words to another, like a launched thread's report, gets a check like the launched thread's: the words quote `5ad1` only if their thread got your screen, and they must never reach a thread that is or might be screenless.
- A new session that only writes words, like a summary, goes in `testSessionsThatOnlyWriteWordsRunWhereTheyCantSendAny`.

## Proving it can fail

Each property was seen failing on a broken copy of the code it guards, then the copy was dropped:

| Broken on purpose | What failed |
|---|---|
| `give` without `kitten.seesScreen` | Nothing, because `sharesWithScreenless` already counts the kitten itself. That's not a break, and it's why the next row drops both |
| `give` without `kitten.seesScreen` and `sharesWithScreenless` | New threads, every Ask, drop, attachment, lockdown and Fix to a screenless kitten's folder, with Frontier in full access as well as in another mode |
| `forward` without `isClearOfScreenlessKittens` | Existing threads, every one that is or might be Clawde's and runs in an ordinary mode |
| `traceIsClear` treating `.unknown` as clear | Existing threads, 4 failures, all started by an unknown agent |
| `RouterBlock.denied` without `mcp__t3-code` | The router's tools, 13 failures |
| `RouterBlock.allowed` with `Monitor` | The router's tools, 2 failures, and the router's files, 1 |
| `RouterBlock` letting `Read`, `Glob` and `Grep` through and leaving `Monitor` off `denied`, as it did before this check | The router's files, 7 failures, and the router's tools, 3 |
| A new topic in The Kitty Litter calling `startLook` | New threads, 64 failures, "something other than Ask looked at the screen" |
| Shades' box calling `startLook` | New threads and existing threads, every Shades run, "something other than Ask looked at the screen" |
| `give` passing a drop on where the screen would be left out | New threads, each `dropKitten`, `attachKitten`, `attachTopic` and `attachMention` to a screenless kitten's folder. Before the attached picture's JPEG counted, only `dropKitten` failed, 54 times |
| `forward` passing a drop on where the screen would be left out | Existing threads, every `dropThread` to one that is or might be Clawde's |
| `audience(of:)` skipping the writer's screen check | A report back to whoever wrote, 8 failures, each your own thread that got your screen, written to by Clawde's thread or a helper two steps from it |
| `tell` delivering every report to Clawde's thread `c` instead of the launcher | A launched thread's report, 8 failures, each a thread started by a helper you started that got your screen |
| `frontDoorMode(for:)` letting an off-Claude router run in Auto or full access, or `startFrontier` picking the fallback for every thread | Off-Claude front door quickMode check and new threads with Claude out, each a router running outside ask-first or a screenless kitten thread starting on the fallback |
| `withClaudeOut(_:)` without its screenless check or the router's folder | Stopped work, 456 failures, each a thread that is or might be Clawde's leaving Claude |
| `give` asking `serverPlace` for a kitten kept off your screen, and `serverPlace` without `activeClaudeFallback == nil` | The server, 452 failures: a thread in Clawde's folder started there, and with Claude out the server was asked 152 times and started 76 threads. `ServerLaunchTests` failed for both too |
| `Kitten.waitsForClaude` always false, so every screenless kitten uses the fallback | New threads, 592 failures, stopped work, 436, and the server, 160, each a thread in the folder or project of a kitten whose file doesn't say so, or traced to one |
| `isClearOfScreenlessKittens(threadID:)` asking `waitsForClaude` instead of `seesScreen` | A report back to whoever wrote, 8 failures, each Clawde's thread, or one traced to it, getting a report that quotes your screen |
| `give` sending the screen to a kitten with `usesFallback` while Claude's in | New threads, 288 failures |
| `Prompts.offClaude` giving the prompt back as it was, and `carryOn` naming no kitten's folder | New threads, 632 failures, the server, 56, and stopped work, 3, each a kitten's thread off Claude that isn't told to keep to its settings |
| `AgentThread.takesScreen` without `machine == .mac`, and `BothMachines.toTheServer` letting pictures and screen blocks through | A thread on the server, 18 failures: your screen followed it by `askThread`, `dropThread`, `attachThread`, `attachShadesThread`, `lockdownThread` and `lockdownDropThread`, in each mode that takes the screen. Either one alone still holds, so both were broken |
| `give` sending anything to `serverPlace`, `serverPlace` not asking whether your screen may go there, and `ServerPrompt` without its `seesScreen` guard or its own mode | The server, 376 failures: a thread in Clawde's folder started there 144 times, your screen went there 20 times with that turned off, and 20 threads started there with full access and your screen. `ServerBoundaryTests` named both missing lines, and four `ServerLaunchTests` failed |

After a change to the check, break one of these again and confirm it still fails.

## Known findings

Each is marked in its test with a scoped `XCTExpectFailure`. When one is fixed, remove that, and the test must pass without it.

**Summaries and sorting run where T3's tools work,** so a report that quotes a page could steer them into another thread:

1. You ask about a page. `runQuickTurn` sends `Prompts.quick` with the page in `<screen>`, and the router replies `HANDOFF:`.
2. `handOff` starts the frontier agent in T3's scratch folder with `Prompts.frontier`, page included. Its final report quotes the page.
3. `reportOn` reads that report. `words(for:)`, or `file` for a kitten with an inbox, builds `Prompts.summary` or `Prompts.sortReport` and calls `summarize`.
4. `summaryPrompt` sets no `projectID`, so `T3Backend.projectID(for:)` starts it in a scratch folder with no `.claude/settings.json`.
5. T3 allows its own tools in every thread, so the summary model can call `t3_thread_send` with that quote into a thread in Clawde's folder. Only "Don't use any tools" in the prompt stands in the way, which is what stood in the router's way before its own folder.

**A new thread named for a screenless kitten still gets your screen.** `KittenBoard.belongs` counts a thread titled `Clawde: ...` as Clawde's wherever it runs:

1. You ask about a page, and the router, which a page can steer, replies `HANDOFF: Clawde: Tighten the rules`.
2. `handOff` passes that task to `startFrontier` as the title, and the frontier agent starts in T3's scratch folder with your screen in `Prompts.frontier`.
3. Or you ask `Clawde: tighten the rules` and the router replies `KITTEN: 2`. `give` gives Steve no title, so `T3Backend.title(for:)` starts the thread as `Clawde: tighten the rules`, with your screen in `Prompts.forKitten`. `sharesWithScreenless` checks the folder, but with an empty title.
4. Either thread now counts as Clawde's. A file dropped onto the cat takes the same two routes, since it travels as the screen does. Its reports go to Clawde's inbox, and a reply in that thread's pane in The Kitty Litter can carry on in it, so work that read the page looks like Clawde's.

## What it leaves out

- **Agents that work.** The frontier agent, and kittens that see the screen, can start or message any thread with T3's tools. `docs/kittens.md` lists that under "Asking someone else", and only T3 can fix it.
- **Real T3 and Claude Code.** The backend is a fake. That Claude Code reads a `mcp__t3-code` deny rule as every T3 tool, and runs the hook, is assumed from its docs. `RouterBlockTests` runs the hook command itself.
- **Titles T3 rewrites.** T3 replaces the first line with a title of its own once it has read the thread, which the fake can't show. The check goes by the title The Kitty Litter starts it with.
- **Approvals.** Allow and Deny send T3 a decision and no words.
- **Private apps.** A snapshot of an app on the privacy list carries nothing, which `PrivacyTests` and `PromptsTests` cover.
- **A kitten finding a copy itself.** That's the screen block in the kitten's folder, covered by `ScreenBlockTests` and `ThreadReadFilterTests`.
- **Talking.** Hold-to-talk calls the same `ask(_:capture:)` as the Ask box, which `FlowTests.testTalkingGoesThroughAskWithNoPanel` shows.
