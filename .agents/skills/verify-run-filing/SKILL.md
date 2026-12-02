---
name: verify-run-filing
description: Check every order in which a kitten's T3 run can start, queue, end, leave something running and be read by Shades, against the real thread list and inbox code, so no ended run or request is lost, filed twice, or filed as done while what it waits on still works. Use for any change to T3ThreadList's status or turnEnded, T3Wire.endedRuns, Inbox.owes or Inbox.file, FiledRequests or RunLook, lookForRequests or fileRequests, or how the app files what the inbox is owed.
---

# Verify run filing

## What it proves

Every run a kitten ends reaches the inbox once, and is never filed as done while a pull request it watches or a reviewer it started still works.

The harm it guards against: a kitten's question or decision never reaches you, as when #131 found a kitten watching its pull request silent until the pull request merged, or reaches you as finished while a reviewer is still working, as 4abf1cd4 fixed.

A request in any run's last words, a `shades-request` block, becomes one card, however soon the thread's next run starts.

The harm: your Allow is asked for and never shown. Three were lost that way on 2026-12-02, when the run after the one that asked was over within the five seconds the app waits before it reads a thread, and it read only the newest run.

## How

`Tests/ShadesT3Tests/RunFilingModelTests.swift` builds a small world (one kitten thread, its run number, whether it's running, what its turn left running, whether a reviewer works) and lets `explore` in `Tests/TestSupport/Explorer.swift` try every order of these steps, up to 9 deep and 2 runs:

- T3 starts a run, the run starts a reviewer, the reviewer hands back.
- The turn ends with nothing left running, watching its pull request (an `awaited` background task), or leaving a dev server listed (one that isn't awaited).
- What it left running stops.
- Shades reads the thread list and files what the inbox is owed.

Each state is turned into real T3 shell JSON and read by the real `T3ThreadList.agentThreads`, and filing goes through the real `Inbox.owes` and `Inbox.file`. Exploration is breadth first, so a counterexample is the shortest order that breaks the property, written as numbered steps in these words.

`Tests/ShadesT3Tests/RequestFilingModelTests.swift` does the same for requests, with up to 3 runs, one or two messages queued behind a run, and a restart. Each state becomes real T3 shell JSON, read by `T3ThreadList` and compared by `RunLook`, and a real projection, read by `T3Wire.endedRuns` and `Inbox.missingRequests`. Hearing the list, reading the thread and filing the cards are separate steps, so runs can start and end between them.

Swift and `swift test` were chosen over TLA+ because the question is whether the real code mishandles some order of a few events. This runs that code, needs no Java, and runs in CI with everything else.

## Run it

```bash
swift test --filter "RunFilingModelTests|RequestFilingModelTests"
```

It takes a second or two. It also fails if the exploration stops at the depth limit before reaching every state, so raising the runs or adding a step can't quietly check less.

## Reading a failure

The message is the shortest order that breaks a property, then what went wrong, such as:

```
1. T3 starts a run
2. the turn ends watching its pull request
Then: run 1 ended, and Shades read the list, but its report never reached the inbox
```

- If the steps can happen in T3 and the code really does what the message says, it's a bug in the code. Fix the code, not the model.
- If a step can't happen in T3, or the model's filing step no longer matches `fileOwedReports` and `reportOn`, the model is wrong. Fix the model and say why in the commit.

## What it doesn't cover

- One kitten thread with at most one reviewer, and 2 runs.
- The app's filing is mirrored from `AppController.fileOwedReports` and the early return in `reportOn`, not run through `AppController`, so timing between tasks isn't explored, and nor is reading the report or sorting it.
- `AgentWatch`'s notifications, restarts, and the inbox's `since`.

- For requests, the steps mirror `lookForRequests` and `fileRequests`, and one thread's reads run one at a time, as `changeFiling` chains them. A read that fails, and a kitten missing from one reading of `~/kittens`, are in `RequestFilingTests`, which runs the real `AppController`.

## Coverage

| Covered | Where |
|---|---|
| What T3 lists while a run is queued, and every ended run's last words | `Sources/ShadesT3/T3Wire.swift`: `endedRuns(in:)`, and `probe-t3 runs` against the real T3 |
| When a thread is read for requests, and filing each once | `Sources/ShadesCore/FiledRequests.swift`, `Inbox.swift`: `mayHoldMissingRequests`, `missingRequests`, `filedRequests(of:at:)` |
| When the app does that | Mirrored from `Sources/Shades/App/AppController+Changes.swift`: `lookForRequests()`, `fileRequests(of:)` |
| Thread status and `turnEnded` from T3's shells | `Sources/ShadesT3/T3ThreadList.swift`: `agentThreads(summaries:questions:)`, `awaitedWork(of:)` |
| What's owed and filing once | `Sources/ShadesCore/Inbox.swift`: `owes(_:)`, `file(_:from:at:id:)` |
| When the app files | Mirrored from `Sources/Shades/App/AppController+Inbox.swift` `fileOwedReports()` and the early return in `Sources/Shades/App/AppController+Reports.swift` `reportOn(_:failed:)` |

Last confirmed against the code at the commit that last changed this file, which `git log -1 --format=%h -- .agents/skills/verify-run-filing` finds. When any covered function changes after that, read it against the model, change the model if the change was intended, run the check, and only then move this commit forward.

## It has caught

- #131's bug. With `awaitedWork(of:)` counting any background task and `turnEnded` always false, as at 157df070, it fails in 2 steps: a run starts, and its turn ends watching its pull request, so its report never reaches the inbox.
- 4abf1cd4's bug. With `awaitedWork(of:)` always nil, as before 4abf1cd4, it fails in 3 steps: the run is filed as done while what it waits on still works.
- The three lost cards. With `FiledRequests.missing` looking at only the newest ended run, as the app did, `RequestFilingModelTests` fails in 6 steps: a run starts, a message waits behind it, it ends asking you for something, the next run ends, and the app reads only that one. With `RunLook` blind to when a run started, it fails in 5: the app reads the thread while the next run is queued, and nothing tells it to read again once the first one ends.
- A card held up for as long as several messages were queued, seen in the running app: with `RunLook` blind to the active run, it fails in 6 steps, two messages waiting as the run that asked ends.
