# Talking to T3 Code

The Kitty Litter runs every agent through [T3 Code](https://t3.codes), a local app with a server inside. There's no public API for this. Everything below was read from the app's own bundle and checked against the running server, version 0.1.6, orchestration protocol 2. A headless 0.1.13 on Linux answers the same protocol 2 at `/.well-known/t3/environment`.

All wire formats live in `Sources/ShadesT3/T3Wire.swift`, so a T3 update should only ever mean changing that one file. When T3 updates, run the probes in `Sources/Probes/T3`.

## How it connects

One WebSocket does nearly everything, because approvals and live streaming need it anyway. Uploads and two startup checks use plain HTTP.

1. **Find the server.** Read `<home>/userdata/server-runtime.json` for `origin`. `<home>` is `$T3CODE_HOME` or `~/.t3`. The port is never assumed, and the file is read again on every reconnect, because T3 can come back on another port.
2. **Check the version.** `GET /.well-known/t3/environment` needs no sign-in and gives `orchestrationProtocolVersion`, `serverVersion` and `environmentId`. Anything but protocol 2 stops here with a clear message.
3. **Sign in.** See below.
4. **Open the socket.** `GET /ws?orchestrationProtocol=2` with `Authorization: Bearer <token>`. Without the query item the server answers 426.

If T3 goes away, the client keeps trying, and backs off to one try every 5 seconds. Something sent while T3 is down, such as a reply or a launch, tries straight away and fails fast with "I can't reach T3 Code. Open it and try again." If a try was already going, it gets one of its own after that, since the one going may have started before T3 came back. A lookup, such as reading a thread, fails at once and leaves the next try where it was. Messages says the same while it can't read. When T3 returns, subscriptions are sent again: the thread list takes a fresh snapshot, and a running turn resumes after the last event it saw.

## Sign-in

```
t3 auth session issue --scope orchestration:read --scope orchestration:operate --scope filesystem:read --scope diagnostics:read --ttl 30d --label Shades --json
```

This is T3's documented way to sign in a headless client. It needs no clicks, because anyone who can run it as this user already has this access. It usually takes about 0.8 s, though right after an install it has taken around 40 seconds, and it happens on the first run of each build and when renewing. `filesystem:read` is only for a picture a reply points at in its thread's folder, which `assets.createUrl` won't hand out without it. `diagnostics:read` is only for the usage page, since `server.getUsageSummary` won't add up token use without it. A saved session missing either isn't usable, so the first launch that wants it signs in again and revokes the old one.

Only this Mac's own session asks for `diagnostics:read`. Your server's session doesn't, and neither does the phone hub's, whose token is saved where kittens on your server can read it: the phone gets the totals this Mac already added up, in its snapshot. `UsageScopeTests` fails any other place that names the scope.

- The token goes in the login Keychain under service `dev.shades.t3-session`, with the session ID as the account. It's never logged or written anywhere else.
- Only the installed app, at `/Applications/Shades.app` where `scripts/install.sh` puts it, uses that service. Any other copy, built from source as `swift run shades` makes, bundled elsewhere by `scripts/bundle.sh`, or trying a flow out with `--ask`, `--hand-off` or `--fix`, keeps its sign-in under `dev.shades.t3-session.trial` and shows up as "Shades trial", so it can never save a sign-in where the app looks, or revoke the app's as one an older build left. Several such copies can run at once without being able to read each other's sign-ins, so one never revokes a sign-in there it can't read, since another copy may still be using it. Those stay in T3's list until they run out. Such a copy keeps to itself the way one trying a flow out does: phone keys in memory, so it can't replace the app's, no phone page on your tailnet, no notifications, an inbox that's never read from or written to `inbox.json`, and no `health.json`, which is what `scripts/install.sh` waits for from the installed app. It reads and saves the same `settings.json` as the app, apart from whether your phone page is on, which it leaves as it was. A copy trying a flow out doesn't write `settings.json` either, so `--lockdown`, which pins its asks to a kitten as Lockdown does, lasts only for that run. `probe-t3` and `--channels-check` sign in only for as long as they run, and sign out.
- A saved token is checked with `GET /api/auth/session` on each connect. Its `scopes` lists only T3's older scopes, so the check reads `permissions`, which lists them all, `filesystem:read` included. `probe-t3 keychain` shows a second launch reusing the first one's session.
- With 7 days left, the client signs in again and revokes the old session. If the server answers 401 on reconnect, or to the saved token at launch, as it does once a session's been revoked, it does the same.
- The session shows up as "Shades" in T3's list of connections.

### Why not MCP?

MCP's OAuth flow needs a person to approve it on the `/connect-agent` page, its sessions are only good for `/mcp`, and MCP deliberately can't answer permission requests. The Kitty Litter has to answer them, so it needs this surface anyway. A session with a subject of `mcp-client` is refused everywhere except `/mcp`, and pretending to be one would dodge that approval step, so The Kitty Litter doesn't.

### The Keychain and rebuilds

Keychain items belong to the signed code that made them. The stores add them with macOS's default access, which lets only the app itself read them without asking, matched by its identifier and certificate, and macOS also gives each item a partition list. For an app signed with a Team ID, as `scripts/bundle.sh` signs it with an Apple Development certificate when there is one, that list names the team, so the next build signed by the team reads the session without a dialog, and other apps of the team would still be asked. For an app signed without one, as the self-signed certificate from `scripts/make-dev-cert.sh` signs it, the list names only the exact binary that made it, by its hash. So each new build can't read the last one's item, even signed with the same certificate, and signs in again. Nothing in the stores changes with the signature: the same `SecItemAdd` gets whichever partition the build's signature calls for.

Moving onto a team signs in once more, since the first build signed by the team can't read what a build without one saved. After that, installs keep the session. So once a team-signed copy is installed, `scripts/install.sh` refuses a build that isn't signed by the same team unless you pass `--change-team`, and the self-check's `signature` finding says when a build has no team.

Without a team, macOS would normally ask about that with a dialog on every rebuild, so the store turns prompts off. An unreadable item means signing in again, with no dialog, and the installed app revokes the last build's session. A new sign-in only ever deletes an item its own run saved. Another build's item, readable or not, stays behind, harmless, until something signed like that build removes it, or you delete it in Keychain Access.

A few things learned the hard way:

- **Never change or delete another build's item.** Changing an attribute on one shows a dialog even with `SecKeychainSetUserInteractionAllowed(false)`, and so does deleting one this build can read, and the call waits until the dialog's answered. That held a whole launch once: a new scope made the saved sign-in unusable, so the first launch of the new build signed in again and deleted the one the last build had saved. Reading and listing attributes don't. `T3AuthTests` covers a launch over items earlier builds left. The phone's keys follow the same rule, on the main thread, where a dialog would hold the whole app: each change is an item of its own, the newest one that can be read counts, saving what's already there touches nothing, a phone coming back with the subscription it already has saves nothing, whatever order its JSON came in, and only items this run saved are deleted. `PhoneKeychainTests` covers that.
- **Nothing waits on signing in for good.** The self-check gives T3 10 seconds to answer, then writes `health.json` anyway, since `scripts/install.sh` rolls back a copy that never reports. If T3 hasn't answered, it says it's still connecting, and writes the report again by itself once T3 does. Only if T3 still hasn't answered two minutes later does it say to answer a Keychain dialog if one's showing, since a Keychain call waiting on its dialog is the one part of signing in with no limit. If T3 was out of reach when the check ran, so its thread list never came, the report says so, and the self-check runs again by itself as soon as T3's first list arrives, so `health.json` doesn't keep a problem that's gone.
- **Take turns with the prompt switch.** `SecKeychainSetUserInteractionAllowed` is process-wide, and at launch the phone's keys load on the main thread while signing in reads T3's off it, so one store turning prompts back on when it finished turned them on in the middle of the other's read. Both go through `KeychainPrompts.off`, which one caller holds at a time. `T3CredentialsTests` covers that.
- **Keychain failures aren't fatal.** Sign-in then only lasts until the app quits, and each launch leaves a session behind until it expires. This was seen once, with error -25293, just after a process was killed in the middle of a dialog. It cleared up by itself within minutes.
- The data protection Keychain isn't an option: it needs an entitlement an open-source build can't have (error -34018).

## A server of your own

The Kitty Litter can sign in to a second T3 Code, on a machine of yours that stays on, such as a Linux box running T3 Code headless on your tailnet. A kitten with [`runsOn: "server"`](kittens.md#what-one-is) starts its threads there when nothing from your screen goes with them, and on this Mac when the server can't be reached. [Where a thread starts](kittens.md#where-a-thread-starts) has the rules.

Tell the app where the server is, then restart it:

```bash
swift run shades --server https://box.example.ts.net 0f8fad5b-d9cb-469f-a165-70867728950e box
swift run shades --server off
```

That's the server's HTTPS address, its T3 environment ID, which `/.well-known/t3/environment` there gives, and the name you'd give `ssh` to reach it. They're kept in `settings.json` as `server`, with `address`, `environmentID` and `signInHost`, and nowhere else. A `server` the app can't read counts as none, and the rest of your settings stay as they are.

- **It's the same client.** The server's T3 answers the same WebSocket, `/api/auth/session` and `/.well-known/t3/environment`, so `T3Backend` talks to either machine. Where the origin and the command line come from is a `T3Machine`: this Mac's are `server-runtime.json` and `~/.t3/bin/t3`, and the server's are the address in settings and `ssh`.
- **Only your server is told anything.** The address has to be `https`. Whatever answers there has to give the environment ID in settings itself before the app sends its sign-in, and the app never follows a redirect while signing in or renewing, so an address that only points at your server gets nothing, and a one-time code can't be sent on to another host.
- **Finding a kitten's project there.** The thread list gives each project's `repositoryIdentity.canonicalKey`, which T3 works out from the folder's git remote. The app reads the key of the kitten's folder from this Mac's T3 and starts the thread in the project on the server with the same key, but only when exactly one project has that key on each machine. So two kittens kept in one repository can't land in each other's project: neither is matched, and both start here. Give each kitten that runs on the server a repository of its own. A kitten with a `project` is matched twice, once for the project its thread starts in and once for its own folder, whose path on the server goes in its prompt.
- **A picture for the server** is uploaded the way one is here: `attachments.createUploadUrl` on the server's own socket, then a `POST` of the bytes to the signed address it gives, which has to be on the server's own origin, same scheme, host and port, with no redirect followed. A ticket that names anywhere else uploads nothing. `probe-t3 server-launch` sends a made-up picture to a test thread there and archives it: 371 KB went up and the thread answered in 5.1 s, in Auto.
- **Each step before a launch on the server has its own time.** Connecting, each upload's ticket and connecting again just before the launch get the 5 seconds the server has to answer. The `POST` gets 5 seconds more and a second for every 25 KB of everything being sent (`ServerWaits.measured`), about half the slowest uplink it's been measured on, where a 350 KB screenshot took 8 seconds to go up while the server answered at once. URLSession waits that long for progress on each upload, and its overall cap covers the time the largest file gets, so neither gives up first, and a `POST` it gives up on counts as too slow to send too. Anything that fails before the launch is sent is a `ServerNotStarted`, which says whether the server didn't answer, what was being sent took too long or the server turned it down, and that's the only thing the app starts the thread on this Mac for. Once the launch is sent, the thread is the server's, so a launch that never answers is never started here too. `probe-t3 server-kitten` with `--image` sends a picture you made the same way, after signing in first, as the running app already is.
- **A kitten's project isn't known for a moment after connecting.** T3 names each project's repository in a second list, about 100 ms after the first. Until it arrives no repository matches, and a thread just starts on this Mac. The client passes its thread list on again when a project changes, so threads already listed are placed then.
- **Both at once.** `BothMachines` is an `AgentBackend` over the two clients. It merges their thread lists, marks each thread from the server as `machine: .server`, and gives it the path of the same repository's folder on this Mac, so everything that sorts threads by folder works unchanged. It remembers which thread IDs came from the server, including one it just started there, and sends every call that names a thread to that thread's machine. The server is asked which repository a folder holds only when its own list arrives, once for each folder this Mac hasn't placed, so an update from this Mac never asks the server anything or waits on it. Reading every thread or scheduled routine never waits on the server: this Mac's list comes back with the server's last copy, a fresh one is asked for in the background, and if the server's answer changed, `BothMachines` wakes `ChannelFeed` right away instead of waiting for the next quiet cycle. `swift run shades --channels-check` reads both when a server is set, and says how many threads are on it. Each thread also carries its project's own repositories, `repositoryIdentity.canonicalKey` and `origin.canonicalKey`, however many projects share them, and the project's `trackedFolders`, which T3 keeps for what it works in besides its own folder. `ServerPrivacy` uses those to answer whether a thread on the server is private, as [kittens.md](kittens.md) says, without giving it a folder on this Mac. `BothMachines` keeps the same answer for each of the server's projects, with threads in it or not, for the phone hub.
- **Signing in.** A session is made on the machine it's for, so the app runs T3's own command there, over `ssh`: `t3 auth session issue` with the same 30 days and label as on this Mac, and the same three scopes plus `access:write`, which lets the session renew itself. It looks for `t3` in `~/.local/bin` and `~/.t3/bin` there, then on `ssh`'s own `PATH`. The token comes back down the pipe into memory and goes into the login Keychain under `dev.shades.t3-server-session`, a service of its own, with `.trial` on the end for any copy but the installed app. It's never logged or written anywhere else, and no agent runs the command or sees what it prints.
- **What reaches `ssh`.** `/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=5 -T -- <host> <command>`, and nothing else. `BatchMode` makes `ssh` fail where it would have asked you something, and the whole call gets 20 seconds, off the main thread. The host comes only from settings, and has to be a plain name of letters, digits, dots, dashes and underscores that starts with a letter or digit, so it can't be read as an option, and `--` comes before it. The command is built from a `T3Command`, which is only ever issuing a session or revoking one, and each word of it has to be plain too, so nothing from a thread, a `kitten.json`, a reply or the network can end a word and start another. Your own `ssh` settings and known hosts decide which server is trusted, and the app never changes how they're checked. `SecureShell.arguments(for:on:)` is the one place that builds it, and `SecureShellTests` fails any other file that names `ssh`.
- **Renewing.** With 7 days left the app renews over HTTPS by itself, whether or not it's connected at the time, with no `ssh`: it asks `POST /api/auth/pairing-token` for a one-time code with its own four scopes, trades the code at `POST /oauth/token` for a new 30-day session, and revokes the old one at `POST /api/auth/clients/revoke`. So `ssh` is only needed for the first sign-in, and again if a session ever runs out, such as after the Mac was off for a month. The new token names its own session, which is the Keychain account it's kept under, and an answer that isn't a session token is never kept. A copy that isn't the installed app only ever revokes a session it made in that run, on this Mac's T3 too, so two copies trying things out never sign each other out. If the server won't renew that way, the app signs in over `ssh` again, and if that fails too it keeps using the session it has until that ends. That last part is for the server only: this Mac's own sign-in fails as it always did when it can't be renewed. A sign-in that failed isn't tried again for six hours, so a server that keeps turning `ssh` away isn't asked all day, and Check Myself or a restart tries at once.
- **What that scope costs.** `access:write` is what T3 asks of anything that makes a pairing code or revokes a session, so the token in the Keychain could make more sessions on your server, up to its own four scopes, and revoke others there. The app only ever makes its own next one and revokes its own last one. Without it, each renewal would need `ssh`, and a server whose `ssh` asks for a check in a browser would drop the app every month.
- **While it's out of reach** the client tries it again after 0.2 seconds, then twice as long each time, up to 30. It's the same whether this Mac is offline, the server fails or it never answers, where each try gets 4 seconds. Only sending something, such as a launch or a reply, or the self-check tries sooner, so the first launch after it's back goes there, and its threads show up again within about 30 seconds.
- **When it can't.** If the server doesn't answer, answers as another environment, runs a T3 this client can't work with, or `ssh` can't get in without asking, the app carries on with this Mac alone. The self-check's `server` finding says which, as advice that never makes `health.json`'s `ok` false. When it's signed in, the finding's `note` says so and when the session ends. A server whose `ssh` wants a check in a browser, as Tailscale SSH does in check mode, holds `ssh` until the 20 seconds are up, so the first sign-in only works while that check is fresh: pass it, then choose Check Myself.
- `swift run probe-t3 server` tries all of it against the server in your settings: a sign-in over `ssh`, then a renewal over HTTPS, then signing out. It says the server's T3 version and counts its projects and threads, and never its address. Against a headless 0.1.13 on Linux, over a tailnet, the first sign-in and connection took 3.1 s and the renewal 0.9 s.
- **Always-on mobile hub.** To keep using the mobile web app while your Mac is asleep, run `hub/` (`shades-hub`) on the same Linux box beside headless T3 Code. It proxies live to your Mac while awake and switches to Standby-Live mode against local T3 when your Mac sleeps, marking Mac routines and Mac-only kittens as paused. See [docs/mobile-hub.md](mobile-hub.md).

## The RPC

It's [Effect RPC](https://effect.website) with its JSON serialization. Each WebSocket message is one JSON frame, or in principle a list of them.

| Direction | Frame |
| --- | --- |
| Out | `{"_tag":"Request","id":"1","tag":"<method>","payload":{…},"headers":[]}` |
| Out | `{"_tag":"Ack","requestId":"1"}` after every chunk, or the stream stalls |
| Out | `{"_tag":"Interrupt","requestId":"1"}` to end a stream |
| Out / in | `{"_tag":"Ping"}` / `{"_tag":"Pong"}` |
| In | `{"_tag":"Chunk","requestId":"1","values":[…]}` |
| In | `{"_tag":"Exit","requestId":"1","exit":{"_tag":"Success","value":…}}` |
| In | `{"_tag":"Exit","requestId":"1","exit":{"_tag":"Failure","cause":[…]}}` |

A `cause` entry is `Fail` with an `error` (`detail` and `message` are for people), `Die` with a `defect`, or `Interrupt`. A `Die` starting `Unknown request tag` or `Expected ` means the server didn't recognize the method or payload, which the client reports as a version mismatch.

### Calls used

| Method | Used for |
| --- | --- |
| `orchestration.launchThread` | New thread. Answers `threadId`, `projection` and `sequence`. |
| `orchestration.dispatchCommand` | Follow-ups, stopping a run (`run.interrupt`), manual carry-on, approvals, answers to questions, settling, archiving, mode changes. Answers `sequence`. |
| `orchestration.subscribeThread` | One thread's events. Also one whole thread, and then [only what came after it](#reading-a-thread-again), for The Kitty Litter's messages and [what it's on](#what-a-run-is-on). |
| `orchestration.subscribeShell` | Every thread, for the dashboard. Also one full snapshot, for The Kitty Litter. |
| `orchestration.getTurnItem` | The words of an approval or a question. |
| `orchestration.getThreadProjection` | A thread's final report, background channel and Activity previews (`latestTranscript`), a fallback for approval/question words, and a settled thread's runtime mode. |
| `orchestration.searchThreads` | Which threads have the words you searched The Kitty Litter for. |
| `projects.ensureScratch` | The "No project" project. The client remembers it. |
| `projects.mutate` | Registers the router's own folder as a project, the first time. |
| `projects.readFile` | Reads a validated relative text, data, code, LaTeX, SVG source or UTF-8 workspace file from a thread's own workspace root when you preview or open a workspace file link or card. T3 resolves symbolic links first and turns away a relative path that leads out of that folder. |
| `attachments.createUploadUrl` | A signed URL for one upload: `type: "image"` for `image/*` up to 10 MB, and `type: "file"` for videos, PDFs, and general files up to 50 MB (any MIME type up to 100 characters). |
| `assets.createUrl` | A signed URL for something T3 keeps: `{"_tag":"attachment","attachmentId":…,"disposition":"inline"}` for any picture or file attachment sent with a message (routed to whichever machine owns the thread), or `{"_tag":"workspace-file","threadId":…,"path":…}` for a PDF, raster image, or binary fallback workspace file in a thread's folder (never `media-file`). |
| `server.getConfig` | Every enabled provider's usage limits (`providers[].usageLimits`: `windows` with `usedPercent`, `resetsAt`, `windowDurationMins` and `modelIds`, plus `resetCredits`, `externalUsage` and `unavailable`) for the usage page, and Claude's for the 80% early-warning line. A provider that's off, not installed, or `unsupported` is left out. |
| `server.getUsageSummary` | Token use and what it would cost at API prices, added up by T3 from the transcripts on this Mac, for the usage page (`sinceDay`, `untilDay`, an IANA `timeZone`, and `provisional: true` to answer at once from the last scan). Each bucket is a day, provider, model and record folder, with token totals, `costUsd`, `cacheSavingsUsd` and `unpricedTokens`. Needs `diagnostics:read`. The app never opens a transcript itself. |
| `scheduledTasks.subscribe` | Every scheduled routine on this Mac and your server, with schedule, enabled state, bound thread and run timestamps. |
| `scheduledTasks.setEnabled` | Pauses or resumes one routine (`{id, enabled}`) on the machine it runs on. |
| `scheduledTasks.runNow` | Runs one routine now (`{id}`) on the machine it runs on. |

### Starting and following up

A new thread needs a project, so a thread with no project uses the one from `projects.ensureScratch`, with `workspaceStrategy {"type":"root"}`. T3 gives each one its own scratch folder.

```json
{
  "commandId": "<uuid>", "threadId": "<uuid>", "projectId": "<id>",
  "title": "…", "generateTitle": false,
  "modelSelection": {"instanceId": "codex", "model": "gpt-6.1-sol", "options": [{"id": "reasoningEffort", "value": "low"}]},
  "runtimeMode": "auto", "interactionMode": "default",
  "workspaceStrategy": {"type": "root"},
  "initialMessage": {"messageId": "<uuid>", "text": "…", "attachments": []}
}
```

The router doesn't start in scratch. A scratch folder is made new for each thread, so there's nowhere to put settings for it in advance, and the router needs some (see [kittens.md](kittens.md#whats-enforced)). Its folder is registered once with `projects.mutate` and `{"type": "project.create", "commandId", "projectId", "title", "workspaceRoot"}`, which answers with the project. T3 turns away a second project at the same folder.

The effort option is `reasoningEffort` for Codex, `thought_level` for Antigravity on T3 0.1.13+ (`thinking_level` on earlier servers, with rejection-driven retry and learning if a server names another supported option), and `effort` for Claude and the rest. `generateTitle: true` has T3 write a title in the background.

A follow-up into an existing thread is a `message.dispatch` command with `dispatchMode {"type":"start_immediately"}`. Leaving out `modelSelection` keeps the thread's own model, which is how the router forwards a message into a session. Every follow-up path in The Kitty Litter — direct replies from the window or your phone, desktop cat and Shades channel router forwards, Ask/Choose/Idea/Change card answers, quick router follow-ups, worker report relays, and the mobile hub — sends `deliveryIntent: "steer"` by default (matching T3's own composer and `t3_thread_send`), unless Settings says Queue (or `⌘Return` flips a composer reply to the other).

T3 turns `deliveryIntent: "steer"` into `steer_active` on the thread's latest live run, so the message joins that run and what the agent says next answers it. On an idle thread, or one whose turn has already ended, it starts a run of its own as usual. When Settings says Queue, omitting `deliveryIntent` always gives the message its own run (`queue_after_active` behind an active turn), and router forwards note that it is queued behind current work. T3 refuses a steer into a run that's still `preparing` or `starting`, already stopping, or unable to steer (for example with unsupported attachments), with errors such as "Target run … is starting and cannot be steered"; on rejection, The Kitty Litter retries once without `deliveryIntent` so the message queues cleanly instead of failing. A steered message's run was started by another message, so the turn tracker finds it from the message's own `user_message` item, whose `runId` is the run it joined, and follows that run to its end. On Claude a steer cut a count short and was answered within the run. On Codex it joined the run and was answered once the message being written was done. `probe-t3 steer` tries both, and a steer sent before the run is going.

#### Answering a request once

An answer to a `shades-request` card is a `message.dispatch` too, but its `messageId` and `commandId` are the request's own ID, `shades-answer:<run that asked>:<mark>`, rather than new ones. The Mac and the phone hub build the same ID, so whichever asks second gets T3's first answer back and no second message. [mobile-hub.md](mobile-hub.md#one-answer-to-one-request) says how the ID is made and what's read before and after.

T3 runs a `commandId` once and gives a repeat the first result. A refusal is usually kept for good too, so a refused ID can never be used again, but T3 forgets a few refusals, such as a steer into a run that's waiting on a question. So the order of tries is fixed: the ID steered, the same ID without a steer, then `<ID>:2` without one. An ID is given up only once it's been refused without a steer, since the other side might still get in under it. The `messageId` never changes, so the thread shows the request as answered whichever try T3 took. Pressing again after a refusal goes on from the last number refused, which is kept across a restart for as long as the request is open. A call T3 stopped partway, which ends as an interrupt, counts as a dropped connection and not as a no, so nothing more is tried until the thread has been read again. This comes from reading T3's public source.

#### Carrying on when Claude runs out

A run stopped by Claude's limit is `failed`, with `lastErrorClass: "usage_limit"` in the shell. T3 resumes it at the reset only if its own auto-resume setting is on, which it isn't by default, and until then every wake, schedule and message on that thread runs on Claude and fails too. So when the thread list on this Mac or your server shows an eligible Claude thread — kitten work, hand-offs, non-kitten project threads, or a kitten's scheduled-routine threads (including settled ones), excluding the router, delegated subagents (`thread:delegated-task:`), and anything that waits for Claude, which includes a routine no kitten owns — The Kitty Litter sends:

```json
{"type": "message.dispatch", "commandId": "shades-carry-on:<run>", "messageId": "shades-carry-on:<run>", "manualContinuationOfRunId": "<run>",
 "modelSelection": {"instanceId": "antigravity", "model": "gemini-4-neon", "options": [{"id": "thought_level", "value": "high"}]},
 "dispatchMode": {"type": "start_immediately"}, "createdBy": "agent", "text": "---\nThe Kitty Litter wrote this, …", …}
```

Idle Claude threads bound to an enabled scheduled task that a kitten owns are also switched proactively to the fallback via `provider.switch` (only while still idle at the run inspected) so their next scheduled run executes on the fallback instead of failing on Claude first; their original model and effort are restored via `provider.switch` after reset. A scheduled thread no kitten owns, by folder, project or title, or one that can't be traced, is never switched or carried on there: its only walls are its folder's Claude Code settings, which nothing else reads, so it waits for Claude like a screenless kitten's work. The app asks `scheduledTasks.subscribe` again when it decides, rather than trusting its last copy, counts a paused task too, and treats a thread no kitten owns as scheduled whenever T3 gives no list or, for a server thread, the server's list hasn't arrived.

- **Once only.** `manualContinuationOfRunId` is what T3's own Resume button sends. T3 turns it away unless that run was stopped by a limit or interrupted and is still the last one the thread ran, so it can't run beside T3's auto-resume, your own reply or another copy of the app. The command ID is the same each time, and T3 runs one command ID once, so asking again after a lost connection is safe. The app asks until T3 answers. If the limit ends first, it looks at T3's own list to see whether the last ask was taken, since its copy may be old. Only then does it report the run as stopped.
- **What goes along.** T3 gives the next provider a handoff of up to 16,000 bytes: the thread's last words first, then as much of the rest as fits, and how to read what's left out with `t3_thread_read`. It gives it nothing from the folder, so the app's note says what to [read there first](kittens.md#what-a-kittens-told-off-claude). It leaves out pictures, so the stopped message's are read back from the whole thread and sent again. T3's Antigravity provider doesn't support `auto` and runs it as `approval-required`, so before carrying on or switching a thread onto Antigravity (and proactively for eligible idle Antigravity threads already in `auto`, `approval-required`, or `auto-accept-edits`), the app sets it to `full-access` with `thread.runtime-mode.set` and records its original mode. On any other provider without an Auto of its own, the app first sets an Auto thread to `approval-required`. Either way, the original mode is restored once the thread is idle on a provider that takes it (unless you changed its mode yourself). `probe-t3 asks` shows what each mode asks on each.
- **Whose it is.** The message says `createdBy: "agent"`, since none of it is your own words, so T3 never moves `latestUserAuthoredMessageAt` for it and it can't count as your answer to anything. The transcript leaves it out and gives the new run to the exchange that asked for the work, by the run in its `messageId`. In the thread list the app treats the new run as the same turn as the stopped one, with that one's start and last message, so a row you replied on keeps its answer and whoever the kitten already told isn't told again.
- **Back again.** T3 changes the thread's own model with that message. After the reset the app sends `{"type": "provider.switch", "commandId", "threadId", "modelSelection"}` with the `modelSelection` T3 recorded on the stopped run, so fast mode and every other option come back too, and the next turn resumes Claude's session with what happened since. T3 ends a turn that's going when its thread changes provider, so that waits until nothing's running, in the list and then in T3's own copy of the thread, and if T3 won't do it yet, the app asks again. A thread that started on the fallback goes to Frontier's model the same way. Which threads were moved or had their mode held (`heldModes`) is kept in `claude-fallback.json`. A thread a kitten starts itself while it's on the fallback is on that model by the kitten's choice, as far as T3 can tell, so it stays there.
- **Work that waits for Claude.** Once the limit has reset, the app sends the same message without a `modelSelection`, so the thread stays on its own model, with `shades-resume:<run>` as its command ID, since T3 turns a command it once refused away for good. `manualContinuationOfRunId` makes it start once beside T3's own `autoResumeLimitedThreads`, which is off unless you turn it on. T3 only knows when a limit resets if Claude Code tells it, which it does for a subscription and not for an API key. What's waiting is kept in `claude-fallback.json` too. The fake T3 and `probe-t3 limit` both check this.

A subagent isn't listed, so it's never carried on. T3 tells its parent it failed, and the parent decides. `probe-t3 limit` makes a real limit failure, and `probe-t3 carry-on` takes a real turn to Gemini and back.

#### Stopping a thread and carrying on by hand

Stopping a working thread from The Kitty Litter or your phone sends `run.interrupt` through `orchestration.dispatchCommand` with `holdQueue: true` (never force-stop, which stays in T3):

```json
{"type": "run.interrupt", "commandId": "<uuid>", "threadId": "<id>", "runId": "<run>", "holdQueue": true}
```

`holdQueue: true` holds any queued follow-ups so stopping a thread doesn't immediately start the next queued message. The Kitty Litter records `(threadID, runID)` as user-stopped in `inbox.json` before dispatching (rolling back if T3 turns it down), marks that run handled so it never files a failure, posts "Hit a snag", notifies, or reports back to a launcher, and checks active threads launched by it so you can stop running child threads too.

Carrying on a stopped or failed thread by hand keeps the thread's own model, effort, runtime mode, and machine (`modelSelection` omitted, no mode change, no screen text). It sends an app-marked note (`createdBy: "agent"`, starting under `---` so it never reads as your own words, with the off-Claude `CLAUDE.md`/settings reminder when running off Claude on this Mac). It first tries `message.dispatch` with `manualContinuationOfRunId` set to the thread's last run (which T3 accepts for interrupted and usage-limited runs); if T3 refuses `manualContinuationOfRunId` (as it does for plain failures) or there is no prior run ID, it sends a fresh `message.dispatch` with `createdBy: "agent"` and `manualContinuationOfRunId` omitted. Both use a `shades-continue:<run>:<uuid>` message ID so `T3Transcript` hides the app note, clears the old failure on that exchange, and attaches the new reply to it. One press makes one try and never retries automatically.

#### Warning before Claude runs out

The Kitty Litter reads Claude's `usageLimits` (`checkedAt` and `windows`) from `server.getConfig` on this Mac's T3 when it connects and every five minutes as activity arrives. Once Claude's overall weekly window (`seven_day`) or session window (`five_hour`) reaches 80% and hasn't reset yet — and while Claude isn't already in full fallback — it shows one quiet warning line by the focus banner on the Mac and at the top of the phone page, with the reset time and how fresh T3's figure is (`Claude: 84% of this week used, resets Mon 8 PM · checked 4m ago`). Weekly takes priority over session if both are at 80% or above, model-scoped windows are left out, and nothing shows if T3 has no numbers or usage is under 80%. When the weekly window crosses 80% for a given reset time, it posts one macOS notification and keeps that reset timestamp in `claude-usage.json` so restarts and later polls never repeat it until the next week's window. It only informs you and never pauses or switches work on its own. `probe-t3 usage` prints the live windows T3 reports.

Only send `thread.runtime-mode.set` when the mode really changes. For providers that can't switch mode inside a session, it ends the session, and the next turn pays to start a new one.

#### Who a message is from

`message.dispatch` sends `createdBy: "user"`. A launch sends none, and T3 records the user, which we measured on real threads The Kitty Litter started. Agents using T3's tools show `createdBy: "agent"`.

The same `createdBy` is on each thread in the shell list, `"agent"` for a thread made with `t3_thread_launch` or `delegate_task`, so the inbox can tell a launched thread without reading its projection. For a kitten's ended turn, the inbox reads the thread's transcript. The message whose ID is the latest run's `userMessageId`, the one that opened that run, says whose the turn is, and the transcript marks it as `opensRun`. A run with no such message, such as one a notification woke, is the thread's own work. A `createdBy: "agent"` message with a `senderThreadId` sends the report back to that thread, unless that thread was launched by this one at any depth, found the way the screen check finds a starter, or this thread wrote to it first, judged by which of the two threads' transcripts shows a message from the other earliest. A note The Kitty Litter wrote names the thread whose report it carries right after its opening words, which the transcript keeps as `passesOnReportOf`. A note carrying the thread's own worker's report, or the report of a thread it wrote to first, is the thread's own work. A note carrying anyone else's report goes nowhere. An Allow or Deny note, with no thread named, is yours. A sender whose starter, or a thread whose transcript, can't be read leaves the report with you. At most three notes pass between the same two threads in five minutes. Only for a launched thread with no such message does it find the launcher the way the screen check does, from its first message's `senderThreadId`, once per thread. When a launched thread's turn ends and the launcher's transcript has no message from it since `latestRunStartedAt`, the app sends the launcher its report with `message.dispatch` and doesn't follow the launcher's turn. That message is `createdBy: "user"` too, so it's marked as The Kitty Litter's note under the `---` line, and the inbox treats it as another thread writing to the launcher rather than you. A `delegate_task` child gets no such message: T3 names its thread `thread:delegated-task:<command>` and puts a `notification` item in the parent when it's done, which the transcript skips.

Kittens rely on this to believe a correction, as [kittens.md](kittens.md#corrections) describes. So the notes The Kitty Litter sends in its own words, telling a kitten you allowed or denied something it [asked for](kittens.md#asking-for-a-change), go all under the `---` line, with nothing above it to pass for yours.

### Following a turn

Subscribe with `{"threadId":…, "afterSequence":…, "acceptBoundedSnapshot":true}`. Sequences are global across threads, so gaps are normal. Without `afterSequence` you get a snapshot first, then live events.

- **Text** arrives as `turn-item.updated` with `type: "assistant_message"`. `text` is the whole message so far, not a delta, which makes replays harmless. Short replies often arrive whole, with `streaming: false`. Items with a `parentItemId` belong to subagents.
- **The turn's run** is found by `userMessageId` in `run.created` / `run.updated`. It's over at `completed`, `failed`, `interrupted`, `cancelled` or `rolled_back`. `waiting` isn't an ending: it comes just before `completed` while the checkpoint is saved.
- **Errors** arrive as a turn item with `type: "error"` and `failure.message`. A usage-limit failure also carries `failure.class: "usage_limit"` and `failure.resetAt`, and the thread shell exposes `usageLimitResetAt`, so The Kitty Litter can send the front door (ask-first, with a tool-limit reminder) and real work to `fallbackModel` instead of Claude, [carry on](#carrying-on-when-claude-runs-out) what it stopped, and switch back by itself at that time. The class decides what's a limit. An agent's own words never do, and a failure's message is only read for one when T3 gives no class. From the thread list a Claude thread whose last run the limit stopped counts, and only until its reset time passes, since a failed thread keeps its old error after the limit is over. A reset time more than eight days off isn't believed, and counts as fifteen minutes, as a limit with no reset time does, from when the run ended.

A new thread can subscribe with `afterSequence` set to what the launch answered. A follow-up subscribes without it, at the same moment it sends the message, because the event that names its run can land inside the commit the answer's `sequence` points to.

### What a run is on

`RunWork` is one run's work, for the line on [what a working thread is on](kittens.md#what-a-working-thread-is-on). `T3Steps` makes one for each run that has started, from the same read of the thread that The Kitty Litter's messages come from, so it costs no other call. `AgentBackend.transcript(threadID:)` gives a thread's exchanges and its runs together. Everything that reads a report asks for `exchanges(threadID:)`, which has no steps in it.

Each step is a turn item with a `runId`, a `status`, `startedAt`, `completedAt` (null until it's over) and `updatedAt`. It's the same for Claude, for Antigravity, which is the fallback, and for a thread on the server:

| `type` | Counts as |
| --- | --- |
| `command_execution` | a command. One with a null `nativeItemRef` is T3's own "Preparing workspace", and isn't a step |
| `file_change` | an edit |
| `file_search`, `web_search` | a search. Claude's `WebFetch` comes as a `web_search` too |
| `subagent` | a subtask. Its own steps are in its own thread |
| `dynamic_tool` | by its `toolName`: `Read` is a read, `Grep`, `Glob` and `LS` are searches, and any other is a tool. `ToolSearch` and the to-do tools are how Claude keeps itself in order, and aren't steps |
| `reasoning`, `assistant_message` | not steps, but a sign that it's moving. Both are updated as they stream |

- **A tool's `input` is an object**, and only a command's is words. Reading it as words makes the whole item fail, which is how the app never saw a tool's step before.
- **A subtask that's still going** counts as under way however quiet the agent is, so waiting on one is never "nothing new".
- **The one under way** is the last that's `running` and that the agent hasn't gone on from, by thinking or talking after it, so a command left running in the background isn't taken for what it's on. `pending` doesn't count: on Antigravity, an edit that waited for a yes stays `pending` until the run is over, beside a second item for the same edit, so there an edit it asked about counts twice.
- **The run** has `startedAt`, `completedAt` and its `status`. The thread list's `activeRunId` says which one is going.

**The checklist** is in the thread's `plans`, as one with `kind: "todo_list"`, the run's `runId` and a `status` that isn't `superseded`. Each of its `steps` has a `text`, a `status` of `pending`, `running` or `completed`, and a `durationAnchorAt`, when T3 saw it start. A `todo_list` turn item has the same steps without the times, and its own `status` is `completed` from the start. Which agents send one, from T3's server code and the probes:

| Agent | Its checklist |
| --- | --- |
| Claude | From `TaskCreate` and `TaskUpdate`, or `TodoWrite`. Claude Code 2.1.326 gives those tools only to models up to Opus 4.7, Sonnet 4.6 and Haiku 4.5, unless `CLAUDE_CODE_ENABLE_TODO_TOOLS` is set. Without them, as with every Claude 5 model, T3 has nothing to send |
| Antigravity | T3 passes on a plan if one comes. Gemini had no tool for one |
| Codex | From its plan updates, by T3's code. Not tried |

`probe-t3 steps` runs a small three-step job on each and prints what the app reads as it goes. `probe-t3 steps real` counts the steps and checklists in your newest threads, and nothing they say.

**What T3 doesn't say.** Nothing says an agent is stuck. In 269 hours of real runs there were 31 stretches of more than 3 minutes with nothing under way, and several ended in an error, which is where the 3 minutes before "Nothing new" comes from. A step has no progress of its own, so a command is only as far along as how long it's been. While this Mac's T3 is out of reach, the line goes back to "Working on it" after a minute. A server that's out of reach can't be told from a quiet one in the thread list, so a thread there keeps the last thing it was on, with its time still counting, or says nothing is new.

### The thread list

The shell stream sends a `snapshot`, then `thread.updated`, `thread.removed`, `project.updated` and `project.removed`.

- A snapshot with `resolvedRepositoryIdentityRoots` only refreshes projects and has an empty `threads`. Treat it as a full snapshot and the dashboard goes blank, as it would about 100 ms after every connect.
- `omitOlderSettled` and `omitIdleSubagents` took a real list from 179 threads to 35. Servers that don't know these flags ignore them.
- `omitOlderSettled` never drops an unsettled thread. Settled ones were dropped from about 33 hours old upward, with some up to 67 hours old kept. So a run that settled and got that old while the app was off can be missed by [the inbox](kittens.md#the-inbox).
- `latestRunId` and `latestRunCompletedAt` say which run a thread last finished and when. The inbox compares that ID with the last one it filed on every list, so a finish while the app was off looks the same as one while it was on. `status` stays `completed` after a thread settles, and `idle` means it has no finished run. The self-check says so if completed threads stop naming a run.
- `latestRunId` and `status` are of the newest run that isn't held, even one that's only queued. So once a message waits behind a running turn, the list shows the queued run, with no `latestRunStartedAt`, and the running one is never listed as ended. With two or more waiting, the list goes on naming the last of them as each one starts, and only `activeRunId` changes. `probe-t3 runs` shows it. What a run asked for is read from the thread itself instead: `T3Wire.endedRuns` takes every `completed` run in the whole thread's `runs`, oldest first, each with its last words.
- A row in Waiting on you follows its thread through these fields. `latestUserAuthoredMessageAt` later than the row means you, or The Kitty Litter for you, wrote to it, since T3 leaves wakes and agents' messages out of it, so you answered it. While The Kitty Litter is sending its own note or an Allow or Deny to a thread, a user message there counts as that, not you. A new `latestRunStartedAt` alone never takes a row out. Once you've answered, a turn started after something else wrote (`latestUserMessageAt`, which wakes and agents' messages do move, later than your words) means the row stops waiting for an answer from that thread. `settledAt` later than the row means it settled. A thread gone from the list was archived, or is a settled one `omitOlderSettled` left out. The last of `pullRequests` gives `snapshot.state`, `snapshot.checksState` (`passing`, `failing` or `pending`) and `snapshot.reviewDecision` (`approved`, `changes-requested` or `review-required`), and has a `watch` while the thread watches it. The sorter is told only those known words.
- `lineage.relationshipToParent == "subagent"` and `lineage.sideChat` threads don't get listed. A subagent's approval shows on its nearest listed parent, but answering it must name the subagent's own thread.

| Shell `status` | `AgentStatus` |
| --- | --- |
| `preparing`, `queued`, `starting` | `starting` |
| `running`, `waiting` | `running` |
| `completed`, `failed` | same |
| `interrupted`, `cancelled`, `rolled_back` | `interrupted` |
| `idle`, anything new | `idle` |

A blocking `pendingRuntimeRequest` overrides this: `user_input` is `waitingForAnswer`, and the approval kinds are `waitingForApproval`.

A thread's turn can end while something it'll wake up for carries on: a subagent, which is an active thread whose `lineage.parentThreadId` is this one, or an entry in `pendingBackgroundTasks` with `awaited: true`, which T3 sets on a pull request the thread is watching and on work it called `t3_background_wait` on. A `completed` thread like that counts as `running`, with `turnEnded` set. Its report is read as soon as its turn ends, so what it asked for, what it needs from you and an inbox kitten's rows reach you then, but it only counts as finished once that work is over too. `AgentThread.awaiting` says which it is: the subagent by its title, the watched pull request, or a background task. Each run is read once and called finished once. Nothing else in `pendingBackgroundTasks` keeps a thread going. T3 lists every shell, monitor and tool call a session left running there, such as a dev server, and while no session is active it lists what ended sessions left too, which can stay there for good. The app also waits a few seconds before reporting a thread as finished, to cover the gap between a child finishing and its parent waking.

### Search

The Kitty Litter's ⌘F sends `{"query": "...", "limit": 50}`, the only keys every server takes. T3 wants 2 to 200 letters, and newer servers take more keys, which older ones turn away. It answers with `matches`, one for each message, each with a `threadId`, a `snippet`, a `source` of `user` or `assistant`, and on newer servers a `messageId` and a `quality`. Only `threadId` is read. The snippet comes from what was sent, which for your own messages can be the screen and instructions that went with your words, so it never shows. The Kitty Litter reads each thread named the usual way, which leaves those out, and searches what's left. It's about 30 ms on a real list of a few hundred threads. `swift run probe-t3 search <words>` says how many threads T3 names, how fast, and how many of them are listed, and nothing they say.

### Approvals

The shell only gives `pendingRuntimeRequest {id, kind, createdAt, blocking}`. The words are on a turn item with `type: "approval_request"`, whose ID is `turn-item:runtime-request:<encodeURIComponent(requestId)>`. If the connection drops or T3 doesn't answer while The Kitty Litter is reading them, it shows no approval or question with its words missing. The thread still says it's waiting, and it asks again once it's connected, or after a second, then twice as long each time, up to 30 seconds. When T3 answers that it can't give them, it shows a general line instead, such as "Run a command".

`prompt` says what would be done: the command or the path for Claude, and for Codex everything it covers, one thing a line, such as a command with the folder and the network it wants, or every file in a change. Codex's reason comes apart from it, in `reason`.

An older T3 put Codex's *reason for asking* in `prompt`, such as "May I run this exact command?", and gave no `reason`. The command is then on the `command_execution` item with the same `nativeItemRef.nativeId`, as `input`, wrapped like `/bin/zsh -lc '…'`, and a file change's first file is `fileName` on a `file_change` item. A Codex request with no `reason` could be from either, so a card says what's on that item and adds `prompt` as "Codex says: …", never as the command itself.

A card shows all of it, however long, since what's cut off could be the part that matters. A letter that doesn't show, such as one that turns the text around, is written out, like `\u{202e}`. Only the shells Codex wraps a command in, in `/bin` or `/usr/bin`, are taken off.

To answer:

```json
{"type": "runtime-request.respond", "commandId": "<uuid>", "threadId": "…", "requestId": "…", "decision": "accept"}
```

Decisions are `accept`, `acceptForSession`, `acceptAlways`, `decline` and `cancel`. Some requests only allow a subset, listed in the item's `options`.

T3 never leaves an approval pending once nothing waits on it. Its server marks a request `cancelled` or `expired` when its run is interrupted, its provider session closes or fails, the server shuts down or restarts, or its thread is stopped or deleted, and it won't settle a thread while one is waiting. So an approval in the shell is one a turn is really stuck on. The shell only holds a thread's newest request, though, so The Kitty Litter also drops each approval a reply stream brought once that stream's run ends, since T3 has cancelled it by then.

**Ignore** sends T3 nothing. The card goes from The Kitty Litter and your phone, and a copy of the thread list that still has it can't bring it back, but the turn waits in T3 until it's answered or stopped there. The card says so. The cat's bubble has no Ignore, since there isn't room for the line that says so, and Esc already puts an approval away into The Kitty Litter.

What a request is for can come after the request, or change, since the command and the file are on an item of their own. So a card's words are replaced when T3's do, and The Kitty Litter reads the request again right before it answers. If it isn't what the card showed, nothing is sent and the card shows it as it is now.

Testing tip: under `approval-required`, Codex runs with its `untrusted` policy, which runs commands it knows are safe without asking. A plain `echo` won't prompt, but `echo x > /tmp/file` will.

### Questions

A blocking `pendingRuntimeRequest` of kind `user_input` is an agent asking something. The words are on a turn item with `type: "user_input_request"`, at the same ID an approval would use, with `questions: [{id, question, options: [{label, description, value}], multiSelect, allowCustomAnswer}]`. The cat's bubble shows the first question and its options.

The same command answers it, with `answers` in place of `decision`, filed under each question's `id`:

```json
{"type": "runtime-request.respond", "commandId": "<uuid>", "threadId": "…", "requestId": "…", "answers": {"<question id>": "Blue", "<another>": ["Large"]}}
```

An option sends its `value`, or its `label` if it has none, and your own words go in as they are, unless `allowCustomAnswer` is `false`. A `multiSelect` question wants a list of the values picked, even of one, while your own words stay a string. T3's own composer won't send until every question has an answer, so The Kitty Litter asks them one at a time and sends them together. A question with no `id` has nowhere to file its answer, and is answered in T3, as is one whose turn item can't be read. T3 files one answer under each `id`, so different questions sharing one are asked together, in your own words, and the same question asked twice, which Claude's IDs make possible since they're the question's words, is asked once. As with approvals, the question is read again right before it's answered, and the thread is the request's own, which for a subagent isn't the listed one. `probe-t3 question` checks it live: a thread asks two questions at once, one taking several choices, The Kitty Litter answers the first with an option and the second with two, and the thread carries on with all three.

### Reports and settling

- Each turn item has a `runId`, so asking for one run's report can come back empty when that run said nothing, rather than with the words of the run before.
- `orchestration.getThreadProjection` gives a thread's turn items, and took about 60 ms even on threads with hundreds of them. The final report is the newest `assistant_message` with no `parentItemId`, since subagents have one. Claude's thinking also arrives as `assistant_message`, with `thinking` in its ID, and among the thread's messages too, so the check that a read holds every reply leaves it out of both, on the Mac and the phone hub. Counting it on one side only made every thread Claude thought aloud in read as half-read, and a card's answer there was never sent.
- The same projection says who started a thread, which decides whether it gets your screen. `lineage.parentThreadId` only covers subagents, so a thread from `t3_thread_launch` has none. Its `thread.createdBy` is `"agent"`, and its first message has a `senderThreadId` naming the thread that launched it. `"user"` means a person or The Kitty Litter started it. The projection only holds a thread's latest 75 or so rows, and only their runs, so a long thread's first message is gone from it. One work thread 522 rows long had only its fifth run, started by a pull request's wake-up, and couldn't be traced. So The Kitty Litter asks `orchestration.getTurnItem` for the first message itself. Its ID is `turn-item:message:` and the message's ID. That's the thread's own ID first, since `t3_thread_launch` gives a thread's first message the thread's ID. Run 1's `userMessageId` can't come first, because a restart, which a Codex thread takes from `t3_thread_send` with `mode: "restart"` and some providers take from any message mid-run, points run 1 at the message that restarted it. Only when there's no launch message, as for a thread from `create_threads`, a delegated task or one launched idle, is it run 1's message, while the projection still has run 1. Either way the message only counts if its `inputIntent` is `turn_start`, since a restart's message is written as a `steer`, so a thread that restarted run 1 is never taken for the one that started it. For a thread launched idle, run 1's message names whoever wrote to it first. A long one of those whose run 1 has gone counts as one that can't be traced. `probe-t3 origin <thread>` shows the result, and named the right launcher for every long work thread tried on 2026-11-24.
- **When T3 can't say who started a thread.** `getTurnItem` answers a message it doesn't have with `item: null`, and one it couldn't load with a failure. The first is `ThreadOrigin.Starter.unknown` and the second is `unread`, and a projection that couldn't be read is no origin at all. The screen check treats all three as a thread that can't be traced, and asks again every time. The record of unfinished work asks for every unfinished thread an agent started, on every pass, up to every 3 seconds, so it remembers when it last asked (`LauncherAsks`). A launcher T3 named is final. `unknown` can still change, since a thread launched idle gets its first message with its first run and a server's folder can be placed on this Mac a moment later, so it's asked about again on the thread's next run, or after 30 seconds, then twice as long each time, up to 30 minutes. A failed read says nothing, so it's tried again after 5 seconds, then twice as long each time, up to 2 minutes. Threads that leave the list are forgotten, and so is all of it when the app restarts.
- `{"type": "thread.settle", "commandId": …, "threadId": …}` settles a thread. It can still take a follow-up afterwards, which was checked live.

### Who said what

The Kitty Litter reads a thread's turn items and folds them into exchanges: someone asked, and the agent answered. The fold is `T3Transcript.transcript`, and it's pure.

- **The full list.** `orchestration.subscribeShell` with `omitIdleSubagents: false` and `omitOlderSettled: false` gives one snapshot of every thread that isn't archived, subagents included. A real one was 234 threads and 470 KB, in 143 ms. The client interrupts the stream after that first snapshot, caches it for 120 seconds while the live shell subscription stays open (merging live thread and project updates into the cache and invalidating on disconnect). The snapshot's `archivedThreads` key exists but is empty, so an archived thread can't be named, and a sender in one shows as someone else.
- **Shell fields.** `settledAt` is set exactly when a thread is settled. `lastVisitedAt` is when you last looked at a thread in T3 Code, and T3's own sidebar calls a thread unread when `latestRunCompletedAt` is after it. T3's Mark as Unread sets it a millisecond before the run ended. The Kitty Litter counts a thread whose last run ended at or before it as read, so what you read in T3 isn't bold here too, and never writes it. `pullRequests` is `[{number, url, snapshot: {state, title, …}}]`, where `state` is `open`, `merged` or `closed`, and the last one counts. Its `url` is how a link to it in a message finds its state for the chip The Kitty Litter draws.
- **A `user_message` item** has `text`, `messageId`, `createdBy` (`user` or `agent`), `creationSource`, `senderThreadId` and `inputIntent` (`turn_start`, `queued_turn` or `steer`). A missing or `user` `createdBy` is a person. `agent` with `senderThreadId` is that thread, or the nearest listed thread above it for a subagent. Anything else, including a value T3 adds later, is never treated as a person. What a schedule sends has a `scheduledTaskId`, and the `createdBy` of whoever set the schedule up, which is `agent` with no `senderThreadId` for one made with T3's `schedule_task` tool. It's read as the schedule whatever it says, so a kitten's scheduled run is its own work, and its report starts a thread in its channel instead of the schedule's prompt doing so as someone else.
- **Items T3 writes itself.** Some `user_message` items carry a non-null `idleCompaction` or `workflowScript`. Some of those say `createdBy: user`, so they're skipped by name. Notifications and delegated completions are their own `notification` item type, so skipping by type removes them, and a reply after one carries on the same exchange.
- **Words.** Only what's above the first `---` line of a person's message is theirs, from `Prompts.ownWords`, whatever ends that line, and it comes out as nothing if it still has a screen tag that isn't alone in backticks. Imported threads mark what the coding tool behind them wrote as the user's, in tags such as `<system-reminder>` and `<task-notification>`, so `T3Wire.withoutToolBlocks` takes those out of what's above the line. It only knows the tags found in real threads, because people write hyphenated tags too, so a new one reads as the person until it's added to `T3Wire.toolTags`. Agents' messages and replies keep their `---` lines, which are usually just markdown, and lose any screen block. `Prompts.withoutBlocks` counts tags to balance them, so nested blocks come out whole, one that never closes goes through the end, and an extra closing tag takes what came before it. A tag alone in backticks is someone writing about it, so it stays, but a block in backticks still comes out. T3 leaves `Ultrathink:` on the front of some messages, and uses `[User attached one or more files without additional text. Respond using the conversation context and the attached files.]` for one that's only attachments.
- **Pairing a reply with its ask.** A reply goes to the exchange its run started, matching the run's `userMessageId` to the message's `messageId`, which keeps a queued follow-up from taking an earlier answer. Runs are missing on most of T3's old items (72% of assistant items across its history), so without one it goes to the latest exchange. A steer shares the run it joined, and what comes after it answers the steer. A later reply clears an earlier failure from its exchange, as `finalReport` only counts errors from the last run.

- **The whole thread.** `orchestration.getThreadProjection` never answers with more than the latest 75 or so rows, and commands, reasoning and tool calls count as rows. That left 8 of 19 real kitten threads with no user message at all. `orchestration.subscribeThread` with no `acceptBoundedSnapshot` and no `afterSequence` starts with the whole thread, as a `snapshot` item, and the client interrupts it after that, the same way as the full list. Those 19 threads came to 11.3 MB. The largest of 192 was 15 MB, and took about a second. The socket accepts frames up to 64 MB, so a much larger thread would drop the connection. To keep channel loading fast, background channel and Activity reads fetch `orchestration.getThreadProjection` (`latestTranscript`) and merge into cached exchanges, while opening a thread or searching reads the full `orchestration.subscribeThread` snapshot on demand. `ChannelFeed` publishes `workRecord` (whose schedules are cached for 30 s and whose `FOCUS.md` and `backlog.md` reads are skipped when file stamps haven't changed) and starts Activity reads as soon as `workRecord` returns without waiting for off-screen channel reads. A pass has eight reads going at once while the window or a phone is open, and one while neither is, and `ChannelFeed.read` checks which before each read, along with what's on the screen, so a pass that started with nobody looking speeds up the moment somebody is. T3 seems to answer these mostly one at a time: eight took 203 ms sent together and 217 ms one after another on 975 real threads, and 183 ms against 296 ms on another try. So most of what you save by opening part way comes from reading what's on the screen first, not from the eight. A pass over 500 ms logs `slow channel pass` with its `list`, `record` and `reads` times, and a `workRecord` over 250 ms logs `slow work record` with what it waited on: `backlog.md`, the schedules and launcher lookups, which `LauncherAsks` keeps off most passes. Whatever a pass's `record` has beyond that was spent waiting for the main thread. `swift run -c release shades --channels-check` reads the same threads with no window: on 875 real threads a repeat pass took 12 to 40 ms when nothing had moved, and reading one moved thread took as long as T3 took to answer `getThreadProjection`, from 0.1 to 6.7 s, with about 2 ms of that decoding.

### Reading a thread again

A working thread that's open is read about every 3 seconds, and a finished run's thread is read up to five times as it's sorted, filed and told to others. `T3ThreadReader` reads it whole once, keeps what it read as a `T3ThreadCopy`, and from then on asks only for what came after.

It subscribes with `{"threadId":…, "afterSequence":…, "acceptBoundedSnapshot":false, "requestCompletionMarker":true}`, where `afterSequence` is the last sequence it has. T3 sends the events since, then `{"kind":"synchronized"}`, and the client interrupts it there. With nothing new, the marker comes alone. Each chunk needs its `Ack` before the next one comes.

T3 answers with the whole thread in that same reply, so it costs no other trip, when:

- more than 128 events, or more than 1 MB of them, came since,
- `afterSequence` is past the thread's newest event, as when T3's data was put back to an earlier day, or
- it no longer keeps events that old.

The copy takes `run.created`, `run.updated`, `turn-item.updated` and `plan.updated`, each of which carries the whole row, and the `thread.*` events that carry the whole thread. It puts a row where T3 would list it: items by `ordinal` and then ID, runs by `ordinal`, plans by ID. The events that change nothing the app reads are listed by name in `T3Wire.ThreadChange`.

**Anything else throws the copy away and reads the whole thread**, there and then: an event it doesn't know or can't read, one it already had or that's out of order, one about another thread, a run rolled back, or a row with no place or in another's. So do these:

- **The connection dropped**, T3 restarted, or it's another T3. A copy belongs to the connection it was read on, which is checked again as the question goes out.
- **T3 doesn't say it's done** within 5 seconds of the last thing it sent, as a T3 older than the marker wouldn't. It isn't asked that way again for five minutes, or until the next connection, so one slow answer doesn't cost more than that.
- **Five minutes have passed** since it was last read whole, so nothing wrong could last longer than that.

A read that's cut off gives nothing, never what it had so far. What stops or changes a thread, such as switching its model once it's idle, always reads it whole.

It keeps the last 4 threads read, up to 32 MB as T3 sent them, and lets go of one a minute after anybody last read it. A thread larger than that is read whole each time, as before. Kept, a made-up thread of 500 rows takes under 1 MB and one of 5,000 about 10 MB.

This comes from reading the program T3 0.1.13 ships and from the events recorded in `T3Fixtures`. `probe-t3 again` tries it on the real T3: 13 reads of one test thread over two turns all said just what reading it whole did, and what was new came to between 68 bytes and 48 KB. Three things aren't known. Older versions weren't read, which is what the 5 seconds are for. A missing event can't be told from its number, since sequences are shared by every thread and gaps are normal, so the copy trusts T3 to notice when it has dropped some. And a run that streams fast may pass 128 events between two reads, which costs a whole read, as each one did before.

### Attachments

1. `attachments.createUploadUrl` with `{"type":"image"|"file","name":…,"mimeType":…,"sizeBytes":…}` gives `attachmentId` and `relativeUrl`. The URL is signed, lasts 10 minutes and needs no sign-in.
2. `POST` the exact bytes to it. The server answers 204, and checks the size.
3. Send `{"type":"image"|"file","id":<attachmentId>,"name":…,"mimeType":…,"sizeBytes":…}` in the message.

Images can be GIF, JPEG, PNG or WebP, up to 10 MB each, and videos, PDFs and general files go as `type: "file"` up to 50 MB each (with the phone's `POST /file` endpoint accepting up to 50 MB as well). Nothing here checks that the bytes really are an image, so a corrupt one reaches the model.

T3 saves each one as `userdata/attachments/<threadId>-<id>.<ext>`, readable by anything running as you, and doesn't remove it later, even when the thread goes. It sends Claude the image inside the message, as base64, so denying the folder doesn't stop an attached image arriving. It also adds that folder to every Claude thread's additional directories. The base64 ends up in T3's provider log and Claude's transcript too.

A user message's turn item lists what came with it, as `attachments: [{"type":"image"|"file","id":…,"name":…,"mimeType":…,"sizeBytes":…}]`. When a message carries dropped names inside `<screen>`, The Kitty Litter pairs them with `item.attachments` first; when it has no dropped names and no `<screen>` block (such as files attached directly in T3 Code), all `item.attachments` are preserved with their IDs, MIME types and byte counts while automatic `<screen>` captures stay hidden. `assets.createUrl` with the `attachment` resource gives a signed `relativeUrl` under `/api/assets/`, good for an hour, which needs no sign-in, and only `orchestration:read`. The Kitty Litter fetches any attached file on demand (origin-checked and size-capped, routed to Mac or server per thread) for its in-app file previewer. `probe-t3 picture` sends a made-up picture to a test thread, reads it back and fetches its copy.

### A picture in a thread's folder

`assets.createUrl` with `{"_tag":"workspace-file","threadId":…,"path":…}` needs `filesystem:read`. T3 finds the thread's own folder, its worktree or its project, makes a relative path of an absolute one, and turns away anything outside it, after resolving symbolic links, along with anything that isn't a file T3 previews, such as a picture, a page or a PDF, and its own internal files. The Kitty Litter only asks for picture names, and only shows what decodes as a picture. `probe-t3 picture <thread> <path>` asks for one and prints its size. Run against a thread whose folder is a copy of this repo, `assets/cat.png` came back at 256×256, and `../../../../shades/assets/cat.png`, an absolute path outside the folder, `Package.swift`, and a symbolic link in the folder pointing at a picture outside it, all came back refused.

### Opening a thread

`t3code://threads/<environmentId>/<threadId>`, with both parts percent-encoded as `encodeURIComponent` does, the way T3 builds its own thread links. A thread ID can hold colons, and even a `%`, as `thread:project:mcp%3A…` does, so a `%` goes as `%25`. The app comes to the front and its router goes to `/<environmentId>/<threadId>`, decoding both. The thread's `lastVisitedAt` updating is a good way to check it worked.

The environment ID is the `environmentId` from `/.well-known/t3/environment`, read as The Kitty Litter connects, or else `userdata/environment-id`. Both are the server's own persisted ID, the one its links are built from, so they can't differ from what T3 routes on. If The Kitty Litter has neither, or macOS doesn't open the link, the cat says which, with macOS's error code, rather than nothing.

## What's stable and what isn't

None of this is promised by T3. Roughly, from most to least likely to last:

| Likely stable | Could change any release |
| --- | --- |
| `t3 auth session issue`, documented for headless clients | Every RPC method name and payload |
| `server-runtime.json` and `/.well-known/t3/environment` | Event and turn item shapes |
| `orchestrationProtocolVersion`, which exists to flag breaks | The turn item ID conventions used for approvals |
| The `t3code://threads/…` link | How each provider fills in `prompt` |

The client is built to notice rather than misbehave. Unknown stream items and fields are skipped, a thread row it can't read is dropped alone, a bad protocol version stops it at connect, and unknown methods or payloads report a version mismatch. If the approval item IDs stop working, it reads the whole thread, and failing that shows a generic summary.

## Other things worth knowing

- Every Claude thread gets T3's MCP server, with `mcp__t3-code__*` passed as allowed tools, in every runtime mode. There's no setting per thread or project to leave them out. A deny rule in the folder's `.claude/settings.json` still wins, because T3 loads the user, project and local settings. T3's own check on sending is that a thread can't message or start one with a broader runtime or interaction mode than its own, which says nothing about whether it's seen your screen.
- Revoking a session with the CLI doesn't hang up a socket that's already open, at least not within 20 s, since the CLI is a separate process. It takes effect at the next connect.
- There's also a `t3 thread` CLI for starting and messaging threads, which wasn't needed here.
- `~/.t3/userdata/statev2.sqlite` is handy for seeing real shapes, opened with `mode=ro`, but the app must never read it.

## Measured

On an Apple Silicon Mac, against server 0.1.6, with `gpt-6.1-sol` at low effort:

| What | Time |
| --- | --- |
| First connect, including sign-in | 0.8 to 0.95 s |
| Connect with a saved sign-in | 10 to 30 ms |
| First thread list | 120 to 170 ms |
| Calling `start` to `.started` | 15 to 50 ms |
| The same, with a 361 KB image | 26 ms |
| Calling `start` to the server's `requestedAt` | 7 to 16 ms |
| Server's `completedAt` to `.finished` | 17 to 26 ms |
| Answering an approval | 7 to 11 ms |
| Back up after a server restart, with a new sign-in | 0.8 s |

So the client adds about 40 ms to a turn. The rest is the model: replying "ok" usually took 4 to 8 s, but once took 84 s, with the server's own timestamps showing the run had started 83 s before the first message.
