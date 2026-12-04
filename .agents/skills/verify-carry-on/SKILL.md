---
name: verify-carry-on
description: Check every order in which Claude's limit, T3, the app and you can act on one thread, against the real ClaudeUsageLimit inside swift test, so work stopped by the limit is carried on once, or started again once after the reset if it waits for Claude, and its thread is back on its own model then. Use for any change to ClaudeUsageLimit, AppController+Fallback, or T3Backend's carryOn and switchModel.
---

# Verify carrying on

## What it proves

When Claude's limit stops a turn, that run is carried on once, by The Kitty Litter or by T3, never by both. An idle thread bound to an enabled scheduled task is switched proactively to the fallback while Claude is out, only while it is still at the idle run inspected, and never if it waits for Claude. Once Claude's back and nothing is running, the thread is on the model it had before, unless you picked another. And a stop on the fallback's own limit is never taken for Claude's. On Antigravity, every non-router work or routine thread runs in `full-access` (upgraded before carrying on or switching, and proactively if already on Antigravity in `auto`, `approval-required`, or `auto-accept-edits`), while on any other fallback provider without an Auto of its own it never works in Auto; either way, its original mode is restored once it is idle on a provider that takes it. A thread that started on the fallback goes to its usual model too. A thread that waits for Claude never leaves it, and its stopped turn is started again once after the reset. So is any the app didn't see until then.

The harm it guards against: work done twice, such as a pull request opened or an email sent twice, work that stops until the reset, or a kitten left on the fallback for good.

## How

`Tests/ShadesCoreTests/CarryOnModelTests.swift` runs the real `ClaudeUsageLimit`, which holds everything the app remembers about the limit, what it asked T3 and which threads it moved. `explore` in `Tests/TestSupport/Explorer.swift` tries every order of these steps on one thread:

| Step | What it stands for |
|---|---|
| Claude's limit stops the turn, another thread hits Claude's limit, the fallback's own limit stops the turn, the turn finishes | A run ending in T3, or another thread tripping the limit while a scheduled thread sits idle |
| you, a schedule or a wake starts a turn | A new run on whatever model the thread is on |
| you pick another model, you pick the fallback yourself | The model picker in T3 |
| Claude's limit resets, or it runs out again | The clock |
| T3 resumes the stopped run itself | T3's own auto-resume setting, at the reset |
| the app reads the thread list | `threadsChanged`, which follows the moves, then `updateClaudeLimit(from:)`, which notes the limit, takes the work it stopped, idle scheduled threads to switch, idle Antigravity threads needing a `full-access` upgrade, the threads to bring back, held modes to restore, and the work to start again |
| the app has traced the thread it stopped, the app has traced the scheduled thread, the app has traced the thread to upgrade its mode | The trace in `withClaudeOut(_:)`, then putting it on hold if it waits, or preparing the thread's mode (`full-access` on Antigravity, `approval-required` on a held fallback) before carrying it on, switching it, or upgrading an already-moved Antigravity thread. Waits follow an acyclic order (`carryOn` -> `switchScheduled` -> `upgradeMode` -> `restoreHeldModes`) |
| what the app sent reaches T3, T3's answer reaches the app, the app loses T3 before it hears back, T3 won't put the thread back yet | `setMode`, `carryOn` and `switchModel` on their way, each as a step of its own. `carryOn` asks again until T3 answers or the limit's over, and starting work again asks until T3 answers |
| the app restarts | Only `ClaudeUsageLimit.kept` is left, which is what's in `claude-fallback.json` |

T3 is a stand-in that takes a carry-on the way T3 0.1.6 does: only while the stopped run is the thread's last, and one command ID only once. `probe-t3 limit` and `probe-t3 carry-on` check the real T3 still does.

## Run it

```bash
swift test --filter CarryOnModelTests
swift test --filter CarryOnTests        # the app around it, through a fake T3
swift run probe-t3 limit                # a real limit failure and its reset, in a throwaway T3 with a stand-in for Claude
swift run probe-t3 carry-on             # a real turn on Claude, carried on by Gemini and back, once you stop it in T3
```

Run `swift` on its own, with no pipe and no `cd`. The model takes about 40 seconds, and fails if it stops before reaching every one.

## Proving it can fail

`testAPlainMessageInsteadOfOneT3TiesToTheStoppedRunCarriesWorkOnTwice` runs the same steps with a T3 that takes any message, and fails if the model doesn't find the double run.

| Broken on purpose | What it found |
|---|---|
| `end(for:)` counting a stop on the fallback as Claude's | 11 steps, with a restart: the fallback's own limit stops the carried-on run, the thread goes back, and "Claude's back, and the app still takes it for out" |
| `followMoves` never marking a thread as back | 6 steps: you start a turn on Claude before the app's ask arrives, and "Claude's limit stopped run 2, the app read the list, and nothing carries it on" |
| `isNotBack` not asking again | 7 steps: the app loses T3 while putting the thread back, and "the thread's next turn is on gemini-4-neon" |
| `takeWorkToResume` taking a thread the app may still be moving | 18 steps, with a restart: the limit resets with the app's ask still on its way to T3, and "the thread's next turn is on gemini-4-neon" |
| `wasReported` always false | `CarryOnTests`, 2 failures: a stop that had already been reported, and one you handed the cat long before, both start again |
| `waiting` left out of what's read back from the file | `CarryOnTests`, 2 failures: work you handed the cat waits, the app restarts after the reset, and nothing starts it again |

While this was written it found two bugs in the code itself. T3 can list a thread back on Claude before its answer reaches the app, and the app then took the fallback's limit for Claude's. And a thread on its way back was remembered by its ID, so an old trip could block a later one. A review then found the app forgetting to save what the model always saved, so `claudeLimit` now saves itself whenever it changes. Adding the work that waits then found it comparing three fields by hand to see whether it had, so a fourth was never saved. `kept` replaced that.

## Reading a failure

A failure prints the shortest order of steps that breaks it. If those steps can happen in T3, it's a bug in the code, so fix that and don't weaken the check. If T3 has changed how it takes a carry-on, change the stand-in and say why in the pull request.

## What it leaves out

- **A turn starting as its thread goes back.** T3 ends a turn that's going when its thread changes provider, and has no way to ask for the change only while it's idle. The app only asks once the list says nothing's running, so a turn would have to start in the moment between. The model has that moment take no time.
- **Who may leave Claude.** `ScreenBoundaryTests` covers that, with `testStoppedWorkThatIsOrMightBeAScreenlessKittensNeverLeavesClaude` and `testTheFrontDoorsStoppedTurnNeverLeavesClaude`.
- **The app around it.** That `AppController+Fallback` calls these in this order is run by `CarryOnTests`, not explored.
- **Bounds.** One thread, up to 3 runs, and Claude out twice. Both starts passed once with 4 runs, which took two minutes.

## Sync

**Sync commit:** the commit that adds this skill. `git log -1 --format=%h -- .agents/skills/verify-carry-on` finds it, and `git diff <that> -- Sources/ShadesCore/ClaudeUsageLimit.swift Sources/ShadesCore/ClaudeUsageLimit+Moves.swift Sources/Shades/App/AppController+Fallback.swift` shows what has changed since. Move it forward only after reading those changes and confirming the steps above still describe them.
