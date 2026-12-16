---
name: verify-model-ios-add-device
description: Model-checks Settings → iPhone & iPad on the Mac (Add Device, confirming, cancelling, late answers, the device list and removals) with TLA+, and checks the model still matches the code. Run it after changing DeviceSettingsFeature's pairing, removal or list handling.
---

# Verify the Add Device model

## Properties

- **OneStart.** Harm: two clicks open two windows and the Mac accepts pairing requests the pane doesn't show.
- **NoForgottenWindow.** Harm: a window stays open on the Mac with nothing in Settings that can close it.
- **FailureBelongs.** Harm: the pane says a code was wrong for a window it wasn't typed into.
- **WaitsForItsOwn.** Harm: the pane accepts a second code, or none at all, because of another window's answer.
- **CanCancel.** Harm: Cancel stays disabled although no answer is coming.
- **OverStays.** Harm: a window that is over asks for a code again.
- **NotStuck.** Harm: Add Device stays disabled after the answer came.
- **ListIsCurrent.** Harm: a removed device is listed as if it still had access, or an added one is missing.

## Run

```sh
sh formal/ios-add-device/tlc.sh formal/ios-add-device/AddDevice.tla formal/ios-add-device/AddDevice.cfg \
  && sh formal/ios-add-device/drift.sh check formal/ios-add-device/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

## What it covers

`formal/ios-add-device/covers.tsv` lists the regions of `DeviceSettingsFeature`. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

Three windows and two removals. Every request to this Mac is answered later, in any order; a newer list load cancels the older one. Left out: a removal or a list load that fails (it only sets the message shown, and a later load replaces that message).

## Real bug or modelling error

Replay the counterexample as a TestStore test in `DeviceSettingsFeatureTests`. A step the reducer can't take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
