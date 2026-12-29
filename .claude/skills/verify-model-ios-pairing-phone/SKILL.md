---
name: verify-model-ios-pairing-phone
description: Model-checks the iOS app's half of pairing with a Mac (the scanned code, the request, the digits, the wait, storing the Mac, and that nothing goes on after the app was left, the sheet closed or Start Over) with TLA+, and checks the model still matches the code. It covers PairingFeature, how AppFeature closes a pairing and stores its Mac, DeviceKeyStore.freshKeys, PairedMacList.add, SendPermit and where KageSSH looks at it. Run it before a release when one of them changed.
---

# Verify the model of the phone's pairing

## Properties

- **NothingGoesAfterItWasCutOff.** Harm: this device's name and keys leave it behind the lock, or its keys are replaced there.
- **TheCodeIsOfTheKeysTheDeviceHas.** Harm: the digits are typed, the Mac lists a device that can't connect, and the phone says it failed.
- **NothingOldOnTheScreen.** Harm: a failure stands over a pairing that is all right, or digits that belong to nothing any more.
- **StoredAsConfirmed.** Harm: a Mac is added behind the lock, or with another Mac's address.
- **ConfirmedIsListed.** Harm: the Mac has added this device, and the phone doesn't show it.
- **ANewSheetIsLeftAlone.** Harm: the end of storing one Mac closes the sheet another is being paired in, or writes a failure over it.
- **ItsOwnSheetCloses.** Harm: the Mac is paired and listed, and its sheet stays open over the list.
- **ListedMacsKeepTheirKeys.** Harm: a Mac in the list no longer lets this device in, because pairing another one replaced the keys.
- **NoAttemptIsReplaced.** Harm: an attempt runs on that nothing cancels any more.
- **ACodeComes, TypedDigitsPair.** Harm: pairing stands still until the app is left.

## Run

```sh
D=formal/ios-pairing-phone
sh $D/tlc.sh $D/Phone.tla $D/Phone.cfg \
  && sh $D/tlc.sh $D/Phone.tla $D/PhoneEnds.cfg \
  && sh $D/drift.sh check $D/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. On 2026-12-28, with four threads, `Phone.cfg` took 29 seconds (3,723,208 distinct states), `PhoneEnds.cfg` 66 to 100 seconds (355,932) and `guards.sh` about 2 minutes.

After changing the model itself, also run `bash formal/ios-pairing-phone/guards.sh <empty folder>`: it leaves out one part of the design at a time and expects TLC to find the harm it is there to prevent. Add a line there for every new guard. `looksBeforeAnswering` and `answersCompared` stand in for each other: with one of them left out nothing old gets through, so only the rows without both are red.

Then the code: `PairingCutOffTests` walks the real app through every cut-off, `PairingPermitTests` holds the looks in `KageSSH` over real SSH, `PairingFeatureTests` and `DeviceKeyStoreTests` the keys.

## What it covers

`covers.tsv` lists the regions; `formal/ios-pairing-phone/README.md` says which step of the model is which piece of code, what the model lets through and its bounds. The Mac's half is `verify-model-ios-pairing`, opening a connection `verify-model-ios-dial`. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `drift.sh record` from the repository root. Never record to make the check pass without reading the change.

## Real bug or modelling error

Replay the counterexample with `CutOffPhone`, as `PairingCutOffTests` does. A step the code can't take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
