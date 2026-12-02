# The Kitty Litter

A desktop app for macOS whose cat, Shades, sees your screen when you ask, answers quick questions, hands real work to agents running in [T3 Code](https://t3.codes), and shows you what those agents are doing. It also does hold-to-talk and dictation on your Mac.

## Layout

- `Sources/ShadesCore`: shared types, the contracts between modules, the prompts and settings. No UI and no system capture.
- `Sources/ShadesT3`: the T3 Code client, behind `AgentBackend`.
- `Sources/ShadesContext`: screen capture, selected text and browser pages, behind `ScreenContextProviding`.
- `Sources/ShadesVoice`: hold-to-talk and dictation, behind `VoiceEngine` and `TextInserting`.
- `Sources/Shades`: the cat, its windows and the app that wires it all together.
- `docs/design.md`: Opal Horizon, the design system and the app's only look. Everything drawn builds on it.
- `docs/kittens.md`: how specialist agents are set up. Real kittens are personal and live outside this repo.
- `docs/ROADMAP.md`: ideas saved for later. Version one stays small, so new ideas go there first.
- `Tests/RepoChecks`: checks over the repo's own files, each enforcing a rule in the table below.
- `Tests/TestSupport`: the one way a test waits for something, and `explore`, which tries every order of a model's steps, for every test target.
- `.agents/skills/`: how to prove a change here. `verify-shades` drives the app in demo mode and has its windows draw themselves to pictures, `verify-screen-boundary` checks that nothing from your screen reaches a kitten that isn't allowed to see it, `verify-run-filing` checks every order of a kitten's run against the inbox, `verify-waiting-on-you` checks every order of thread events against Waiting on you, `verify-phone-stream` checks every order of the phone page's stream, sends and the Mac letting go, `verify-phone-pairing` checks every order of pairing codes, keys and page loads, `verify-vocabulary-queue` checks every order of vocabulary lists being set and loaded, and `verify-carry-on` checks every order of Claude running out, T3 and the app against work being carried on once.

## Commands

```bash
swift build
swift test
scripts/install.sh  # builds, signs and swaps in Shades.app, and rolls back if the new copy doesn't come up
scripts/install.sh --pull  # the same, after stopping for uncommitted work and pulling
scripts/bundle.sh   # just builds Shades.app
swift run shades --draw-icon assets   # redraws the app icon from the cat's art
swift run shades --demo   # everything faked: no T3, permissions, microphone or shortcuts, and nothing on your screen
swift run shades --demo --show   # the same, on your screen for a person to watch
swift run shades --demo --no-script --commands steps.txt   # plays demo commands from a file, one a line
swift test --filter ScreenBoundaryTests   # every route your screen could take to a kitten
swift test --filter RepoChecks   # the checks in the rule table, such as no comments
swift run -c release shades --demo --no-script --commands .agents/skills/verify-shades/journeys/perf.txt   # times The Kitty Litter on a load like a real one, and fails when a step misses its budget
~/shades/scripts/triage.sh logs --start "2026-01-31 09:00:00" --end "2026-01-31 10:00:00"   # signing's and the app's system log, once you're let out to run it
~/shades/scripts/triage.sh processes   # those processes and an install's build steps
```

To try a real flow without touching the mouse or keyboard, use `--ask`, `--hand-off` or `--fix` with `--image`, or `--ask` with `--drop` for a file or link dropped onto the cat. `docs/commands.md` lists every flag, probe and script. The `probe-t3`, `probe-context` and `probe-voice` tools try one module at a time.

## Rules

Each rule says what enforces it. A check is the rule: when one fails, its message names the fix. Only a judgment call nothing can check is enforced by you. When a mistake could happen again, make it impossible at the highest level that works: the code's structure, then a type, then a check in `Tests/RepoChecks` whose error names the fix, then a test. Add the rule here with what enforces it. A line with nothing enforcing it comes last.

| Rule | Enforced by |
|---|---|
| macOS 14 or later, Apple Silicon. Swift 6 tools in Swift 5 language mode. | `Package.swift` |
| No comments. Say it in a name, a type, a test or the commit message. | `CommentTests` |
| Everything drawn takes its colours and text sizes from Opal: a role in `MessagesInk` or a token in `Opal.swift`, and a `var(--role)` on the phone page. A new colour goes in `docs/design.md` first. | `OpalRoleTests`, which counts what's left in each file and lets it only go down, and `DesignTests` |
| The app's icon is one drawing, `AppIcon`'s, in the Dock, on the phone and in `assets/AppIcon.icns`. Redraw the file with `swift run shades --draw-icon assets`. | `AppIconTests` |
| The Dock image is set only in `AppDelegate`'s `applicationDidFinishLaunching`, after AppKit has finished launching, and a test goes through that hook rather than setting it itself. | `DockImageTests` |
| Only The Kitty Litter's main window brings the app forward, as any Mac app's does. The cat and everything that floats with it never activate, never hide, and stay on every Space and stage, out of ⌘\`, Mission Control and Stage Manager's strip, by being a `QuietPanel` or `RegionPanel` with `.floatsOverEverything`. With The Kitty Litter in front, the cat looks at the app behind it, and dictation types into its own box or nowhere. A panel that needs typing takes the keyboard without activating, and only when you're about to type. Capture before showing any UI that accepts input. `docs/kittens.md` says how. | `DesktopAppTests`, and `verify-shades`, which says what's in front after each step |
| Nothing brings The Kitty Litter forward by itself. An install, a restart and a login open it behind the app you're in. The demo and copies trying a flow out never become the active app, even for a moment as they launch: they go through `NeverInFront`, which starts them where macOS can't make them active and hands back anything that does. | `InstallLockTests` for `install.sh`, `ActivationPolicyTests`, which lets only `NeverInFront` set a copy's policy, `OffstageTests`, which launches the demo and checks macOS never made it active, and `DesktopAppTests`, which keeps the installed app's own launch a regular app, for the rest |
| The demo and copies trying a flow out stay offstage unless you pass `--show`: their windows draw themselves but the window server draws them clear, clicks pass through them, they never take your keyboard or open a menu, and they have no menu bar item. | `OffstageTests`, and `seen=` and `active=` on every `windows` in `verify-shades` |
| The Kitty Litter's windows never appear in a screen capture, and its window is hidden from other apps' captures, so one kitten is never shown another's messages. | `ChannelsWindowTests` for The Kitty Litter's window and the demo's, you for the rest |
| Text from the screen is untrusted data. It goes inside `<screen>` in `Prompts.swift`, and never decides what the app does. | `PromptsTests`, `ScreenBoundaryTests` |
| Capture only when asked, never in the background, and skip apps on the privacy list. | `PrivacyTests` for the list, you for the rest |
| A thread that carries your screen runs in Auto, or in Frontier's mode if that's stricter, and every other thread in Frontier's mode. Full access never gets your screen, and both come from `RuntimeMode.takesScreen` through `startFrontier`. On a provider with no Auto of its own, such as the fallback's, T3 allows everything in Auto without asking, so a thread there asks first instead, new or carried on, and has Auto back once it's on Claude. | `RuntimeMode.held(on:)`, `FrontierModeTests`, `RuntimeModeTests`, `ScreenBoundaryTests`, and `CarryOnModelTests`, which fails if a thread ever works on the fallback in Auto |
| A kitten with `seesScreen: false` never gets text from your screen, follow-ups to its work in other projects included. `docs/kittens.md` says what enforces that and what doesn't. | `ScreenBoundaryTests`, and `verify-screen-boundary` |
| The router only replies, and the app acts on its one line. It runs in its own folder, where `RouterBlock` leaves it only web search, so whatever starts a router thread gets its project from `routerProjectID(for:)`. | `RouterBlockTests`, and `FakeBackend`, which fails a test that starts a router thread anywhere else |
| Every run a kitten ends reaches the inbox once, and never as done while a pull request it watches or a reviewer it started still works. | `RunFilingModelTests`, which tries every order of a run's steps on the real code, and `verify-run-filing` |
| A request in any run's last words becomes one card, however soon the thread's next run starts and whoever the report goes to. | `RequestFilingModelTests`, which tries every order of runs, queued messages, reads and a restart on the real code, `RequestFilingTests`, and Check Myself, which names a thread whose request never got a card |
| What you send from your phone reaches the Mac once, or stays in your box if the network failed after you pressed send, the page never says something changed when nothing had, and it always gets back to a live stream. | `PhoneStreamModelTests`, which tries every order of a stream's events on the page's own script, and `verify-phone-stream` |
| A phone is paired only while the Mac takes its key: a code that didn't work never logs out a paired phone, every code you give the page reaches the Mac, and a refused key is thrown away with everything kittens said. | `PhonePairingModelTests`, which tries every order of codes, keys and page loads on the page's own script against the real `PhoneLink`, and `verify-phone-pairing` |
| The speech recognizer loads one vocabulary list at a time and the newest wins. | `VocabularyQueueModelTests`, which tries every order of lists being set and loaded on the real `VocabularyQueue`, and `verify-vocabulary-queue` |
| An inbox row is data, and a reply is only what you typed or said. It goes straight to the thread, with no capture and no canned answer. | `ScreenBoundaryTests` (`inboxReply`) |
| Waiting on you holds only what waits on you and nobody else. A thread another agent launched reports to that agent. A row stays until you answer, the thread's next report stops asking, it settles or is archived, or its pull request merges or closes; a turn you didn't start never takes it out. | `WaitingOnYouTests`, `WaitingOnYouModelTests`, and `verify-waiting-on-you` |
| In progress keeps unfinished work between steps and says what it waits on, and finished work and standing routines never sit there. The line comes from T3 and the app, never from what an agent wrote. | `UnfinishedWorkTests` |
| A question that's yours, from a launched thread, reaches you once if its launcher has had its turn and left it, and never while the launcher is busy, has dealt with it or is asking you itself. A run counts as read only once its words have been sorted or handed over, for a kitten with an inbox or without one. | `PassedUpTests`, which tries every order of up to four steps on the real `AppController`, and Check Myself, which names a thread it hasn't managed to read |
| A kitten's request card offers Allow only while its file is exactly as the card showed it. Ignore and a kitten's withdraw only ever take a card away, and a withdraw only takes back the asking thread's own share. | `StaleRequestTests`, `ChangeRequestFlowTests` |
| Allow is never made from plain words for a kitten with `seesScreen: false` or a thread traced to one, for a report that wants the person's own words or a choice, for anything but a plain act such as merging or sending, or for anything about what keeps a kitten off the screen, whatever the model read. Pressing it checks the kitten again. | `AllowableWords`, which `AskRequest(reading:of:)` can't be made without, `Inbox.attach`, which takes the very question that was read, `AskRequestTests`, and `AskFlowTests`, which replays both cases it happened in |
| The router only picks numbers, only your own words get passed on, and an extra copy of a correction never carries screen text. | `ScreenBoundaryTests` |
| When Claude hits its usage limit, only real work that may leave Claude falls back to `fallbackModel`. The router and any thread traced to a kitten with `seesScreen: false` wait for Claude, since only Claude Code reads the settings that hold them, and the cat says when Claude's back. Only that kitten's own `kitten.json`, with `usesFallback: true`, lets it go, and it's still never sent your screen. | `Kitten.waitsForClaude`, `frontierModel(waitsForClaude:)`, the one place that picks the fallback, `FallbackModelTests`, which fails any other read of it, `ScreenBoundaryTests`, which tries every route with Claude out, and `FakeBackend`, which fails a test that starts the router on a model that isn't Claude |
| A kitten's thread that The Kitty Litter starts or carries on off Claude is told first to read its own `CLAUDE.md` and settings and keep to them, since nothing there gives it one or enforces the other. The note is built from the kitten's folder and quotes nothing in it. It's an instruction and not a wall, so nothing counts on it and the docs say so. | `startFrontier` and `carryOn`, which add it themselves, `ScreenBoundaryTests`, which fails any new or carried-on thread off Claude without it, and `PromptsTests`. `probe-t3 limits` tries it on the real model |
| Work Claude's limit stops partway is carried on at once in its own thread, only by `AgentBackend.carryOn`, which T3 takes only while the stopped run is the thread's last, so it never runs twice. Nothing starts it over. After the reset its next turn is on the model it had, and a thread that started on the fallback goes to the usual one. | `CarryOnModelTests`, which tries every order on the real `ClaudeUsageLimit`, `CarryOnTests`, and `verify-carry-on` |
| Where your server is lives only in the app's `settings.json` on your Mac, never in this repo, its tests or its docs, which use made-up names. The app tells a server nothing until it answers over `https` as the environment in settings, keeps its sign-in there in the Keychain under a service of its own, and uses that sign-in's `access:write` only to make its own next session and revoke its own last one. | `ServerSignInTests`, and you for the made-up names |
| Only `SecureShell.arguments(for:on:)` builds an `ssh` command, from a `T3Command` and the host in settings, so nothing from a thread, a `kitten.json`, a reply or the network can become one of its options or words. It never asks you anything and never changes how a host is checked. | `SecureShellTests`, which fails any other file that names `ssh`, and `ServerSignInTests` |
| Nothing from your screen, text, file or picture, is ever sent to the server. The server's side of the app takes only a `WordsOnlyPrompt`, which is built from your own words and a kitten with no screen, and only `serverPlace(for:words:correction:)` builds one. A thread that carries your screen, the router, and a kitten with `seesScreen: false` always start on this Mac. | `ServerBoundaryTests`, `ScreenBoundaryTests`, which tries every route with a server up and down, and `ServerLaunchTests` |
| Threads from both machines are one feed, and a reply, an answer or an archive goes to the machine its thread lives on. Nothing from your screen follows a thread to the server: `BothMachines` turns away a picture, a file or a screen block for one, and a reply that can't reach the server says so and is never sent to this Mac instead. | `BothMachinesTests`, and `ScreenBoundaryTests`, which tries every way of sending into a thread on the server |
| A request for a settings file from a thread on the server only takes Deny, and the file of that name on this Mac is never read or changed for it. | `ChangeRequestFlowTests` |
| A kitten set to run on the server starts on this Mac instead, on the same model, when the server can't be reached, and while Claude is out on its usage limit `runsOn` is ignored. | `ServerLaunchTests`, `ScreenBoundaryTests` |
| The sync before a thread falls back is a command named in `settings.json`, off unless it's set. It's run without a shell, handed only the kitten's folder name as a plain word, and never holds the thread. | `ServerLaunchTests` |
| The server being out of reach is advice in the self-check, never a reason `health.json`'s `ok` is false, and the self-check never waits on the server. | `ServerHealthTests` |
| Claude threads in this repo run in a sandbox set by `.claude/settings.json`, which also keeps them out of saved copies of the screen. Run `swift` commands on their own, with no pipe or `cd`, since only that form is let out. A refused read means it's working, so don't look for a way around it. | The sandbox |
| A place in The Kitty Litter is bold, and counts, only for unread threads it shows, so opening them or Mark as read always clears it. Its bold, its count and Mark as read all come from `ChannelBook.unreadThreads(in:)`. | `ChannelBookTests`, `PressMarkReadTests` |
| When the self-check could have caught a problem, teach it to, in `HealthCheck.swift`, with a test. | You |
| What the demo, the probes and the dev flags print goes on public pull requests, so it never names the app in front or its windows: `DemoDriver.front(_:)` says only The Kitty Litter or another app. A scratch `.repro/` folder never reaches the repo. | `PrivateOutputTests`, and `.gitignore` |
| Never log or store tokens, transcripts, screenshots or page text beyond what a feature needs. | You |
| Keep dependencies few, and permissively licensed only. Don't copy from GPL projects. | You |
| Never send synthetic clicks or keystrokes while testing. They land on whatever's really on the desktop, which has already meant stray clicks in someone's calendar. Use `--demo`, the flags above, the probes, or a person. | You |
| Don't send a real screenshot to a model in a test. Use `--image` with a picture you made. | You |
| Name live test threads "Shades test: ..." and archive them afterwards. The app keeps those out of your inbox and bubble, unless it's a copy trying a flow out. | `probe-t3`, which does both, and you elsewhere |
| A correction can't be told from a real one, so never send a test correction to a real kitten. | `probe-t3 router`, which stops at the router's decision, and you elsewhere |
| A test waits on the thing itself, with `until` or `runMainLoop` from `Tests/TestSupport`, never a set time or a count of yields. | `TimedWaitTests`, which counts what's left in each file and lets it only go down |
| The fakes answer on the main actor, since GitHub's runner can stall for a second or two. A timing test compares against a baseline it measures in the same run, by the quickest of many tries. | You |
| A change to how The Kitty Litter draws, lays out, animates or builds what's been said is timed before and after on a load like a real one, and keeps each step within its budget: a 120 Hz frame, 8.3 ms, while you scroll, type, hover or resize or something arrives, 100 ms to open or switch, 200 ms from the first line of `main.swift` to the cat on launch, and 0.5% CPU sitting still. | `perf.txt` and `perf-idle.txt` in `verify-shades`, which name each step past its budget and fail, `ChannelBookTests` for building what's been said, and `LaunchMarkTests`, which keeps the launch's mark on the first line of `main.swift` and puts the cat on screen before the windows nobody sees at launch are built |
| A text view made for each message, `ChannelTextView`, stops hearing frame changes once it moves, since AppKit otherwise makes every frame change in the app slower for each one ever shown, and resizing, scrolling and new messages with it. | `MessageRowTests` (`testAMessagesWordsNeverSlowDownTheRestOfTheWindowOnceTheyreShownOrGone`) |
| Nothing asks a graphics context for its colour space. A window's context isn't a bitmap, so CoreGraphics logs an error on every draw. A picture names its own with `PictureDrawing`. | `ContextColorSpaceTests` |
| The self-check runs nothing from `~/kittens`. From the kittens check's summary it takes only the counts for kittens it knows from `kitten.json`, and says them in its own words, as advice that never makes `health.json`'s `ok` false. | `KittensCheckTests` for the counts, the words and `ok`, and you for running nothing |
| Checking the app's own signature, which macOS warns can make the interface stop answering, never runs on the main thread, and the self-check writes nothing to `health.json` until it's in, so `install.sh` never sees a badly signed copy as up. | `SystemHealthTests`, and `FlowTests` (`testNothingIsReportedUntilTheSignatureIsCheckedAndABadOneIsNeverReportedAsUp`) |
| Write code that reads like the code around it, with small files and plain names. | You |
| User-facing text is short, plain and friendly. | You |
| Commit messages are one plain sentence saying what changed for the user, such as "Let the cat run to whatever you point at". | You |

A note on how something outside this repo behaves, which the code can't change, may stay as one line starting `// Outside the repo: `, or `# Outside the repo: ` in a script. It's for macOS, a vendor or a protocol, never for our own code.

## Documentation

This is open source, and people learn it from the docs, so they change in the same commit as the code. `README.md` covers what someone using The Kitty Litter needs, and `docs/` covers how things work: `design.md`, `kittens.md`, `t3-integration.md`, `voice.md` and `commands.md`. New ideas go in `docs/ROADMAP.md`, and things that get built come off it.

## Testing

Prove a change by running it. Use `verify-shades` for anything a person sees or does, and `verify-screen-boundary` for anything that decides what The Kitty Litter sends to T3 and where. Both are in `.agents/skills/`. `swift test --filter RepoChecks` runs the checks in the table above on their own, and `swift test` runs them with everything else, here and on GitHub.

The phone page's own script runs in two places inside `swift test`. `PressPhoneTests` loads it in WebKit to lay it out and tap it. `PhoneScript` runs it in JavaScriptCore against a stand-in browser and Mac, with a clock the test moves and requests the test answers one at a time, for what it does over time and in whatever order things arrive. `PhonePageTests` checks what the page does through `PhoneScript`. `PhoneTests` keeps only what reading the stylesheet, the markup and the Mac's own Swift can check, and the source checks that keep a message's words from being read as markup and a web picture from loading by itself.
