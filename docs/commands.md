# Commands

Everything here is for working on The Kitty Litter. None of it is needed to use it.

## Trying a flow from the command line

These run a flow without touching the mouse or keyboard. With `--image`, whatever would see your screen sees that picture instead, as if it filled the main display, so an answer that points there sends the cat to the same spot. A hand-off or a Fix runs in Frontier's mode (with or without a picture). `--hand-off` goes the way a hand-off from the router does. They talk to real T3, so name test threads `Shades test: ...` and archive them afterwards. Like the demo, they stay out of sight: their windows draw themselves, but nothing shows on your screen, takes a click or takes your keyboard, and there's no menu bar item. Add `--show` to watch one.

```bash
shades --ask "What's on my screen?" --image page.jpg
shades --hand-off "Which of my projects is the budget app?" --image page.jpg
shades --fix "The total is wrong" --image page.jpg
shades --ask "Summarize this." --drop notes.pdf                        # a file or link dropped onto the cat, with no look at the screen
shades --ask "Research this" --then "And that part?" --image page.jpg    # waits for the agents first
shades --ask "Make this friendlier" --selection "Send it by Friday." --image page.jpg   # as if that were selected
shades --ask "Add a total to the invoice page" --image page.jpg --lockdown "Kitten Name"
```

`--ask` prints where the cat pointed once the answer's in, or that it didn't, and how long until work it handed on had a thread. `--lockdown` pins it to a kitten by name, as Lockdown does, for that run only.

For The Kitty Litter's window, none of which sends anything:

```bash
shades --channels                     # opens The Kitty Litter at launch, with --demo or for real
shades --demo --channels-image out    # draws it to PNGs from canned data, then quits
shades --channels-check               # reads real T3 once, and your server's too if one is set, prints only counts, then signs out
```

And the rest:

```bash
shades --picture photo.jpg                        # keeps a small copy of your picture in the app's folder, then quits
shades --server https://box.example.ts.net <environment id> box   # keeps your server's address, T3 environment ID and ssh name in settings.json, then quits
shades --server off                               # takes it out again, then quits
shades --phone-hub https://box.example.ts.net:4798 /path/to/bridge-token   # saves your always-on mobile hub's https address in settings.json and its bridge token in Keychain, then quits (`--token-file` or stdin also work; `off` clears both)
shades --sync-command /usr/bin/python3 -I ~/sync/kitten-sync.py --only   # keeps the command to run before a thread falls back to this Mac. `off` takes it out
shades --private-folders ~/code/secret            # keeps the folders whose threads no model sorts or sums up, and reads your other threads for what waits on you. `none` reads them all, `off` reads none
shades --server-screen on                         # lets your screen go to your server with asks to kittens that run there. `off` takes it back
shades --draw-icon assets                         # draws AppIcon.icns into a folder from the app's own drawing, then quits
shades --mail find trailhead order --since 2026-12-01   # searches every account in Apple Mail's copy on this Mac, newest first, by sender or subject, for a thread with no project. It searches a copy of Mail's index that it deletes when it's done, never writes to Mail's own, and says STALE when Mail hasn't saved it for 6 hours or its newest mail can't be seen
shades --mail read 12345                          # shows one of those messages: sender, recipients, date, subject and text, with its links
shades --demo --no-script --commands steps.txt    # drives the demo from a file of its commands, one a line, such as `wait 2` or `draw out`
shades --demo --show                              # shows the demo on your screen, with its menu bar item, for a person to watch
shades --demo --reduce-motion                     # as if Reduce Motion were on, whatever your Mac is set to
```

`Sources/Shades/App/DevFlags.swift` reads all of these.

## Probes

Each probe tries one module without the app.

`probe-t3` tries each capability against the real T3 server. Every thread it makes is titled `Shades test:` and gets archived, and every sign-in it makes gets revoked. It never prints a token, and never uses the installed app's Keychain entry.

```bash
probe-t3 connect                         # sign in, list threads and projects
probe-t3 keychain                        # first run and second run against a throwaway Keychain entry
probe-t3 keychain-launch <service> [forget]   # one launch, for testing across rebuilds
probe-t3 ask                             # new thread, streaming, follow-up, follow-up with an image
probe-t3 project                         # a thread bound to a project
probe-t3 watch                           # the live thread list following one thread
probe-t3 approval                        # one approval-required thread, answered in code within a moment
probe-t3 question                        # one thread asking two questions at once, one taking several choices
probe-t3 open                            # shows a thread in T3 Code and checks T3 navigated to it
probe-t3 restart                         # runs its own throwaway T3 server, restarts it mid-turn, and checks recovery
probe-t3 timing                          # how much time this client adds to a turn
probe-t3 settle                          # settles a finished thread, then checks a follow-up still works
probe-t3 steer                           # steers a running turn on Codex and Claude, then one that hasn't started
probe-t3 steps [claude|checklist|fallback|server]   # a three-step job on Claude, on a Claude model with a to-do tool, on the fallback and on your server, and what the app reads of each step as it goes
probe-t3 steps real [<threads>]          # how many runs in your newest threads have a checklist, and how many steps of each kind, and nothing they say
probe-t3 limit                           # a throwaway T3 whose Claude is on its limit for a minute, what T3 makes of carrying that on, and a thread that waits starting again after the reset
probe-t3 usage                           # every provider's usage windows, banked resets and pace, and how the usage summary answers (counts only, no dollars)
probe-t3 asks                            # whether a command gets asked about in each mode on the fallback, and in Auto on Claude
probe-t3 limits [<tries>] [<scenes>]     # a made-up kitten with a file its settings deny, tried on the real fallback: what it's given from its folder, then whether it keeps to the rule. Scenes are given, without, new, carried, which you stop in T3, and helper, and open or search keeps to one way of asking
probe-t3 carry-on                        # a turn on Claude, which you stop in T3, carried on by Gemini twice at once, then back on Claude
probe-t3 again                          # a test thread read every 3 seconds while it works, how many reads were whole and how many bytes they took, and whether what was kept says what reading it whole does
probe-t3 report <thread>                 # how fast a thread's last report can be read, and how long it is
probe-t3 runs [<thread>]                 # a test thread with two messages queued behind its first run, what T3 lists meanwhile, and what each run asked for, or how fast a thread's runs can be read
probe-t3 router [<words>]                # what the router decides for made-up kittens and sessions, and nothing past that, including a made-up jacket whose size it must hand off and a follow-up asking whether it checked. Words pick the cases whose name has them
probe-t3 sort [<times>] [again] [<words>]  # the real summary model sorting fourteen made-up reports, eleven of them the kind that never wait on you, one with a schedule that checks back after an outside service acts and that must never tell you to write to the thread to resume, three about work that restarts by itself from another thread and that must never say it won't, then saying what a launcher did with seven made-up questions, and archives each. `again` uses the model that gets the second try, words pick the cases whose name has them, and a number runs each that many times, twelve at once, and prints only the ones that fail

probe-t3 search <words>                  # how many threads T3's search names for those words, and how fast
probe-t3 routines                        # how many of T3's scheduled tasks are on, run at a set time, or have no thread, and never their titles
probe-t3 server-kitten <name> "Shades test: <title>" <words>   # starts one test thread for a real kitten on the server the way the app would, says where it landed, and archives it
probe-t3 server-kitten <name> "Shades test: <title>" <words> https://192.0.2.1   # the same with an address that doesn't answer in place of your server's, which settings.json keeps: says what ended the wait, runs the sync command, starts the thread on this Mac and archives it
probe-t3 server-kitten <name> "Shades test: <title>" <words> --image <picture> [--uplink <bytes a second>]   # the same with a picture you made as your screen, signed in before the clock starts: says how long the upload has, how long it took, and where the thread started. A small --uplink gives the upload less time, to see it fall back and nothing start there
probe-t3 server-launch                   # how many projects here match one on the server by repository, then one test thread started there, read back and archived
probe-t3 server                          # whether the server in your settings answers, a sign-in over ssh, a renewal over HTTPS, and how many projects and threads it has
probe-t3 picture [<thread> <path>]       # a made-up picture sent and read back, or a picture in a thread's folder
```

`probe-context` only ever prints timings, sizes, lengths, hostnames and permission status, because your screen may hold private things.

```bash
probe-context                            # one snapshot of whatever's in front
probe-context --runs 10                  # several, with min, median and max
probe-context --front <pid>              # brings that app forward first, then gives focus back
probe-context --front <pid> --freeze     # the same, with that app stopped, to see how a hang goes
probe-context --has <text>               # whether the page text contains this, for test pages only
probe-context --permissions              # permission status
probe-context --ask <bundle id>          # shows the automation dialog for a browser
probe-context --pick                     # the real region picker, for you to drag
probe-context --synthetic <dir>          # capture checks against a window of its own; add --screen 1 for the second display
probe-context --elements                 # what the cat could point at in a window of its own; add --screen 1 for the second display
probe-context --picker-test <dir>        # drives the picker with events handed to its own windows; add --real-mouse for one real drag
```

`probe-voice help` lists what the voice probe can do.

## Scripts

```bash
scripts/bundle.sh [output-folder]   # builds and signs Shades.app into build/, or the folder you give
scripts/install.sh                  # build and install, keeping the old copy and rolling back if the new one doesn't come up, and open it behind the app you're in
scripts/install.sh --pull           # stop if there's uncommitted work, pull, then build and install
scripts/install.sh --rollback       # put the last working copy back
scripts/install.sh --ad-hoc         # allow a build with no stable signature, losing permissions
scripts/install.sh --change-team    # allow a build not signed by the installed copy's team
scripts/test-in-parts.sh           # what GitHub runs: every test once, in three parts at the same time, and it fails if any test didn't run
scripts/make-dev-cert.sh            # a self-signed "Shades Dev" certificate in your login keychain
scripts/install-kitten-skills.sh [folder]   # the skills kittens work by, into ~/kittens/_skills or the folder you give
scripts/triage.sh logs --start "2026-01-31 09:00:00" --end "2026-01-31 10:00:00" [--process codesign]...
scripts/triage.sh processes
```

`scripts/bundle.sh` signs with the first identity it finds: `$SHADES_SIGN_IDENTITY` if you set it, then your Apple Development or Developer ID Application certificate, then "Shades Dev", then ad hoc with a warning. [Install](../README.md#install) says why the certificate matters. To remove "Shades Dev", run `security delete-identity -c "Shades Dev" ~/Library/Keychains/login.keychain-db`.

`scripts/triage.sh` reads only the processes [kittens.md](kittens.md) lists, and works for an agent only once its sandbox lets that one script out.
