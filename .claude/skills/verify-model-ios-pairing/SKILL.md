---
name: verify-model-ios-pairing
description: Model-checks pairing an iPhone or iPad with this Mac (opening a window, requests, the typed code, cancel, expiry, pairing a phone again) with TLA+, and checks the model still matches the code. Run it after changing DevicePairing, DevicePairingLine, DevicePairingCode, DeviceRegistry.insert / locked / editing of authorized_keys, the pairing arm of HostGateCommand or the pair commands.
---

# Verify the pairing model

## Properties

- **OnlyTheConfirmedPhone.** Harm: someone who photographed the QR code gets a key into the Mac.
- **AtMostOnePerWindow.** Harm: one Add Device lets two keys in.
- **ListedOnce.** Harm: one phone is listed twice, so removing it once leaves it a way in.
- **TheRightCodeAlwaysWorks.** Harm: a phone that lost its list of Macs can never pair with this Mac again.
- **RequestCap.** Harm: a request beyond the cap fills the Mac's list; the cap bounds guessing.
- **NoKeyLineAfterClose.** Harm: the pairing key keeps a way into the Mac after the window is gone.
- **ConfirmPairs.** Harm: the Mac says it paired the phone and the phone still can't connect.
- **NoDeviceLost.** Harm: pairing a phone again takes another device off the list.
- **NothingAfterClose.** Harm: a late, repeated or post-close request changes a window's devices or requests.

## Run

```sh
sh formal/ios-pairing/tlc.sh formal/ios-pairing/Pairing.tla formal/ios-pairing/Pairing.cfg \
  && sh formal/ios-pairing/drift.sh check formal/ios-pairing/covers.tsv
# then run the suite DevicePairingExplorerTests (CLAUDE.md, "Run a single test class")
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

## What it covers

`formal/ios-pairing/covers.tsv` lists the regions. `DevicePairingExplorerTests` walks the real `DevicePairing` steps against a temporary home folder and checks the same properties after every step, also with requests and a confirmation at the same moment. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

Two windows, two recorded requests per window (the code's cap is 5), four connections, two attackers of whom one can land on the real phone's code, and one device paired before. Each step that holds the registry lock is one step. The sweep is always possible, never required: that every pairing command sweeps first is held by `DevicePairingSSHTests`, `DeviceSettingsFeatureTests` and `DevicePairingExplorerTests`, not by the model. sshd refusing an expired key is an assumption here, checked against a real sshd by `DevicePairingSSHTests`.

## Real bug or modelling error

Replay the counterexample with `DevicePairingExplorer`'s steps. A step the code can't take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
