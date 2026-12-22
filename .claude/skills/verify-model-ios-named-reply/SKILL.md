---
name: verify-model-ios-named-reply
description: Model-checks writing to Claude from the iOS app over a file its conversation names (opening, closing and changing files, sending, sending again, the conversation changing, locking, leaving the app, dropped connections) with TLA+, and checks the model still matches the code. Run it after changing what the message box over a file sends, when such a file opens or closes, or what holds a waiting message back.
---

# Verify writing over a named file

`Reply.tla` holds the app's one message, the file over the chat, the chat's conversation and the Claude at the Mac, whose conversation changes at any moment.

## Properties

- **NamesTheFilesConversation, OnlyIntoTheFilesSession.** Harm: "yes, that one" answers a conversation that never showed the file.
- **AsksOnlyForWhatMayGo, NothingOnceTheChatShowsAnother.** Harm: a message goes out, or Face ID is asked for one, though the chat already shows another conversation.
- **OnlyFromTheTop.** Harm: a tap or a key meant for the file sends from the chat under it, or the other way round.
- **OnlyOverItsChat.** Harm: a file stays open over a terminal or another chat, with a box that writes elsewhere.
- **NoTextIsLost, SaysWhy, ACalmOneArrives.** Harm: the text is gone, comes back without a reason, or never arrives though nothing went wrong.

## Run

```sh
sh formal/ios-named-reply/tlc.sh formal/ios-named-reply/Reply.tla formal/ios-named-reply/Reply.cfg \
  && sh formal/ios-named-reply/drift.sh check formal/ios-named-reply/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. `sh formal/ios-named-reply/guards.sh <folder for the logs>` leaves out one guard of the design at a time and fails when a property doesn't notice. The same orders walk through the real reducers in `NamedReplyTests` (`noOrderSendsToAnotherConversationThanTheFilesOrLosesTheText`).

## What it covers

`formal/ios-named-reply/covers.tsv` lists the regions. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

See `Reply.cfg`. The gate compares only the session of a conversation, as `DeviceSayTyping` does, so one window stays open, and `guards.sh` shows it: a rewind the chat hasn't shown yet doesn't stop a message (`OnlyIntoTheFilesVersion`). It also shows that messages do arrive from over a file (`NothingIsTypedOverAFile` fails). Not in the model: Face ID and typing's locks (`verify-model-ios-typing-lock`), how the gate types (`verify-model-ios-chat-send`), and what covers the file, which is view state (`NamedReplyTests`, with real key events).

## Real bug or modelling error

Replay the counterexample in `NamedReplyTests`. An order the app, SSH or Claude can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
