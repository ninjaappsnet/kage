---
name: verify-model-ios-forget
description: Model-checks Forget This Mac on the iPhone or iPad (the removal it sends over the typing key, the Mac's answer, a refused key, the connection lost, typing locked or its key unable to sign, a second Forget) and the gate's removal of the asking device (record gone, answer written, other connections ended, its own spared) with TLA+, and checks the model still matches the code. Run it after changing how PushPresenter forgets a Mac, ForgetAnswer, the forgetTold or forgetConfirmed arms of ProjectsFeature, DeviceSelfRemoval, or the gate's forgetThisDevice.
---

# Verify the Forget model

## Properties

- **NothingIsSentAfterForgetFinished.** Harm: a removal reaches the Mac after the phone let go of it and takes away a pairing made again since.
- **NoSilentAccess.** Forget finishes without an alert only when the Mac no longer has the device. Harm: the phone says nothing while the Mac still lets it in and sends it notifications.
- **NoAlertAfterAConfirmedRemoval, AnAlertHasAReason.** Harm: "may still have access" after the Mac confirmed the removal, or when nothing went wrong.
- **NoAnswerIsCutOffByTheGate.** Harm: the gate ends the connection that carries its own answer, so a removal that happened looks lost.
- **NothingIsServedAfterTheRemoval.** Harm: the device still gets a snapshot or a session after its removal, also on a connection made before it.
- **ForgetFinishes** (temporal). Harm: Forget waits forever and the Mac stays in the list.

## Run

```sh
bash formal/ios-forget/tlc.sh formal/ios-forget/Forget.tla formal/ios-forget/Forget.cfg \
  && bash formal/ios-forget/drift.sh check formal/ios-forget/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes a few seconds.

Then the code: `ForgetMacTests` and `PushSettingsTests` (iOS, through the contract's `run-ios-tests.sh`), `DeviceForgetTests` and `DeviceForgetSSHTests` (Mac, the last one against a real sshd).

After changing the model itself, also run `bash formal/ios-forget/guards.sh <empty folder>` (under a minute): it leaves out one guard of the design at a time and expects TLC to find the harm it is there to prevent. Add a line there for every new guard.

## Guards

- `answerFirst`: Forget finishes only on its removal's answer (or the answer typing gives when it drops the removal).
- `oncePerMac`: a second Forget of a Mac while one is on its way is ignored.
- `pinnedOnly`: only the Mac that proved its pinned host key can refuse the device's key (HostDial).
- `viewRefusalCounts`: the view key refused by that Mac counts like the typing key refused. The gate ends the view connection before its own answer is out, and the view connection dialled again in between is refused, which makes typing leave the Mac and cut the removal off.
- `asksOnce`, `cutOffAnswers`: typing asks for one Face ID of its own when its key can't sign, and answers what ran on a connection that closed.
- `sparesOwn`, `forgetFirst`, `recordFirst`: the gate's end spares its own process and connection; the record goes before the connections end; a connection is recorded before the device is looked up.

## What it covers

`covers.tsv` lists the regions: PushPresenter's arms for Forget and its answer, `ForgetMac.swift`, the `forgetTold` and `forgetConfirmed` arms of ProjectsFeature, `DeviceForget.swift` and the gate's `forgetThisDevice`. Typing itself is the typing-lock model's (`formal/ios-typing-lock`); this one only assumes how typing answers an action. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `drift.sh record` from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

One Mac, at most two removals (the second only without `oncePerMac`), three mishaps (the typing connection lost, typing locked, the device removed in Settings on the Mac). Assumed: the Keychain saves the forgotten Mac (a failure there is ProjectsFeature's own alert, unchanged); a Face ID prompt is answered; the gate's three steps run once it read the request, also after the connection is gone; typing leaves a forgotten or stopped Mac in the same step. Not in the model: pairing again (a removal the gate already read can take a new pairing with the same keys away), several Macs, how long anything takes.

## Real bug or modelling error

Replay the counterexample in `ForgetMacTests` with `TypingPhone` (`typing.accept`, `refuse`, `end`, `answerRun`, `view(...)`), or on the Mac in `DeviceForgetTests`. A step the code can't take is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
