---
name: verify-model-ios-chat
description: Model-checks how the iOS app's chat follows a Claude conversation (pages, live rows, older rows, tab switches, dropped connections, /clear and /resume) with TLA+, and checks the model still matches the code. Run it after changing ChatFeature, ChatRows, ChatPresenter, DeviceChat, DeviceChatFollower, ClaudeConversationReader or ClaudeConversationLookup.
---

# Verify the chat model

## Properties

- **OnceAndInOrder.** Harm: a message is missing from the chat, shown twice, or shown in the wrong place.
- **OnlyTheTabOnScreen.** Harm: a message of another tab's conversation shows in this chat.
- **OnlyWholeRows.** Harm: half a message shows, or a row that is still being written is misread.
- **CatchesUp.** Harm: the chat stays behind the Mac, or waits forever for older messages.

## Run

```sh
sh formal/ios-chat/tlc.sh formal/ios-chat/Chat.tla formal/ios-chat/Chat.cfg \
  && sh formal/ios-chat/drift.sh check formal/ios-chat/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes about two minutes.

## What it covers

`formal/ios-chat/covers.tsv` lists the regions: on the device `ChatRows`, the parts of `ChatFeature` that open, leave and end a channel and take its pages, and `ChatPresenter`; on the Mac the poll loop, the follower, the reader's ways to find whole rows, and the lookup of the conversation a process is in. `inEveryOrderOfEventsEachMessageShowsOnceAndOnlyInItsTab` (in `ChatFeatureTests+Explorer`) walks the real reducer through every order of events within small bounds, against a gate written from the model; `DeviceGateChatTests` and `ChatFlowTests` run the real gate. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

Two tabs, three conversations of two rows, two channels, one request for older rows; see `Chat.cfg`. The constants in `Guards` name the checks the design rests on: leaving any one out must break a property. A conversation is a session id plus the file that holds it, so a replaced or rewritten file counts as another conversation. A channel's frames arrive in order; frames of a channel that was left can still arrive. Time, step details and the contents of rows are not in the model, so neither is a conversation Kage can't read (`unreadable`): the orders around it are walked by `everyOrderOfWritesSwitchesAndRequestsShowsEachRowOnce` in `DeviceGateChatTests+Follow`.

## Real bug or modelling error

Replay the counterexample as a script in `ChatFeatureTests`. An order SSH or Claude Code can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
