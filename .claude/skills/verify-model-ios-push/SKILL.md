---
name: verify-model-ios-push
description: Model-checks how this Mac sends Claude's news to paired iPhones and iPads through Apple (reports of a tab become events, the outbox file, repeats, late answers, devices registered again, turned off or removed, Kage quitting, the Mac asleep) with TLA+, and checks the model still matches the code. Run it after changing the judge of Claude's status reports, PushOutbox, how Apple's answers are read, or the push part of a device's record.
---

# Verify the notification model

## Properties

- **NoNewsIsMissed.** Harm: the phone stays silent though Claude waits.
- **NoNewsIsToldTwice, AtMostOneNotificationPerDevice.** Harm: the same question comes twice, or one the person already saw on the Mac.
- **NothingIsSentToARemovedDevice, NothingIsSentToADeviceThatTurnedItOff, NothingIsSentAfterAppleSaidGone.** Harm: text of a session goes to a device that must not get it any more.
- **NothingOldIsSent, NothingIsSentAboutAnAnsweredQuestion.** Harm: last night's question in the morning, or one that was answered on the Mac.
- **NothingIsSentAfterAppleAnsweredForGood.** Apple took it, or refused it in a way no repeat can mend; that holds over a restart of Kage too. Harm: a swiped notification comes back.
- **NoEventIsForgotten, ItIsSentUntilAppleConfirms.** Harm: a failed send or a restart of Kage loses a question.
- **ARegistrationEndsOnlyWhenItsOwnTokenIsGone.** Harm: a late answer about an old token turns off the new one.
- **OlderNewsStartsFirst.** Harm: "Finished" arrives on top of the question that came after it.

## Run

```sh
bash formal/ios-push/tlc.sh formal/ios-push/Push.tla formal/ios-push/Push.cfg \
  && bash formal/ios-push/drift.sh check formal/ios-push/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes two to three minutes with `TLC_WORKERS=4`.

After changing the model itself, also run `bash formal/ios-push/guards.sh <empty folder>` (about two minutes): it leaves out one guard of the design at a time and expects TLC to find the harm. Add a line there for every new guard.

## What it covers

The model was made before the code, so `covers.tsv` is empty and `drift.sh check` passes without saying anything. Whoever writes the code lists its regions there (the judge of the reports in `WorktreeContentHost`'s path, `PushOutbox`, the reading of Apple's answers, the push part of `DeviceRegistry`), confirms each step of the model against them, and runs `drift.sh record` from the repository root. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then record. Never record to make the check pass without reading the change.

## Bounds and assumptions

One tab; a question, a permission and a finished turn, two events; two devices; two events to one device or one event to two; three mishaps in all (a request or answer lost, late or refused, a device registered, turned off or removed, Kage quitting once). `Guards` names the checks the design rests on. Assumed:

- Judging a report, reading the devices, sealing the message for each and writing the outbox file are one main-actor step. So are reading a registration under devices.lock, sealing again when its key is new, and handing the request to the system.
- Claude reports a state once, and a different one as soon as a prompt is answered (measured with 2.1.353 on 2026-12-19); the same report comes again only where a tab changes between its live terminal and the watcher of a sleeping one. zmx replays no reports.
- Apple merges notifications with equal collapse ids on the device.

Not in the model: a question answered while Kage isn't running (it is still sent after Kage starts), reports made while Kage isn't running or during that change of a tab, two identical reports with nothing between them (Claude asking for the same permission twice in one answer), the order in which Apple delivers, which notification an offline device keeps, how long anything takes, texts, encryption and the key. An error behaves like a finished turn.

## Real bug or modelling error

Replay the counterexample against the code step by step, in `PushOutboxTests` once they exist. A step the code, Apple or Claude Code can't take is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
