---
name: verify-model-ios-connection
description: Model-checks the iOS app's view connection to a paired Mac (connecting, watching a tab, dropping, retrying, leaving the screen, stopping on a refusal, forgetting a Mac and pairing it again) with TLA+, and checks the model still matches the code. Run it after changing MacConnectionFeature, ConnectionPulse, what counts as a sign of life or as silence (LinkTraffic, SilenceLimit), or how ProjectsFeature adds, removes or holds back a Mac.
---

# Verify the connection model

## Properties

- **AtMostOneConnection.** Harm: two connections to one Mac watch at once and the Mac does the work twice.
- **OnlyWhileAllowed.** Harm: the phone keeps using the Mac from a pocket or behind the lock.
- **KeyBlamedOnlyWithItsFaceID.** Harm: a Mac stays stopped and blames the key, when only its Face ID went with the lock.
- **ScreenInOrder.** Harm: output is shown twice or skipped, or one tab's output lands on another's screen.
- **NeverAfterStop.** Harm: a Mac whose key changed, or that removed this device, is asked again though the user didn't ask.
- **ClosesAfterLeaving.** Harm: a connection stays open after the app leaves the screen.
- **GivenUpInTime.** Harm: a Mac that hangs while its sshd lives is waited for without end.
- **GivesUpOnlyInSilence.** Harm: a slow connection is dropped while it works, and a large file starts over and never shows.

## Run

```sh
sh formal/ios-connection/tlc.sh formal/ios-connection/Connection.tla formal/ios-connection/Connection.cfg \
  && sh formal/ios-connection/drift.sh check formal/ios-connection/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. A run takes about 5 minutes (6,506,004 distinct states).

## What it covers

`formal/ios-connection/covers.tsv` lists the regions. Two iOS test suites walk the real reducers with scripted connections: `ConnectionExplorerTests` walks `MacConnectionFeature` with the same properties and injects late actions in every state it reaches; `PairedAgainExplorerTests.swift` (in `ProjectsFeatureTests`) walks `ProjectsFeature` through forgetting a Mac and pairing it again. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

Two connections, two watches, two outputs, three frames and two tabs. Larger bounds (three watches, two frames) passed once, in 40 minutes. The model follows one Mac, named by its host keys. In the app a forgotten Mac that is paired again is a second entry with its own generations; `isHeldBack` keeps it from connecting until the earlier entry is gone, which is the model's `live = {}` guard on `Connect`. Forgetting itself is not a model step, so only the walk of `ProjectsFeature` checks it. Giving up is modelled in beats: two in a row without an answer and without an arrival. An arrival is anything `LinkTraffic` counts: whatever comes in on a channel the app opened, or any read too large to be a reply to the heartbeat, because NIOSSH drops what is still on the way for a channel the app has closed. It also counts what the Mac takes of an image, but images go over the typing connection only. Retry delays and the length of a beat are not modelled; `MacConnectionFeatureTests` covers them with a test clock. The model trusts the link: `closed()` returns only once the connection is gone, and a cancelled `open` returns only after its attempts have closed.

## Real bug or modelling error

Replay the counterexample as events in `ConnectionExplorerTests`, or in `PairedAgainExplorerTests.swift` when it involves two entries for one Mac. An order the app can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
