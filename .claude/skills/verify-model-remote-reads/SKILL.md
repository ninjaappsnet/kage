---
name: verify-model-remote-reads
description: Exhaustively checks the remote notification read sync (RemoteKageFeature reads, RemoteKageNotificationReads, snapshot generations, shownReadRequests) by running the real reducer through every ordering of events. Run it after changing any of that code, or the snapshot polling and cancellation around it.
---

# Verify the remote notification read sync

## Rules

- **R1, no ssh loop.** Showing a remote tab asks the host to read a notification at most once while the host keeps reporting it unread. Harm: a host that acknowledges without applying would get an ssh command on every show, forever.
- **R2, no resurrection.** Once a host that applies reads has acknowledged one, the notification never shows unread again, including from a snapshot fetched before the acknowledgement. Harm: the bell and the dot come back for something the user already read.

## Run

```bash
export DEVELOPER_DIR="$(./scripts/select-developer-dir.sh)"
xcodebuild test -workspace supacode.xcworkspace -scheme supacode-tests -destination "platform=macOS" \
  -derivedDataPath .build/DerivedData \
  -only-testing:supacodeTests/RemoteKageNotificationReadsExplorerTests \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" -skipMacroValidation
```

About a minute with a warm build, 15 s of it the exploration. Run `make generate-project` first if the test file is new to the workspace. A failure message is the shortest sequence of events that breaks the rule, in numbered steps; `scripts/print-test-failures.sh <xcresult>` or `xcrun xcresulttool get test-results tests --path <xcresult>` prints it.

## What it explores

`supacodeTests/RemoteKageNotificationReadsExplorerTests.swift` feeds the real `RemoteKageFeature` reducer every interleaving of: the poll timer, the tab on screen, a Mark as Read click, the host building a fetch's snapshot, a fetch's reply or failure, the host taking a read request (applying it, or not), the host's yes, and the request failing before or after the host took it. Effects are not run: the explorer plays the host and ssh, reading the generations and requests the reducer started from its state.

- Bounds: one notification on one tab, at most 4 polls, 3 shows, 1 click. About 9,000 states with an applying host, 6,000 with one that acknowledges without applying.
- Cancellation follows TCA 1.23.3 (`withTaskCancellation` in `Effects/Cancellation.swift`, `Send.callAsFunction` in `Effect.swift`): an older fetch is cancelled when the newer fetch's task starts, so its reply can still land until the newer fetch has reached the host, never after. `theGuaranteesRestOnACancelledFetchNeverAnswering` lifts that and must find R2 broken (a known issue); it failing to find it means the explorer lost its reach.
- Left out: several notifications or worktrees, `.all`-scope reads and dismissals, the host forgetting or re-adding a notification, host removal (`forget`), an old host (`needsUpdate`), batches failing partway (each request answers on its own here, which covers more orders than the real sequential batch), and the view's window-activity gate (`RemoteKageWorktreeDetail.tabToMarkRead`).

## When it fails

Replay the steps against the code, one action at a time (a TestStore test is the quickest way). A step the real system cannot take (an event ssh or TCA cannot produce in that order) is an explorer error: fix the explorer's world, never the rule. Otherwise it is a real bug: report the steps and the harm, and do not change product code unless asked.

The reducer runs for real, but the explorer's effect layer is a hand-written model of what the effects do. It trusts: a fetch starts exactly when `fetchGenerations` grows; a read request starts exactly when `notificationReads` gains an entry; an older fetch is cancelled once a newer one has started (`.cancellable(id: CancelID.snapshot(hostID), cancelInFlight: true)` in `fetchSnapshot`); a cancelled fetch never answers. `aFetchStartedBeforeAnAcknowledgedReadIsCancelledNotApplied` runs the real effects on a `TestClock` and pins the cancellation; the explorer alone stays green without it. When the reducer gains an action or effect that touches reads, fetch generations or `shownReadRequests`, add it as an event and its assumption here, or list it under "Left out".

## Proven

On 2026-11-29 at `ce5c86d4`, each of these changes turned the explorer red and was restored:
- dropping `!asked.contains($0.id)` in `remoteTabShown` (R1, 3 steps);
- `generation > acknowledged` to `>=` in `RemoteKageNotificationReads.snapshotApplied` (R2, 6 steps);
- clearing `notificationReads` when a fetch fails (R2, 4 steps), which every existing unit test let through;
- removing `cancelInFlight: true` from `fetchSnapshot`: the explorer and every existing test stay green; only `aFetchStartedBeforeAnAcknowledgedReadIsCancelledNotApplied` turns red (n1 back, count 1).
