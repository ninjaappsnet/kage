---
name: verify-model-ios-chat-send
description: Model-checks sending a message from the iOS app's chat to Claude (the looks before each write, the pieces and the Return, dropped channels, prompts, /clear, Claude ending, what the app says about a message) with TLA+, and checks the model still matches the code. Run it after changing the gate's kage1 say loop, its look, how keys reach the session, or how the app follows a sent message.
---

# Verify the chat sending model

`covers.tsv` lists both sides. The app's: Sends is `ChatSendPresenter.send`, GoesOut and HeldBack are the typing lock's way with an action (its own model is `formal/ios-typing-lock`) and `SessionSaying`, Hears is `ChatSendPresenter.hear`, Leaves what `TypingLockFeature.cutOff` answers, SeesRow `ChatSendState.follow`, GivesUp `ChatSendPresenter.giveUp`.

## Properties

- **AtMostOncePerTap.** Harm: Claude gets a message twice for one tap.
- **NothingRunsInTheShell.** Harm: the phone's words run as a command, because Claude ended or was stopped and the shell took text and Return.
- **ReturnOnlyMeetsWhatShowedAfterTheLastLook.** Harm: the Return answers a question or allows a tool though the Mac could have known of it. The one order left: the prompt opens after the whole text was taken, and the first sign a look can read (a report in the session's output, or the state file) comes after the last look.
- **NothingIsTypedAgainstASign.** Harm: words land in a shell, a prompt or another conversation though the look before could have known.
- **NothingJoinsAMessage.** Harm: Claude reads two messages, or a draft from the Mac and a message, as one. A shell draft that joins would even run the message as a command.
- **ShownIsInTheConversation.** Harm: the app says a message arrived that is not there. Two equal messages need two rows.
- **BackMeansNothingWasTyped.** Harm: the text is offered again although Claude may have it.
- **AnOutcomeStays** (an action property). Harm: "shown" or "back in the box" changes after the person has read it.
- **ACalmClaudeGetsIt.** Harm: a message to a Claude that does nothing else never arrives, or never shows. Once nothing can move any more, every message is shown.

## Run

```sh
sh formal/ios-chat-send/tlc.sh formal/ios-chat-send/Send.tla formal/ios-chat-send/Send.cfg \
  && sh formal/ios-chat-send/drift.sh check formal/ios-chat-send/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. On 2026-12-19 a run took seven minutes with 4 workers (26,599,427 distinct states). `TLC_WORKERS=6` before the command leaves the other cores to other tests.

The windows that are left must stay visible. Each of these is violated on purpose, and "the order is gone" means the model no longer reaches it:

```sh
t="$(mktemp -d)"
for w in NoPromptTakesTheReturn NoPromptIsOpenAtTheLastLook NoReturnIsTakenInAnotherConversation NoMessageWaitsIntoAnotherConversation; do
  { cat formal/ios-chat-send/Windows.cfg; echo "INVARIANT $w"; } > "$t/$w.cfg"
  sh formal/ios-chat-send/tlc.sh formal/ios-chat-send/Send.tla "$t/$w.cfg" | grep -o "Invariant $w is violated" || echo "$w: the order is gone"
done
```

## Bounds and assumptions

Two messages with equal or different texts, two pieces each, two channels, two prompts or tools, two changes of conversation between two conversations, two Claude processes. Leaving out any constant in `Guards` breaks a property, with two exceptions (checked 2026-12-19): `ids` and `sendsOnce` guard the same thing, and only leaving out both does; and without `oneWrite`, with the keys that set a draft aside in a write of their own, nothing breaks as long as `deletes` is there.

- A report counts as recent until its prompt shows in the state file or the tool runs without one. Measured, that takes at most 59 of the 250 ms. Two things report, both in the session's output, which the gate reads on the connection it types on: Kage's hooks (OSC 3008, only when they are in Claude's settings) and Claude itself (OSC 7501 `state=blocked`, 1 to 5 ms before the prompt, only when a terminal answered it as it started). Without both only the state file warns. A slower hook beside Kage's, or a classifier after the hooks, breaks this assumption for tools, and then Claude's own report and the state file warn.
- What was printed before a look has been read by then: the gate asks zmx for an answer first, and zmx passes on the output before it answers (600 of 600). After connecting it waits 250 ms before its first look, because it can't know what was reported before.
- Taken means that Claude has applied the keys. The gate can only see that they were read, so it pauses 30 ms before the next look. That this covers both the rest and the up to 6 ms by which the state file follows a prompt is an assumption: text was on the screen at most 13 ms after the gate saw it taken at a machine load of 80, but up to 106 ms at 110 to 140. It also assumes writes of at most 900 bytes; the terminal holds 1,022, and a larger write can look taken too early.
- The write that sets a draft aside holds its keys and the first words together, as `oneWrite` says. Claude obeys the keys only while that write is under 64 bytes; above that the message joins the draft.
- A shell draft that was set aside does not come back after the Return, so the next message's Ctrl+S brings it into the prompt. The 31 Ctrl+U and the Backspace behind it delete it again (`deletes`), up to 16 lines as they stand on the screen; a pasted draft counts as one. A longer one typed by hand would join, in shell mode: the one way known in which the phone's words run as a command. Wrapped rows count, so a narrow session reaches 16 sooner. It is not in the model.
- The model ends a message at a look that sees a recent report. The gate waits until 250 ms have passed without one and looks again, and ends the message when its time is up.
- A Return that no prompt takes sends what stands in the box. Two things in a text would break that, and `DeviceSayText.writes` keeps them out: a backslash or "@" and a file's path at the very end, which a space follows now.
- A look is one step, the write after it another. This holds only if nothing is awaited after zmx's answer.
- What takes a person longer than the gate needs between two looks (answering a prompt, starting or resuming Claude, typing at the Mac) happens only while no message is half typed.
- Ctrl+S sets aside what stands in the prompt, and in an empty prompt brings back what was set aside, which the keys then delete (Ctrl+Y at the Mac brings it back). That /clear keeps the prompt's text and the queue is assumed, not measured.
- Sending a message again that may have arrived or stands in the prompt is a new message that takes the place of the old one ("replaced"). A row of the old one then shows the new one: the text is in the conversation, and a new one that still waits for Face ID goes no further.
- A dropped connection and a locked app are one step, `Leaves`. Another tab or the list on screen changes nothing about a message on its way, so it is no step. A message is "waiting" until its line is handed to its own channel; one that was refused or lost before that comes "back" (HeldBack).
- Left out: a leftover ! and commands, the length of a text, the same text typed at the Mac by hand, several messages Claude reads as one row (`follow` takes them off together only when they make up the whole row), removing a message from the chat, and the reasons the app shows.

## When the drift check fails

Read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Real bug or modelling error

Replay the counterexample step by step against the gate's loop and the app's reducer. An order they, Claude or a person can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
