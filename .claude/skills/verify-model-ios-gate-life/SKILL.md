---
name: verify-model-ios-gate-life
description: Model-checks when a gate on the Mac that waits for an iPhone or iPad leaves because nothing arrives from it any more (looks at the connection's TCP timer, when it is believed, silences shorter than the limit, sleep, input, work, several gates of one connection) with TLA+, and checks the model still matches the code. Run it after changing DeviceConnectionSilence, DeviceConnectionTimer, DeviceSilenceLimits, how a request of the gate waits for its device, or the app's LinkHeartbeat.
---

# Verify the model of a gate's life

## Properties

- **LeavesOnlyInSilence.** Harm: a phone that is there loses its live screen, its chat or its typing.
- **NeverAfterInputWhileStill.** Harm: on a macOS whose timer means something else, living connections are cut.
- **NeverWhileWorking, NothingUnread.** Harm: a message half typed, a photo half saved, or a key that arrived and is never read.
- **UnknownStays.** Harm: a gate that can't read the timer takes that for silence.
- **OnlyItself.** Harm: one gate's end ends another's.
- **FirstLeavesInTime.** Harm: a phone that vanished leaves gates waiting for hours. The first gate leaves within the limit and a look, unless something was still on the way to the phone.
- **AllLeave, AllGoWithTheConnection.** Harm: the same for the other gates. They leave in the end, by the timer or with the connection, assumed that macOS gives up a connection on which something stays unacknowledged.

## Run

```sh
sh formal/ios-gate-life/tlc.sh formal/ios-gate-life/GateLife.tla formal/ios-gate-life/GateLife.cfg \
  && sh formal/ios-gate-life/drift.sh check formal/ios-gate-life/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC searches 3.6 million states: 37 minutes with four workers on a very busy Mac.

Then the code: `DeviceConnectionSilenceTests` (the rule with a clock and a timer handed in, and real sockets on this Mac) and `DeviceGateLostPhoneTests` (every kind of waiting gate behind an sshd of the test's own, with a client that is stopped).

After changing the model itself, also run `sh formal/ios-gate-life/guards.sh <empty folder>`: it leaves out one guard of the design at a time and expects TLC to find the harm it is there to prevent. Add a line there for every new guard.

## Guards

- `threeInARow`: the timer counts only after it changed at three looks in a row.
- `neverAfterInput`: a gate that read input while the timer stood still never believes it again.
- `awakeTime`: time the Mac slept doesn't count (`SuspendingClock`).
- `onlyIdle`: a gate looks only while it waits for its device. A poll without waiting, or one that leaves the device out, is work.
- `wholeLimit`, `inputFirst`: it leaves after the whole limit, and input that waits is read before the look.
- `knows`: a timer that can't be read, or a connection that isn't found as exactly one socket (one may have several descriptors), never ends a gate.
- `onlyItself`, `staysArmed`: a gate ends only itself, and one that believes the timer goes on believing it.

## What it covers

`covers.tsv` lists the regions: the rule, the search for the socket, the limits, the wait of each request (typing, live screen, chat, a message answered, Claude's requests, project files and files Claude named) and the app's beat. A new request that waits for its device must wait through `DeviceConnectionSilence.poll`, get a row there and a case in `WaitingGate`. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `drift.sh record` from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

One connection, two gates, a tick is one look, the limit is three looks (the code: 12 looks of 15 s), the Mac sleeps once, a session prints once. Two gates whose looks lie part of a look apart are not in the model. Measured, documented nowhere: the timer (`tcpsi_timer[2]`) changes with every packet that arrives, a bare acknowledgement too. Once this Mac has sent something to a phone that is gone, it also changes about every two seconds with nothing arriving (`SendsAgain`, a step that may happen at any time while something is unacknowledged): that mostly delays a gate's end; three such changes in a row can also arm a gate, which then may leave by the timer, but only after a whole limit of silence. Assumed: macOS gives such a connection up in the end (fairness of `MacGivesUp`); measured only inside this Mac, 18 s. Left out: a timer that stops changing in the middle of a connection of which only beats arrive; nothing tells that apart from a phone that vanished.

## Real bug or modelling error

Replay the counterexample in `DeviceConnectionSilenceTests` (`SilenceBench`). A step the code can't take is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
