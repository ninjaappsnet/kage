---
name: verify-model-ios-chat
description: Model-checks how the iOS app's chat follows a Claude conversation (pages, live rows, older rows, tab switches, dropped connections, rows Claude cuts off, /clear and /resume) with TLA+, and checks the model still matches the code. Run it after changing ChatFeature, ChatRows, ChatPresenter, DeviceChat, DeviceChatFollower, ClaudeConversationReader or ClaudeConversationLookup.
---

# Verify the chat model

## Properties

- **OnceAndInOrder.** Harm: a message is missing from the chat, shown twice, or shown in the wrong place.
- **OnlyTheTabOnScreen.** Harm: a message of another tab's conversation shows in this chat.
- **OnlyWholeRows.** Harm: half a message shows, or a row that is still being written is misread.
- **NoCutRowStays.** Harm: a message Claude took back (a rewind) stays in the chat.
- **CatchesUp.** Harm: the chat stays behind the Mac, or waits forever for older messages.
- **KeepsWhatItHas.** Harm: after a dropped connection the chat jumps and loads again what it showed, though nothing was cut. It may start over only when the page begins after the end of the last row the app has (`Reaches` in the model, `isReached(by:)` in `ChatRows`, the same comparison in `ChatWalk.startsOverForNothing`): then a row between them is missing.
- **EveryTurnEnds.** Harm: the gate reads on and on and the chat stands still. A turn a cut came into still ends by itself; it is read again at most once for each cut.

## Run

```sh
sh formal/ios-chat/tlc.sh formal/ios-chat/Chat.tla formal/ios-chat/Chat.cfg \
  && sh formal/ios-chat/drift.sh check formal/ios-chat/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes a few minutes; `TLC_WORKERS=4` in front leaves the Mac some room.

## What it covers

`formal/ios-chat/covers.tsv` lists the regions: on the device `ChatRows`, the parts of `ChatFeature` that open, leave and end a channel and take its pages, and `ChatPresenter`; on the Mac the poll loop, the follower and its names for a conversation, the open file and its size and time, the reader's ways to find whole rows, to mark one and to notice that the file's last one went away while it read, and the lookup of the conversation a process is in. `inEveryOrderOfEventsEachMessageShowsOnceAndOnlyInItsTab` (in `ChatFeatureTests+Explorer`) walks the real reducer through every order of events within small bounds, against a gate written from the model; `DeviceGateChatTests` and `ChatFlowTests` run the real gate, and `noRowThatIsCutWhileTheGateReadsStays` changes a real file before each single call the gate makes to it. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

Two tabs, three conversations, two channels, one request for older rows; three rows in a file while the others are empty, else two; two cuts, or one cut and another conversation begun. A third channel, so a second drop after rows that joined, only with one tab and one conversation (`IsSmallWithThreeChannels`). See `Chat.cfg` and `Small`. The constants in `Guards` name the checks the design rests on: leaving any one out must break a property. A conversation is a session id plus the file that holds it, so a replaced file counts as another conversation. A row is its place and the number of cuts made before it was written, and all rows are equally long, so a new row can begin exactly where a cut one began; a cut that leaves no row ending where the app's last one did is in `DeviceGateChatTests+Cuts`. Every channel is a gate process that knows nothing of the ones before it. Not told apart: a cut whose new rows are the same bytes at the same places. The gate begins a turn with the file's last row, reads a page row by row, and looks at that last row again at the end; a cut finds it at any point in between (`endStands`). Rows are read whole in the model: half of one read before a cut and half after is in `noRowThatIsCutWhileTheGateReadsStays`, as is that the file's size and time are read before anything else of a turn, which is why a cut during a look that finds nothing is seen by the next one. A cut comes into a turn only while the other files are empty, because no other file has a bearing on it. What happens in a tab that isn't on screen is left out: nobody reads it before the tab is on screen. The design assumes that Claude cuts only the end of its file and appends, and never changes a row in place; its files are undocumented, so look at this first when a new Claude Code version shows rows it has taken back. A channel's frames arrive in order; frames of a channel that was left can still arrive. What a channel says before it first opens about a Claude that isn't ready (`starting`, contract ios-chat-start) carries no rows and changes none, so it is left out; when such a tab counts as a chat, and in which session, is in formal/ios-chat-start. Time, step details, what a message names and the contents of rows are not in the model, so neither is a conversation Kage can't read (`unreadable`): the orders around it are walked by `everyOrderOfWritesSwitchesAndRequestsShowsEachRowOnce` in `DeviceGateChatTests+Follow`.

## Real bug or modelling error

Replay the counterexample as a script in `ChatFeatureTests`. An order SSH or Claude Code can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
