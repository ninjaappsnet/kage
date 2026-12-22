---
name: verify-model-ios-chat-start
description: Model-checks starting Claude in a folder from the iOS app with its first message (one tap opens at most one tab and types at most once, lost and late answers, a Claude that asks something at its start or is slow, typing locked or the chat covered or left before Claude is ready, the app ended, the tab closed at the Mac, the next Send) with TLA+, and checks the model still matches the code. Run it after changing how Kage or the gate opens such a tab, what the chat says while Claude starts, say's look, or the app's start and its delayed send.
---

# Verify the model of starting Claude

## Properties

- **AtMostOneTabPerTap, NothingAgainWithoutATap, OneEmptyTab.** Harm: Claudes nobody asked for work in the folder, or every try leaves one more empty one behind.
- **AtMostOncePerTap, BackMeansNothingWasTyped, AnOutcomeStays.** Harm: Claude gets a message twice, or gets it from a start the app had called off.
- **OnlyWhileThePersonLooks.** Harm: typing was locked, or something covered the chat, and the message goes out behind the person's back.
- **OnlyIntoItsTab, NothingWithoutALook, OnlyTheClaudeThatWasIdle.** Harm: the words go into another tab, answer the question whether to trust the folder, or run in the shell.
- **SaysOnlyWhatIsKnownOfTheTab, ShowsATabTheMacLists.** Harm: the app says a tab or a message is there, or isn't, when it can't know.
- **TheNextSendGoesToTheEmptyTab, AClosedTabIsLetGo.** Harm: the next Send leaves the empty tab standing, or goes on trying a tab that was closed at the Mac.
- **ACalmStartArrives.** Harm: a start nothing disturbs never gets its message to Claude.

## Run

```sh
sh formal/ios-chat-start/tlc.sh formal/ios-chat-start/Start.tla formal/ios-chat-start/Start.cfg \
  && sh formal/ios-chat-start/drift.sh check formal/ios-chat-start/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes one to two minutes with `TLC_WORKERS=4`. `sh formal/ios-chat-start/guards.sh <folder for the logs>` leaves out one guard of the design at a time and fails when a property doesn't notice, then checks that the five windows the design leaves open are still found.

## What it covers

`formal/ios-chat-start/covers.tsv` lists the regions. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change, and never when the change is a bug.

TLC checks the design, not the code, so it passes also when a change dropped one of the guards. Ask of each changed region whether it still does its part:

- `TypingLockFeature+Lock.swift`, `ActionOutcome.swift`: a request that was handed over and cut off is "not known", never "failed" (`doubtsTheTab`, `doubtsTheMessage`), and is not sent again (`opensOnce`, `saysOnce`). Every lock and unlock moves typing's turn on, which the delayed send is bound to (`staysWithTheTap`).
- `ClaudeLook.swift`, `ClaudeProcess.swift`, `TabClaudeSearch.swift`, `DeviceSay*.swift`: say types only into that tab's own idle Claude, in the conversation the app named (`looks`, `namesTheTalk`), and says what it typed.
- `ChatSendPresenter.swift`, `ChatSendWords.swift`, `SessionSaying.swift`: the first answer counts and stays; a lost one means "may have arrived". The delayed send goes the same way.
- `MacConnectionFeature.swift`: snapshots are counted when asked for, so the app can tell one asked for later (`laterList`).
- `WorktreeTerminalManager.swift`, `HostTabRuntime.swift`: a tab is opened under the id it was asked for, and an answer means it is there.

`Guards` without the dropped one, in a copy of `Start.cfg`, shows the harm.

The model was written before the product code: `claude-new`, the chat's "starting" and the app's start are in it and not yet in covers.tsv. Whoever writes them adds their regions.

## Bounds and assumptions

See `Start.cfg`: two taps, three changes of Claude (it starts, asks, ends, starts again), two tabs closed at the Mac, the app ended once, one folder, one Mac, one run of Kage. A request whose connection dropped may still be carried out at any later moment, or never. Assumed because it was measured on Claude Code 2.1.355 and is undocumented: its state file appears only once it is ready, not while it asks whether to trust the folder, and the session's id stays the same through the first message. Three taps, with two changes, one closed tab and one end of the app, passed once on 2026-12-22 (39.6 million states, 14 minutes); run that again after changing the spec, not for a drift check. Not in the model: time (60 seconds over is an event that may come at any moment of the wait), when typing locks (`verify-model-ios-typing-lock`; here it is one of the ways a request is cut off), and how say types and what it does when a prompt opens after its look (`verify-model-ios-chat-send`).

## Real bug or modelling error

Replay the counterexample as a test of the app's start or of Kage's list of ids. An order that Kage, SSH or Claude Code can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
