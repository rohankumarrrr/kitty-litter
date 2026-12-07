---
name: verify-phone-hub-wake
description: Check every order in which Mac sleep, DarkWake socket drops, wedged WebSocket continuations, lid wake, network path changes, stale callbacks and stop can happen against the real PhoneHubLifecycle inside swift test, so waking the Mac always reconnects cleanly and DarkWakes never reconnect while sleeping. Use for any change to PhoneHubLifecycle, PhoneHubClient, or AppController+Phone's phone hub wiring.
---

# Verify phone hub wake recovery

## What it proves

While the Mac is asleep (`willSleep`), the phone hub bridge never opens a reconnect socket or sends `mac_awake` during DarkWakes. Once the Mac wakes (`didWake`), any stale pre-sleep or wedged socket and its `URLSession` are torn down immediately, retry backoff resets, and the bridge reconnects as soon as the network and Tailscale interfaces return. No dropped `URLSessionWebSocketTask` `send` or `receive` completion handler can ever wedge the bridge, and no late callback from an abandoned generation can corrupt the active connection.

The harm it guards against: opening the Mac's lid and finding the phone permanently stuck on "Mac asleep" until Shades is manually restarted, or flickering awake during clamshell DarkWakes.

## How

`Tests/ShadesTests/PhoneHubWakeModelTests.swift` runs the real `PhoneHubLifecycle` state machine under `explore` from `Tests/TestSupport/Explorer.swift` across every reachable interleaving of:

| Step | What it stands for |
|---|---|
| `start`, `stop` | `PhoneHubClient.start()` and `stop()` |
| `handshake send succeeds`, `handshake send fails`, `pong arrives` | First ping/pong handshake on a fresh `PhoneHubSocket` |
| `socket wedges in send or receive` | macOS `URLSessionWebSocketTask` dropping a completion handler permanently even after `cancel` |
| `verify timer fires`, `heartbeat detects dead socket`, `retry timer fires` | Timeout and backoff timers in `PhoneHubClient` |
| `socket drops` | Network loss while awake or during a DarkWake while sleeping |
| `Mac sleeps`, `Mac wakes` | `NSWorkspace.willSleepNotification` and `didWakeNotification` |
| `network drops`, `Wi-Fi comes up`, `Tailscale comes up` | `NWPathMonitor` reporting `unsatisfied`, `en0`, and `utun` interface transitions |
| `late callback arrives from abandoned socket` | Delayed completion handler from an older generation arriving after a newer socket is connected |

## Run it

```bash
swift test --filter PhoneHubWakeModelTests
swift test --filter PhoneHubTests
```

Run `swift` on its own, with no pipe and no `cd`.

## Proving it can fail

Four mutation tests run the same `explore` harness with a broken invariant and fail if the model misses it:

- `testModelCatchesReconnectDuringDarkWakeWhenSleepGuardIsMissing`
- `testModelCatchesPermanentWedgeWhenVerifyTimeoutWaitsOnSocketClose`
- `testModelCatchesStaleGenerationCallbackCorruptingActiveConnection`
- `testModelCatchesReusingHalfOpenPreSleepSocketOnWake`

## What it leaves out

- **Real `URLSession` and `NWPathMonitor` I/O.** Covered by `PhoneHubTests` (`testEndToEndBridgeWithRealNodeHubDaemon` and the scripted `FakePhoneHubSocket` / `FakePathMonitor` tests).
- **Bounds.** Up to 5 generations, 2 sleep cycles, and 3 network transitions per trace.

## Sync

**Sync commit:** the commit that adds this skill. `git log -1 --format=%h -- .agents/skills/verify-phone-hub-wake` finds it, and `git diff <that> -- Sources/Shades/Phone/PhoneHubLifecycle.swift Sources/Shades/Phone/PhoneHubClient.swift Sources/Shades/App/AppController+Phone.swift` shows what changed since.
