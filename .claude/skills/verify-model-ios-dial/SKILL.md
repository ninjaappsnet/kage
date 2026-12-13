---
name: verify-model-ios-dial
description: Model-checks how the iOS app opens one SSH connection to a Mac with several addresses (dialling all at once, host key checks, the single login, time limits, giving up) with TLA+, and checks the model still matches the code. Run it after changing HostDial, HostDialer or KageSSH.connect, its limits or its threads.
---

# Verify the dial model

## Properties

- **NothingToStrangers.** Harm: the user name and key go to a machine that isn't the paired Mac.
- **OnlyTheMacIsClaimed.** Harm: a machine that can't be the Mac takes the only place and the Mac is dropped.
- **OneOffer.** Harm: one attempt asks for Face ID several times, or logs in twice.
- **ConnectedToTheClaimed.** Harm: the app is told it is connected over a connection that isn't the claimed one.
- **NotMasked.** Harm: a stranger at one address keeps the app from the Mac at another.
- **SaysSo.** Harm: the app says the Mac is away when something posed as it.
- **ResultStands.** Harm: a late event changes what the caller was told, or the app decides to send the key after it gave up. A key it decided to send just before can still leave the device just after.
- **Ends.** Harm: the attempt never ends.
- **LosersClose.** Harm: connections that lost, or were given up, stay open.

## Run

```sh
sh formal/ios-dial/tlc.sh formal/ios-dial/Dial.tla formal/ios-dial/Dial.cfg \
  && sh formal/ios-dial/drift.sh check formal/ios-dial/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

## What it covers

`formal/ios-dial/covers.tsv` lists the regions. `HostDialExplorerTests` (iOS tests) explores the real `HostDial` state machine exhaustively with the same properties; `HostKeyPinningTests` runs the dialler against a real sshd. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

Three addresses, each the Mac, another machine, one that poses with the pinned key, silent or refusing. Deciding to send the key is one step: between the decision and the bytes leaving the device the caller can still give up, so a key can go out (to the paired Mac only) just after. Splitting that step makes ResultStands fail, which is why its comment speaks of the decision. A host name that resolves to several IP addresses counts as one address.

## Real bug or modelling error

Replay the counterexample as `HostDial` events in `HostDialExplorerTests`. An order the dialler can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
