---
name: verify-model-ios-push
description: Model-checks how this Mac sends Claude's news to paired iPhones and iPads through Apple (reports of a tab become events, the outbox file, repeats, late answers, devices registered again, turned off or removed, Kage quitting, the Mac asleep) with TLA+, and checks the model still matches the code. Run it after changing PushJudge, PushOutbox, PushCenter, PushStorage, PushLaunch, ApplePushVerdict (how Apple's answers are read), the push part of DeviceRegistry, DevicePushOutboxFile, or where WorktreeContentHost hands Claude's reports over.
---

# Verify the notification model

## Properties

- **NoNewsIsMissed.** Harm: the phone stays silent though Claude waits.
- **NoNewsIsToldTwice, AtMostOneNotificationPerDevice.** Harm: the same question comes twice, or one the person already saw on the Mac.
- **NothingIsSentToARemovedDevice, NothingIsSentToADeviceThatTurnedItOff, NothingIsSentAfterAppleSaidGone.** Harm: text of a session goes to a device that must not get it any more. Apple's "gone" holds from the step that reads it, also while somebody else has devices.lock and over a restart of Kage.
- **NothingOldIsSent, NothingIsSentAboutAnAnsweredQuestion.** Harm: last night's question in the morning, or one that was answered on the Mac.
- **NothingIsSentAfterAppleAnsweredForGood.** Apple took it, or refused it in a way no repeat can mend; that holds over a restart of Kage too. Harm: a swiped notification comes back.
- **NoEventIsForgotten, ItIsSentUntilAppleConfirms.** Harm: a failed send or a restart of Kage loses a question.
- **ARegistrationEndsOnlyWhenItsOwnTokenIsGone.** Harm: a late answer about an old token turns off the new one.
- **OlderNewsStartsFirst.** Harm: "Finished" arrives on top of the question that came after it.
- **OneRecordHoldsAToken, OneEventReachesAnInstallOnce.** A device paired again with new keys leaves its old record, which registers with the same token. Registering takes the token from every other record in the same write of devices.json (`takesOver`), and an event still waiting for the old record stays with it (`keptWithOldRecord`): at most once, never moved to the record that took the token. Harm: every event reaches the phone twice.
- **TryAgainWaitsForAPause.** After Apple's "try again" the next try of that notification waits Kage's pause, or the time Apple named while it is still ahead; a Retry-After of 0 seconds, a past date or one Kage can't read counts as none (`reachedIsNone`). Waking, the network coming back or a new key end Kage's pause, never Apple's time (`applesTimeIsKept`). Harm: Kage asks again at once, thousands of times in ten minutes, and the Mac's key may be throttled.

## Run

```sh
bash formal/ios-push/tlc.sh formal/ios-push/Push.tla formal/ios-push/Push.cfg \
  && bash formal/ios-push/drift.sh check formal/ios-push/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes about four minutes with `TLC_WORKERS=4`.

Then the real outbox: `PushOutboxTests` has a test named after each guard the outbox keeps, `PushEventTests` one for each guard of the judge (`everyGuardOfTheModelHasATestOfItsName` compares them with `Push.cfg`), and `everyOrderKeepsThePromises` runs the real `PushOutbox` through every order of reports, registrations, Apple's answers, a busy lock, sleep and a restart, up to its bound (`PushOutboxExplorer.swift`). `longWalksKeepThePromises` takes 2,000 random walks with more events and mishaps than that bound has room for. The explorer leaves permissions out (the outbox treats them as questions) and how old an event is when it compares two states; a state it can't stop finding new versions of means that something in the outbox grows without end.

After changing the model itself, also run `bash formal/ios-push/guards.sh <empty folder>` (about two minutes): it leaves out one guard of the design at a time and expects TLC to find the harm. Add a line there for every new guard.

## What it covers

The model was made before the code. `covers.tsv` lists the regions: all of `PushJudge`, `PushEntry`, `PushOutbox` and `PushCenter`; `PushStorage.live` and `PushLaunch`; how Apple's answers are read and how a request is started; the push part of `DeviceRegistry` and the outbox file; and in `WorktreeContentHost` the two places a report comes in, with what they hand over. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `drift.sh record` from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

One tab; a question, a permission and a finished turn, two events; two devices, of two installs or one (`oneInstall`: then they register with one token); two events to one device or one event to two; three mishaps in all (a request or answer lost, late or refused, a device registered, turned off or removed, Kage quitting once). `Guards` names the checks the design rests on. Assumed:

- Judging a report, reading the devices, sealing the message for each and writing the outbox file are one main-actor step. So are reading a registration under devices.lock, sealing again when its key is new, and handing the request to the system.
- The outbox file can be written. Apple's "gone" is in it from the step that reads the answer (`goneKept`), reaches devices.json in a step of its own, whenever devices.lock is free, and nothing is sent to any device before that (`goneFirst`).
- Claude reports a state once, and a different one as soon as a prompt is answered (measured with 2.1.353 on 2026-12-19); the same report comes again only where a tab changes between its live terminal and the watcher of a sleeping one. zmx replays no reports.
- Apple merges notifications with equal collapse ids on the device.
- Which of Apple's reasons counts as "later", "never" or "gone" is not in the model; `PushPayloadTests` goes through Apple's table.

Not in the model: the pause after a request that got no answer in 30 seconds or after Apple's "gone" (only the one after "try again" is), a restarted Kage remembering a pause (it holds none and tries at once), a question answered while Kage isn't running (it is still sent after Kage starts), reports made while Kage isn't running or during that change of a tab, two identical reports with nothing between them (Claude asking for the same permission twice in one answer), the order in which Apple delivers, which notification an offline device keeps, how long anything takes, texts, encryption and the key. An error behaves like a finished turn.

## Real bug or modelling error

Replay the counterexample against the code step by step in `PushOutboxTests`, with `PushBench`: its clock moves only when told, `asleep` moves the date alone, and `answers` and `reply` say what Apple does. A step the code, Apple or Claude Code can't take is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
