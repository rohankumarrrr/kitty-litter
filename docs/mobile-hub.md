# Always-On Mobile Hub

The Always-On Mobile Hub (`hub/`) lets you keep using The Kitty Litter on your phone even when your Mac's lid is closed. It runs 24/7 on a Linux server alongside headless [T3 Code](https://t3.codes) using Node.js 22+ and zero runtime npm dependencies.

## How it works

The hub runs in two modes and switches between them automatically without dropping your phone's open stream:

1. **Mac-Awake Proxy Mode.** While `Shades.app` on your Mac holds an authenticated WebSocket connection to `GET /bridge`, every phone request (`/events`, `/act`, `/file`, `/voice`, `/workspace-file`, `/search`, `/pair`, `/push`, `/hello`) proxies transparently to your Mac. The Mac also syncs static assets (`/`, `/app.js`, `/app.css`, `/manifest.json`, `/sw.js`, `/icon.png`, `/cat/*`), paired phone key hashes, the VAPID signing key and push subscriptions, and a privacy-filtered snapshot of your kittens, threads, backlogs, Waiting on you, Ideas, and Mac routines. The snapshot goes over whole once per connection, and after that only what changed goes ([below](#the-snapshot-whole-once-then-only-what-changed)). Everything synced is saved atomically under `--state-dir` (`0700` directory, `0600` files) so the hub keeps working across restarts even if the Mac is already asleep.
2. **Standby-Live Mode.** When the Mac sends `mac_sleeping`, disconnects, or misses heartbeat pings, the hub keeps every open phone SSE stream alive and immediately emits a Standby-Live `PhoneView`:
   - Sets `macAsleep: true` and `macNotice: "Mac asleep · server kittens active"`.
   - Connects directly to your local server T3 Code over Effect-RPC v2 (`/ws?orchestrationProtocol=2`) for live server kittens, server threads, transcripts, working steps, approvals, questions, `shades-request` cards, and server routines.
   - Reads a server thread's words from T3 again at once when you open it or write in it, or a run in it starts or ends, and otherwise looks no more than every 5 seconds. A look that finds more than one read holds is followed at once by a read of the whole thread. A thread open on a phone is read as it works. One nobody has open is read again only once its run is over, if the hub had read it before. Whichever copy has the newest words shows, the hub's own or the one the Mac last sent, so a reply you've seen never goes back to an older one.
   - T3 answers with only a thread's latest 75 or so rows, commands included, so opening a thread reads the whole of it once, and each read after that adds to what the hub has. They're joined by the number T3 gave each row as it stored it, never by date, since T3 dates a reply from its first word and stores it later, after anything you wrote meanwhile. The hub reads the whole thread again when more rows came than one read holds, or when newer rows left behind a reply it had only the start of. Until it has the whole, a run whose message it hasn't read shows its words on their own, never in place of the reply before, what the Mac last sent shows above the latest words, and a reply the Mac saw only partway makes way for the one its run went on to. T3 also adds each question and approval still waiting, and each stop, however old, and the hub never takes one of those for the start of the latest rows. A read of the whole thread also has runs you took back and messages still waiting for their turn, and the hub leaves both out, as T3's shorter answer does. Of a step, only its kind and its times are kept, never what a command said, and no plan or to-do list is.
   - Reads at most 4 threads at once to keep them fresh. A read after you write, or for a push, comes on top of those. After T3 refuses a read, the hub waits twice as long before each new try, up to 5 minutes. What it reads stays in its memory, never on its disk, and only while a phone is paired, T3 lists the thread and, with the Mac awake, the Mac hasn't said its words may not be read.
   - Shows a request a run ended on as a card, unless the Mac had already listed that run as over: then only the Mac's own card for it shows. A request the Mac heard of but hadn't filed when it fell asleep waits until it wakes. The Mac leaves a private thread's cards out of what it sends, so a request in one whose run it had listed as over has no card until it wakes, though its words still show in the thread.
   - Serves cached Mac threads, backlogs, Waiting on you, and Ideas read-only so you can still read everything as normal.
   - Marks Mac routines (`machine: "mac"`) as `text: "offline"` with `detail: "Paused · Mac asleep · Mac"`, while server routines (`machine: "server"`) stay live and controllable (pause/resume and Run now).
   - Marks Mac-only kittens (`runsOn !== "server"`, or any with `seesScreen: false`, which [always start on your Mac](kittens.md#where-a-thread-starts)) with `state: "Mac asleep"` and `dot: "offline"` on Home and disables their composer with `Paused · Mac asleep`.
   - Runs a text-only Shades router on the server for the `shades` channel, routing `@kitten` mentions and server work directly to local T3 and telling you plainly when an ask belongs to a paused Mac-only kitten or thread. A correction goes, in your words, to each kitten it corrects, as on the Mac, whatever else you asked and whether or not the rest could be sent. When one can't be reached until the Mac wakes, or nobody can tell whether it got there, Shades says so. The router can't look at a file, so an answer to a message with one says it wasn't looked at, and the box takes files only with your screen allowed on the server.
   - Shows days and times in your Mac's time zone, which the Mac sends, or the server's until it has.
   - Sends RFC 8291 (`aes128gcm`) + RFC 8292 (VAPID ES256) Web Push notifications when a server thread needs approval/answer or finishes while the Mac is asleep. Each says only who and what kind, as the Mac's own do: the kitten's name, or "An agent" when no kitten owns the thread, and never the thread's title, since your phone can show it on the lock screen. A subagent or a side chat goes by the kitten whose thread it's part of. It says when one needs you and not when it finishes, and the same goes for a helper an agent started that you haven't written to, since it reports to that agent. When any run but a subagent's or a side chat's ends with a card for you, it says someone needs a decision, whoever the run reports to, and a kitten's run that fails says the same. It says so for each approval and question, however many one run has, also when it came up while T3 was out of reach. The thread that runs the front door never pushes. Each push keeps to the setting you gave its channel on the Mac: muted, only what needs you, or nothing. In Lockdown only the kitten you locked to gets through.
   - Returns `503 {"error":"unavailable"}` on `POST /voice` while the Mac is asleep.
   - Records read marks, cards you answered or dismissed, server Shades routes, and new push subscriptions into `reconcile.json` and sends them back to `Shades.app` when the Mac wakes and reconnects.

In both modes the hub packs the phone's stream the way the Mac does, as [kittens.md](kittens.md#on-your-phone) describes: each row, each ping, a place's title and the line under it on its own, and within a row, its title, answer, context, what it's working on and its latest reply. A view of many pieces still goes out in one write.

## Security boundaries

- **Exact phone HTTP contract.** Every response carries `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `X-Frame-Options: DENY`, and the strict `Content-Security-Policy` matching `PhoneServer.swift`. JSON POST routes require `X-Shades: 1` and `Content-Type: application/json`. Static assets support `ETag` / `304 Not Modified` and `gzip`.
- **Timing-safe auth and instant revocation.** Paired phone tokens are verified by timing-safe comparison of SHA-256 hashes (`Authorization: Bearer <token>`). When `auth_sync` removes a phone's key hash, any open `/events` stream using that token is closed immediately. An `auth_sync` with no phones left also throws away push addresses the hub was holding for the Mac, and the hub turns away a phone that was partway through sending something. [Turning the phone page off](#what-the-hub-forgets-and-when) takes everything else too. The Mac bridge at `GET /bridge` requires a dedicated 32-byte base64url token stored at `<state-dir>/bridge-token` (`0600`).
- **Router isolation and screen boundaries.** The server-side Shades router prepares `<state-dir>/router/.claude/settings.json` with `RouterBlock`'s exact WebSearch-only rules (denying `Bash`, `Read`, `Edit`, `Write`, `Glob`, `Grep`, `NotebookEdit`, `Monitor`, and `mcp__t3-code`, plus a `PreToolUse` hook allowing only `WebSearch` and `ToolSearch`). When Claude hits its usage limit, the front door switches to `fallbackModel` (`antigravity` / `gemini-4-neon`) in `approval-required` mode with the off-Claude tool-limit reminder. What a thread last said goes on the router's roster only when the Mac's snapshot has a whole list of `privateFolders`, even an empty one, and neither the thread's folder on the server nor the one the Mac listed it in is private. The Mac sends no list when you haven't set one or it can't be read, so then the router gets titles and no last words. A thread whose words the Mac left out gives none. The Mac also answers for each thread it lists, as `mayBeRead`, and names the projects on the server that may be read, including those with no thread left in them, as `readableServerFolders`: each one's folder, its repositories and any other folders it works in. Any answer but yes is a no, and a thread on the server, new ones included, gives its last words only while its project is one of those and still has the same folder, repositories and other folders, its worktree's path has no private folder's name in it below the server account's home folder, and a kitten owns it or the Mac sent its words. From an app that doesn't answer yet, the hub reads no thread's words while the list has folders in it. With an empty list, it reads a thread whose words the Mac sent while the same kitten, or still no kitten, owns it, and any other only if a kitten the Mac sent owns it. Here a title makes a thread a kitten's only with the name in the kitten's own capitals, as on the Mac. Titles still show, and delegated/internal helper threads stay off the roster. Attached files follow `serverSendsScreen` (off by default) and conservative kitten-union + lineage checks, so a thread takes a file only when the hub can follow it back to one you started, nothing on the way belongs to a kitten that doesn't take files, and its mode takes your screen on the Mac. The hub tells whose folder it is by its repository, and the only ones it knows your Mac has are those of your kittens' folders and projects. A thread in any other folder takes no file while your Mac sleeps, nor does one in a repository the server has twice, or one that came from either. Nor does any thread here while a kitten that doesn't take files has a folder with no repository. The box says so in its hint, "Reply… no files here", or "no files now" for a kitten's channel, and a message to Shades that went on without its file says that on its card.
- **Lockdown.** The Mac's snapshot says when Lockdown is on, and it holds while the Mac sleeps. What you send Shades goes straight to that kitten, @ or not, and carries on in the thread the Mac had pinned, or in one the hub starts for it when there's none or it's gone. The Mac doesn't pin the one the hub started when it wakes. A message whose file that kitten or thread can't take isn't sent at all, and one still waiting its turn when you turn Lockdown off is held. A kitten that only runs on your Mac waits for it to wake.
- **What an approval shows.** The command or file it's for, every line of it, once the hub has read it. When all it can read is the agent's reason, it says "Run a command" or "Change some files" instead. A request for more permissions, or a tool's question, shows its own words. T3 keeps a command or a file apart from the request itself, so while the hub can't read that part, as when the agent never stored it, the card takes only `Ignore`. To run a command, change a file or read one, it needs the command, the file or T3's own prompt. A tool's name alone, as in "Run: Terminal", isn't enough.
- **Letters that don't show.** A letter you couldn't see, such as a zero-width space or one that turns text around, shows as its code, like `\u{200b}`, wherever a card shows words. `hub/src/hidden.mjs` is the hub's one list of them, and `hub/test/hidden-letters.json` holds it and the Mac's to the same letters.
- **How a request is read.** A block in a reply is read in `hub/src/requests.mjs` the way `ChangeRequest.swift` reads it: the same fences, limits, spaces and "…", and the same blocks refused, such as one with a key twice or a letter that doesn't show. `hub/test/request-blocks.json` holds both to the same answers, so one block is never two requests. An idea is known by its words whatever their capitals and punctuation, and a long one by its opening words, so one taken back or raised again is matched as the Mac matches it. `hub/test/idea-fingerprints.json` holds both to that.
- **No settings edits on the hub.** While the Mac sleeps, a settings-file `change` card takes only `Ignore`. `Allow` and `Deny` wait for the Mac. A `choose` or `idea` block about one makes no card, by the same list of names the Mac uses, and an `ask` naming settings files makes no card on the hub either, so it waits for your Mac.
- **Workspace file validation.** `POST /workspace-file` rejects absolute paths, `~`, `..`, dotfiles, and unsupported extensions, checks that the thread belongs to a kitten and referenced the path in a reply, refuses truncated `projects.readFile` responses, bounds PDF downloads to 25 MiB while streaming, verifies `%PDF-` headers, and serves downloads with `Content-Security-Policy: default-src 'none'; sandbox` and `Content-Disposition: attachment`.
- **Origin pinning.** Local T3 uploads and asset fetches verify that every signed `relativeUrl` stays on the configured `--t3-origin` and never follow redirects.
- **Minimal `/healthz`.** `GET /healthz` returns only `{ok, macAwake, t3Connected, cachedSnapshotAt, version}` and never exposes tokens, paths, or private thread data.

## One answer to one request

You can answer the same card on your Mac and on your phone, either can lose its connection partway, and either can be asleep. A request still takes one answer, because both sides give it the same ID and T3's own copy of the thread says whether that ID has been used.

- **The ID** is `shades-answer:<run that asked>:<mark>`. The mark is the first 32 hex characters of a SHA-256 over the thread, the kind of request and its words with each run of spaces as one, so a request asked again in a later run is still known, and one whose words have changed is a new one. A settings request's mark covers the file and both sides of the change. `hub/src/answers.mjs` and `AnswerID.swift` build it, and `hub/test/answer-ids.json` holds both to the same IDs. `hub/test/answer-notes.json` does the same for the words each button sends a thread, since those words are how either side tells which button an answer was. A thread that asks again with the same words in a later run has made a new request, so an old answer never counts for it.
- **What the card showed.** Every card with a button carries `shown`, a hash of everything on it that your decision rests on: an ask's words and reason, a choice's question, options and what each does, an idea's reason and size, a settings change's file, both sides and warnings, an approval's words, a question's parts, and what Shades said about any of them. A question's parts go in with each one's key, its options and what each sends, so two forms never share one. `hub/test/shown-cards.json` holds the Mac and the hub to the same hash for the same card. A press sends it back in `/act`. The Mac and the hub each refuse a press whose `shown` is missing or isn't the card's as it is now: nothing is sent, `/act` answers 409, and the page draws the card as it is now. They look again after every wait, right before each try. The Mac makes its own in `ShownCard.swift` and sends it with each card in `waiting`, and the hub passes it on for a card of the Mac's that hasn't changed and makes one in `hub/src/cards.mjs` for the rest. `reconcile` gives it back to the Mac, so a card you handled on your phone goes only if it still says the same.
- **A page opened before an update** doesn't say `proof=1` when it asks for `/events`, so its cards come without their buttons and say "Close this page and open it again to answer." You can still read them and open their threads. With an app on your Mac from before this, the hub says to update that instead.
- **Before sending**, whichever side you press on reads the whole thread fresh from T3, since a plain read holds only its latest 75 or so rows. If the ID is there, or the same request was answered in a later run, nothing is sent. If it isn't there, what you press now is what's sent, whatever you pressed before, so Deny denies when an earlier Allow never got to T3. If the thread has changed what it asks or taken it back, nothing is sent either, and the card shows it as it is now. Only that whole read decides, never a copy with rows missing, and an answer goes from the hub only when the read shows all of this: it's this thread's, with every list and field T3 always sends; it has the run that asked, that run's finished reply, and in it this very request with the words on the card; every later run has ended and none asks again or takes it back; and it knows the latest and the active run in both T3's list and the Mac's. Each reply has to be there twice and the same, among the thread's rows and its messages, as T3 stores it. If anything is missing, nothing is sent and the card takes only `Ignore`, and says you can answer once your Mac's awake. The Mac holds back too when its read lacks a run T3's list names. The same goes for what's shown: while the Mac has told the hub of a run the hub hasn't read yet, the hub leaves the Mac's cards as the Mac sent them, and doesn't add one from before that run. An approval or a question is read again on its own right before it's answered, since T3 can fill in what it's for after it first shows. Its card is made again from only what was just read. If any of it is missing, refused or late, `/act` answers 503 and nothing is sent. `answerRequest` and `answerCard` in `hub/src/t3.mjs` are the only two ways an answer leaves the hub, and each does that read itself and sends only what it was given for it.
- **Sending** uses the ID as both `messageId` and `commandId`, so T3 takes a repeat as the same message. See [t3-integration.md](t3-integration.md#answering-a-request-once) for what happens when T3 refuses one.
- **After sending**, the thread is read again, and the first answer in it is the one that counts. If the thread can't be read, or the read doesn't show the answer yet, the card stays and nothing is called answered.
- **When another answer got there first**, you're told which one stands: the cat, the card in the window and the phone all name the button, such as “Allow”. The phone's stream carries only the button's own value, never words, and `/act` answers 409 with it as `stood`. If neither side can tell which button it was, they say only that your first answer stands.
- **When an answer's run isn't known**, it's taken for neither older nor newer than the card. The card shows and takes only `Ignore`.
- **Ignore on the hub** is kept with the words the card showed, so if the thread changes them the card shows again with its new ones.
- **What your button sends** can differ from its label on a question, since an agent may give an option a value of its own. The Mac and the hub both show the label, send the value, and put both in `shown`.
- **When an answer's fate isn't known**, such as a connection lost before T3 replied, the card stays. Pressing either button again reads the thread first, so it's never sent blindly.
- **When threads share a settings card**, each has its own ID, from its own run, and hears the answer under that. A card the first thread takes back goes on as the next one's.
- **When it can't be told whether a thread still waits**, as for a card from before this that doesn't know its run, nothing is sent, nothing is called answered, and you're told to open the thread.
- **When T3 refuses an answer**, the number of the refused try is saved, in the Mac's inbox and in the hub's `reconcile.json`, so your next press is a new command even after a restart.
- **When the Mac wakes**, `reconcile` gives it the `request` ID of each card you answered. It takes the card away and keeps the ID for 28 days, so nothing files that request again. The Mac also finds answers in the threads it reads, in case the hub never got to tell it.
- **When the Mac sleeps**, `waiting.settled` in its snapshot tells the hub which requests, approvals and questions you've already answered or dismissed there. It holds IDs only, and only for server threads the hub may already know of. The hub makes no card from a run the Mac had listed as over, or from any before it, since the Mac's own list says what's left of those.
- **A request read from plain words** takes only `Ignore` on the hub, since only the Mac knows what Shades read. Answer it on your Mac, or in the thread.
- **When one side can't match a request**, the card shows and takes only `Ignore`. That's so for every request card while the hub's last word from the Mac came from an app too old to send `waiting.settled`, and for a Mac's card the hub can't find in the whole thread. A Mac that hears from an older hub, which names no `request`, takes away only a card whose own ID it knows.

A subagent's approval or question shows under the thread it's part of, as on the Mac, and your answer goes to the subagent.

With the Mac asleep, nothing can take an answer for a thread on the Mac. Its approvals, asks and settings requests offer only `Ignore`, its questions and choices can only be read, and each says "Your Mac's asleep. You can answer this once it's awake."

`hub/test/answer-orders.test.mjs` tries every order of pressing on the phone and the Mac, lost messages and replies, refusals, restarts, sleep, wake, new runs and words that change against the hub's own code. `ANSWER_ORDERS_DEPTH=4` goes one step further than the usual 3. `hub/test/good-reads.test.mjs` starts from a good read for each kind of card, then drops or spoils every part of it in turn, makes it older than T3's list, and adds later runs, and nothing may be sent unless the read is still good. `AnswerOnceModelTests` does the same as the first on the Mac's side, `SharedCardModelTests` for threads that share a card, and `hub/test/standby-cards.test.mjs` runs the whole hub over real sockets with a stand-in Mac, T3 and phone.

## Bridge protocol (`GET /bridge`)

Authenticated WebSocket endpoint (`Authorization: Bearer <bridge-token>`, single active Mac connection):

| Direction | `type` | Purpose |
| --- | --- | --- |
| Mac → Hub | `assets_sync` | Sync static mobile web assets (`/`, `/app.js`, `/app.css`, `/manifest.json`, `/sw.js`, `/icon.png`, `/cat/*`) |
| Mac → Hub | `auth_sync` | Sync paired phone SHA-256 key hashes, VAPID private/public key, and push subscriptions. With `forgetEverything: true`, have the hub forget all it was told |
| Mac → Hub | `snapshot_sync` | Sync the whole privacy-filtered Mac snapshot (kittens, Mac threads, Mac schedules, Waiting on you, Ideas, backlogs, usage line), with an `epoch` and `revision` 0 |
| Mac → Hub | `snapshot_delta` | What changed since the revision in `base`: other keys `set` and `unset`, `listed` rows set and gone, and `threads` set, with only their changed messages, and gone. Sent only to a hub that says it takes them |
| Mac → Hub | `mac_sleeping` / `mac_awake` | Trigger immediate transition to Standby-Live mode before the Mac sleeps, or restore Mac-Awake mode on a cancelled sleep |
| Mac → Hub | `http_res` | Response for a multiplexed `http_req` |
| Mac → Hub | `sse_event` / `sse_end` | Live `PhoneView` SSE event or stream end for a proxied phone watcher |
| Mac → Hub | `reconcile_ack` | Acknowledge applied standby reconcile action IDs |
| Hub → Mac | `http_req` | Proxy an incoming phone HTTP request while the Mac is awake |
| Hub → Mac | `sse_open` / `sse_close` | Open or close a proxied phone SSE watcher. `proof` says whether its page sends back what a card showed |
| Hub → Mac | `snapshot_wanted` | The last `snapshot_delta` didn't fit what the hub holds, so send a whole snapshot |
| Hub → Mac | `reconcile` | Deliver queued actions taken while the Mac slept (read marks, Shades routes, cleared items, push subscriptions). Clear names the rows it took, so one that has said something newer since stays |
| Both | `ping` / `pong` | Keepalive heartbeat (10 s interval, 25 s timeout). A `pong` returns its `ping`'s `ts`, so the Mac knows which one was answered, and the hub's says what it takes: `accepts: ["snapshot_delta"]`. After an `auth_sync` that asked it to forget, it also says whether it has: `forgotten` |

Any bytes from the Mac keep the heartbeat happy on the hub's side, not only whole messages, so a big snapshot can take as long as a slow link needs. A Mac that goes silent for more than 25 seconds is still let go, partway through a frame or not.

The hub holds the chunks of a frame as they arrive and joins them once, when the whole frame is there, so reading a snapshot costs what its size does however many chunks it came in. Small chunks are packed together as they come. A frame over 80 MiB is refused as soon as its header says so.

### The snapshot, whole once, then only what changed

- **Whole first.** Every connection starts with a whole `snapshot_sync` under a new `epoch`. After that the Mac compares what it last sent with what's there now and sends the difference as a `snapshot_delta`, numbered one after another. Nothing changed means nothing sent.
- **Old and new work together.** The Mac sends a `snapshot_delta` only if this connection's `pong` said the hub takes them. An older hub gets whole snapshots, as before, and an older Mac's whole snapshots are taken as before. A newer Mac's delta with a part this hub doesn't know is refused whole rather than used in part, and the hub asks for a whole snapshot.
- **What's gone is worked out, never announced.** A thread, row or message is gone when it was in what was last sent and isn't in what's there now. So a thread that turns private, stays on the Mac, is archived or drops off the list loses its words whatever made it go. Every word sent is stripped of `<screen>` blocks and `captures/` paths then and there, and the hub still runs `sanitizeSnapshot` on the result.
- **Answers about privacy travel with the thread.** Whether a model may read a thread, `mayBeRead`, is part of its `listed` row, and a row is always sent whole. So an answer that changes sends the row again, and one that goes, such as when the list of private folders can't be read, leaves a row with no answer, which counts as private. Which server folders may be read, the private folders, Lockdown and the requests you've dealt with (`waiting.settled`) are sent whole whenever any of them changes.
- **A delta is the Mac speaking**, as a whole snapshot is: what the hub had read from T3 before it no longer wins over the Mac's words. The hub also lets go of an answer the Mac took from it, once that delta is on its disk. One that can't be saved lets go of nothing, so a crash never brings that card back.
- **A delta that doesn't fit** is used in no part. The hub forgets every thread, message and report it holds, in memory and on its disk, since it can't tell which should have gone, and asks for a whole one with `snapshot_wanted`. That's another epoch, a missed revision, a message count that's off, a range of messages that overlaps the one before it, goes backwards or runs past the end, more than 200 messages in a thread, a part the hub doesn't know, or anything else malformed, even one that makes the hub throw. It's also any delta once those since the last whole snapshot add up to more than one frame may hold, 80 MiB. The Mac sends at most 80 messages a thread, always in ranges that go forward, so a thread it did send always fits. The hub keeps your settings, Lockdown and which requests you've dealt with. The Mac answers at once. If it sleeps or drops first, the phone shows none of the Mac's threads until the Mac is back. Until then, no thread on the server may be read by a model, and a card takes only `Ignore`.
- **One at a time.** The Mac sends a `ping` behind each snapshot, and holds the next one until its `pong` is back. On a slow link, changes wait and then go together as one, the newest.
- **When it's written to disk.** At once, unless everything in the delta is on this list, which can wait up to 5 minutes:
  - A new thread on the Mac, message, routine or cat's route, with nothing gone or changed beside it.
  - New wording of a reply that was still being written, its last wording included, with the files its words name and when it was said. Anything else about it, such as an error that clears or a picture's name, is written at once.
  - How a thread is doing: its status, runs, times, pull request, and whether you've written in it. For a thread on the server, which run the Mac has heard of and whether it's over is written at once, since the hub's own cards count on it.
  - Which threads are unread, and usage going up or down.

  So a row that keeps its id but loses or changes its words is written as soon as a row that goes: a cat's answer, a routine, a thread's title or owner, whether it may be read, a finished message's text, failure or files, and usage that's gone. So is everything that waits on you, with the requests you've dealt with and Lockdown, and so are kittens, settings, backlogs and private folders, whatever changed. A whole snapshot is always written at once, and whatever's waiting is written when the Mac sleeps or drops, or the hub stops. If a write fails, the hub writes the settings, Lockdown and the requests you've dealt with over the old file, with no words, so what was taken away goes and what holds agents back stays. If even that fails, it removes the old file and writes again at once in the room that made. Whatever's still missing is tried again within 5 minutes.
- **What a crash can lose.** With the Mac asleep, nothing from the snapshot, since it was written as the Mac went to sleep. With the Mac awake, up to 5 minutes of what's on that list, which the Mac's next whole snapshot brings back. Besides an older usage figure, the only words the disk can still hold after the Mac changed them are the earlier wording of a reply that was still being written. A hub that doesn't know how you want agents to run, as when it lost its file, has them ask first.
- **What it costs.** Each write is the whole file, so a busy hour writes twice for each report or question, once as it comes and once as you answer it, once for each answer from the cat and each thread that's named or goes, twice for each routine that runs and each run on the server, and otherwise at most every 5 minutes.

### What the hub forgets, and when

- **The phone page is turned off.** The Mac sends an empty `snapshot_sync`, then an `auth_sync` with `forgetEverything: true`, then a `ping`. The hub lets go of the phones' keys and push addresses, everything your threads say, what the phone did that the Mac hasn't taken yet, and files a phone sent, in memory and on its disk. It says `forgotten: true` on that `ping`'s `pong` only once its old files are gone. If its disk won't let go, it says `false`, and the Mac asks again at the next heartbeat. The Mac keeps asking, across drops, sleep and a restart, and at every start with the page off. Until the hub says so, the self-check says it hasn't, as advice. A hub too old to say `forgotten` never counts as done, so it's asked again once it's updated. What you last did on the phone still reaches the Mac first. A copy of the app with no bridge token never asks, and neither does one that couldn't read whether the phone page is on.
- **No phone is paired.** The Mac sends only your settings, kittens, Lockdown, private folders and the requests you've dealt with, and nothing your threads say. So when the last phone goes, the next delta takes every word away, and the first one to pair gets them all. With one of two phones gone, its key and push address go, and the other loses nothing.
- **A thread stops being shown.** When the Mac stops listing it, it's gone from the next delta, and from the hub's memory and disk at once. While the Mac sleeps, a thread on the server goes as soon as T3 says it was archived or removed. If T3 is out of reach just then, it goes once the Mac is back.
- **What's never touched.** Only the hub's own copies go. T3's threads and everything on the Mac stay as they are.

## Running on Linux with systemd and Tailscale Serve

Requirements: Node.js 22+ and headless T3 Code running locally (default `http://127.0.0.1:3773`).

### CLI options

```bash
node hub/bin/shades-hub.mjs \
  --host 127.0.0.1 \
  --port 4798 \
  --state-dir ~/.local/state/shades-hub \
  --t3-origin http://127.0.0.1:3773 \
  --t3-bin t3 \
  --kittens-dir ~/kittens
```

Every option also accepts an environment variable: `SHADES_HUB_HOST`, `SHADES_HUB_PORT`, `SHADES_HUB_STATE_DIR`, `SHADES_HUB_T3_ORIGIN`, `SHADES_HUB_T3_BIN`, `SHADES_HUB_BRIDGE_TOKEN_FILE`, and `SHADES_HUB_KITTENS_DIR`.

On first start, the hub generates a random 32-byte bridge token at `<state-dir>/bridge-token` (`0600`) and signs in to local T3 via `t3 auth session issue` (storing its session in `<state-dir>/t3-session.json` with `0600` permissions and auto-renewing over HTTP with 7 days left).

### systemd user service

Create `~/.config/systemd/user/shades-hub.service`:

```ini
[Unit]
Description=The Kitty Litter Always-On Mobile Hub
After=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/node /opt/kitty-litter/hub/bin/shades-hub.mjs --host 127.0.0.1 --port 4798
Restart=on-failure
RestartSec=3
Environment=PATH=%h/.local/bin:%h/.t3/bin:/usr/local/bin:/usr/bin:/bin

[Install]
WantedBy=default.target
```

Enable and start it:

```bash
systemctl --user daemon-reload
systemctl --user enable --now shades-hub.service
curl -s http://127.0.0.1:4798/healthz
```

### Tailscale Serve

Expose the loopback hub privately over HTTPS on your tailnet (for example `https://box.example.ts.net:4798`):

```bash
tailscale serve --bg --https=4798 http://127.0.0.1:4798
```

## Connecting your Mac (`Shades.app`)

Point your Mac's copy of The Kitty Litter at the hub's HTTPS URL and bridge token file (or pipe the token on stdin):

```bash
shades --phone-hub https://box.example.ts.net:4798 /path/to/bridge-token
# or:
shades --phone-hub https://box.example.ts.net:4798 --token-file /path/to/bridge-token
# or via stdin:
shades --phone-hub https://box.example.ts.net:4798 < /path/to/bridge-token
# to turn it off again:
shades --phone-hub off
```

`--phone-hub` saves only the HTTPS `phoneHub` address in `settings.json` (which the running app never overwrites) and stores the bridge token in the login Keychain under `dev.shades.phone-hub` (`.trial` for non-installed builds). It rejects non-HTTPS URLs and never stores the token in `settings.json`.

With `phone` off and `phoneHub` configured, the app connects only to have the hub [forget everything](#what-the-hub-forgets-and-when), sends nothing about your threads, and disconnects once the hub says it has.

When `phone` and `phoneHub` are both configured:

- `Shades.app` connects outbound over `wss://<hub>/bridge` with `Authorization: Bearer <bridge-token>`, refusing HTTP redirects, isolating each attempt in its own ephemeral `URLSession` (invalidated on close) driven by generation-tagged callbacks through `PhoneHubLifecycle` so a dropped `URLSessionWebSocketTask` completion handler can never wedge the bridge, reconnecting with exponential backoff (0.5 s to 30 s, capped at 2 s during initial post-wake retries), and keeping a 10 s / 25 s heartbeat.
- On connect and state changes it syncs static mobile assets (`assets_sync`), paired phone key hashes and Web Push VAPID keys/subscriptions (`auth_sync`), and a debounced privacy-filtered snapshot (`snapshot_sync` once, then a `snapshot_delta` when something changed) that excludes `PhonePlace.staysOnMac` desktop talks, redacts `privateFolders` transcripts, says of each thread and server folder whether its words may go to a model, sends only the Mac routines a kitten owns with only what the phone shows of them, strips `<screen>` blocks and `captures/` paths in linear time, and omits checklist step words.
- On macOS `willSleepNotification` it sends any change still waiting and then `mac_sleeping` immediately, with nothing after it, so open phones switch to Standby-Live (`Paused · Mac asleep`) in under a second, and pauses reconnect attempts during DarkWakes while asleep. On `didWakeNotification` it unconditionally tears down any stale pre-sleep or wedged socket and its `URLSession`, resets backoff, reconnects immediately (retrying right away via `NWPathMonitor` as Wi-Fi and Tailscale interfaces come back up), sends `mac_awake` + fresh sync frames, and applies any queued `reconcile` actions before returning `reconcile_ack`.
- The pairing card displays the hub's permanent HTTPS address while local `TailscaleServe` continues as fallback, and `health.json` refreshes automatically (non-blocking, without waiting on the server) whenever hub connectivity changes, reporting an advice-only `phone hub` finding that never makes `ok` false.

## Testing

```bash
node --test hub/test/*.test.mjs
swift test --filter PhoneHubTests
swift test --filter PhoneHubWakeModelTests
swift test --filter PhoneHubDelta
swift test --filter PhoneHubRealHubTests
```

`PhoneHubDeltaModelTests` tries every order of changes, a thread turning private, drops, reconnects, a hub crash, sleep and wake on the Mac's real encoder and the hub's real `delta.mjs`. `hub/test/snapshot-delta.test.mjs` does the same on the real bridge, state and disk. Both ask `hub/test/left-behind.mjs` what's still on the disk that the Mac has taken away or reworded, which compares every row's words and not only its id. Both run on the same made-up scenes: `PhoneHubDeltaTests` fails when `hub/test/fixtures/snapshot-frames.json` isn't what the Mac sends, and says where the new one is. The hub's other every-order tests, `answer-orders` and `transcript-orders`, hear from a stand-in Mac that sends deltas too, `hub/test/mac-frames.mjs`, and `snapshot-delta.test.mjs` fails if it sends anything the real Mac wouldn't for any two of those scenes.

`hub/test/forgetting.test.mjs` checks what's left in the hub's memory and in every file under its state folder after the phone page is turned off, a phone is removed, a thread is archived, removed or turned private, or a write fails.

`PhoneHubRealHubTests` runs the Mac's real client against a real hub process on 200 made-up threads, counts what's sent, kills the hub partway and reads the file it left. Then it gives a second, new hub the whole snapshot and compares the two hubs' files key by key. `hub/test/hub-process.test.mjs` does the same from the hub's side over a real socket, then starts the hub again and tries to press an Allow the Mac had taken back, or that you'd dealt with there.
