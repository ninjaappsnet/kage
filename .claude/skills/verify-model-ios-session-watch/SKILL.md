---
name: verify-model-ios-session-watch
description: Model-checks how the Mac's gate keeps an iPhone's or iPad's view of a zmx session correct (asking zmx for a screen in parts, resizes, leaving the alternate screen, joining inside an escape sequence, older zmx without captures) with TLA+, and checks the model still matches the code. Run it after changing DeviceScreenFollower, DeviceEscapeTracker or DeviceSessionWatch.
---

# Verify the session watch model

## Properties

- **OneSize.** Harm: a screen drawn for one size is shown at another, so every line wraps wrong.
- **HistoryFits.** Harm: the history ends where the visible screen doesn't begin, so lines are missing or doubled.
- **OutputFollows.** Harm: output is skipped, applied twice, or applied to a screen it doesn't fit.
- **NothingMissed, CatchesUp.** Harm: a session that went quiet stays wrong on the phone.
- **NothingLostAtTheEnd.** Harm: the last words of a session that ends never reach the phone.
- **NoNeedlessScreens.** Harm: a busy session makes the Mac send its whole screen again and again.
- **NoStaleAnswers, SomeoneAnswers.** Harm: the gate takes an old answer for the new one, or waits for an answer nobody sends.

## Run

```sh
sh formal/ios-session-watch/tlc.sh formal/ios-session-watch/SessionWatch.tla formal/ios-session-watch/SessionWatch.cfg \
  && sh formal/ios-session-watch/drift.sh check formal/ios-session-watch/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

## What it covers

`formal/ios-session-watch/covers.tsv` lists the regions: the whole state machine (`DeviceScreenFollower`), the escape sequence tracker and the poll loop around them. `DeviceWatchExplorer` (in `DeviceSessionWatchTests`) walks the real state machine against a small zmx with the same properties; `DeviceEscapeTrackerTests` and `DeviceSessionWatchTests` cover the tracker, the clock and real sockets. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

A few outputs, sizes and telling outputs; see `SessionWatch.cfg`. Time is not in the model: how often a screen may be sent (at most four a second while a window is dragged) and the quarter second wait are checked by `DeviceSessionWatchTests` on a clock the test moves. A size never returns to an earlier one in the model. "Telling" stands for the tracker becoming surer, or the sequence that leaves the alternate screen; what the tracker makes of real bytes is checked by its own tests. zmx is trusted to answer in order on one socket.

## Real bug or modelling error

Replay the counterexample as a script in `DeviceSessionWatchTests`. An order zmx or the kernel can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
