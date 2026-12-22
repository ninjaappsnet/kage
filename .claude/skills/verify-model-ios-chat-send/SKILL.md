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
- **NoDraftIsLost.** Harm: a draft the person at the Mac had set aside is gone. Claude keeps one, so Ctrl+S on another text replaces it.
- **ShownIsInTheConversation.** Harm: the app says a message arrived that is not there. Two equal messages need two rows.
- **BackMeansNothingWasTyped.** Harm: the text is offered again although Claude may have it.
- **AnOutcomeStays** (an action property). Harm: "shown" or "back in the box" changes after the person has read it.
- **ACalmClaudeGetsIt.** Harm: a message to a Claude that does nothing else never arrives, or never shows. Once nothing can move any more, every message is shown.

## Run

```sh
sh formal/ios-chat-send/tlc.sh formal/ios-chat-send/Send.tla formal/ios-chat-send/Send.cfg \
  && sh formal/ios-chat-send/drift.sh check formal/ios-chat-send/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. On 2026-12-20 a run took 8 minutes with 4 workers (46,278,747 distinct states). `TLC_WORKERS=6` before the command leaves the other cores to other tests.

Five small configurations add what the large one leaves out: a screen that shows Claude's prompt as it was a moment ago (`Drawing`), a person who types at the Mac while a message goes in (`Typing`), one draft standing while another is set aside (`Drafts`, about four minutes), two messages of which the second one's gate sees the screens the first one left behind, with gates that end at any moment (`Late`, two minutes), and three such gates before their first words (`Marks`). All have to pass, the others in seconds:

```sh
for c in Drawing Typing Drafts Late Marks; do sh formal/ios-chat-send/tlc.sh formal/ios-chat-send/Send.tla formal/ios-chat-send/$c.cfg || echo "$c failed"; done
```

The windows that are left must stay visible. Each of these is violated on purpose, and "the order is gone" means the model no longer reaches it:

```sh
t="$(mktemp -d)"
for w in NoPromptTakesTheReturn NoPromptIsOpenAtTheLastLook NoReturnIsTakenInAnotherConversation NoMessageWaitsIntoAnotherConversation; do
  { cat formal/ios-chat-send/Windows.cfg; echo "INVARIANT $w"; } > "$t/$w.cfg"
  sh formal/ios-chat-send/tlc.sh formal/ios-chat-send/Send.tla "$t/$w.cfg" | grep -o "Invariant $w is violated" || echo "$w: the order is gone"
done
```

## Bounds and assumptions

The first message of a conversation started from the device goes the same way without a tap of its own (`TypingAction.turn`, contract ios-chat-start); here it counts as one with a tap, and when it goes is in formal/ios-chat-start. A message written over a file (contract ios-named-reply) goes the same way too, and is refused in more cases before its first key; those are in formal/ios-named-reply. Two messages with equal or different texts, two pieces each, two channels, two prompts or tools, two changes of conversation between two conversations, two Claude processes. Leaving out any constant in `Guards` breaks a property, with these exceptions: `ids` and `sendsOnce` guard the same thing, and only leaving out both does (checked 2026-12-19); `mark` is needed only where the screen lags (`Drawing.cfg`, `Late.cfg`), `markFirst` only in `Late.cfg`, where a second message meets such a screen, `rotates` only in `Marks.cfg`, which needs three gates to break without it, `screenLater` only in `Typing.cfg`, where somebody types at the Mac, `oneDraft` only in `Drafts.cfg` and `Late.cfg`, where two drafts are there, and `whiteSpace` only in `Drafts.cfg`, where a prompt of white space is there (checked 2026-12-21). `emptied` breaks nothing any more in `Late.cfg` and `Drafts.cfg`, because the first key destroys nothing; the gate still waits, as the contract says (checked 2026-12-20).

- A report counts as recent until its prompt shows in the state file or the tool runs without one. Measured, that takes at most 59 of the 250 ms. Two things report, both in the session's output, which the gate reads on the connection it types on: Kage's hooks (OSC 3008, only when they are in Claude's settings) and Claude itself (OSC 7501 `state=blocked`, 1 to 5 ms before the prompt, only when a terminal answered it as it started). Without both only the state file warns. A slower hook beside Kage's, or a classifier after the hooks, breaks this assumption for tools, and then Claude's own report and the state file warn.
- What was printed before a look has been read by then: the gate asks zmx for an answer first, and zmx passes on the output before it answers (600 of 600). After connecting it waits 250 ms before its first look, because it can't know what was reported before.
- Taken means that Claude has applied the keys. The gate can only see that they were read, so it pauses 30 ms before the next look. That this covers both the rest and the up to 6 ms by which the state file follows a prompt is an assumption: text was on the screen at most 13 ms after the gate saw it taken at a machine load of 80, but up to 106 ms at 110 to 140. It also assumes writes of at most 900 bytes; the terminal holds 1,022, and a larger write can look taken too early.
- Ctrl+S sets aside what stands in the prompt, at any length, and leaves shell mode; in an empty prompt it brings back what was set aside, and once more sets it aside again (238 of 238 drafts measured, up to 100 lines). Nothing is deleted. A first design deleted what came back with 31 Ctrl+U; with more than 16 rows the message joined the rest and would have run in shell mode.
- What the screen shows decides (`screen`, `screenLater`), but a screen can be older than the keys of the message before, also when those have been taken (`coming` holds the screens on their way, and Claude may leave some out). So the first key of a message is one character, the mark, alone (`markFirst`): it destroys nothing. The screen that shows what stood there before and the mark is later than every key before it. One that ends in the mark behind something else shows that the first screen was old; then another mark goes in from there. Only on such a later screen does the gate choose Backspace, Ctrl+S or Ctrl+U, and never Ctrl+S while another draft is set aside (`oneDraft`): then it takes its marks back and types nothing.
- The four marks take turns across all messages of a session (`rotates`), also after a gate that ended, or an old screen with an old mark could pass for a new one. The gate keeps the last one in `say.lock` before it types it: no byte means none was typed yet, and one that is no mark, or that can't be kept, ends the message before its next key; a word that ends in one counts too. Marks that an earlier message left behind alone over a draft set aside are taken away.
- A prompt of white space only (empty rows, or spaces with the cursor behind them; `blank`, `Drafts.cfg`): Ctrl+S doesn't set it aside, and with a draft set aside it brings that one back in its place (2.1.353, 2026-12-21). The gate types nothing into it (`whiteSpace`), with or without a draft set aside. White space the person types at the Mac before a message's first words (`spaces`, `Typing.cfg`) makes the gate take its mark back and type nothing. Leaving that take-back out breaks no property, because Ctrl+S on white space with nothing set aside changes nothing; the gate still never presses it there (DeviceGateSayTests). Spaces with the cursor moved back to the prompt's start can't be seen on the screen and are not in the model.
- The gate reads the screen again until it can tell or its time is up; the model ends a message when the screen is up to date and still can't be told.
- A prompt taller than the screen shows its last rows only. The looks before the later pieces and the Return then rest on those rows and on the look that saw the marks alone, which always sees the whole prompt. Rows in sight that are all empty don't make a tall prompt an empty one (`SayMarks.Sight`). The model sees all of it.
- That a screen can't be read at all, and that an open list hides whether something is set aside, is not in the model: the gate writes nothing then (`DeviceSayKeys`, `ClaudePrompt`).
- The model ends a message at a look that sees a recent report. The gate waits until 250 ms have passed without one and looks again, and ends the message when its time is up.
- A Return that no prompt takes sends what stands in the box. Two things in a text would break that, and `DeviceSayText.pieces` keeps them out: a backslash or "@" and a file's path at the very end, which a space follows now.
- A look is one step, the write after it another. This holds only if nothing is awaited after zmx's answer.
- A mark stands where the cursor is. Inside a draft that is not its end, and the gate finds it there (`SayMarks.leave`); the model has it at the end only.
- What takes a person longer than the gate needs between two looks (answering a prompt, starting or resuming Claude, typing at the Mac) happens only while no message is half typed. `Typing.cfg` drops this for typing: the next look sees the letters, those after the last look are left.
- That /clear keeps the prompt's text and the queue is assumed, not measured.
- Sending a message again that may have arrived or stands in the prompt is a new message that takes the place of the old one ("replaced"). A row of the old one then shows the new one: the text is in the conversation, and a new one that still waits for Face ID goes no further.
- A dropped connection and a locked app are one step, `Leaves`. Another tab or the list on screen changes nothing about a message on its way, so it is no step. A message is "waiting" until its line is handed to its own channel; one that was refused or lost before that comes "back" (HeldBack).
- Left out: white space the person types at the Mac after a message's first words, like letters typed after the last look (the gate compares words without white space, so it joins the message; `Typing.cfg` with `spaces` allowed there breaks NothingIsTypedAgainstASign and nothing else, checked 2026-12-21), a leftover ! and commands, the length of a text, the same text typed at the Mac by hand, several messages Claude reads as one row (`follow` takes them off together only when they make up the whole row), removing a message from the chat, and the reasons the app shows.

## When the drift check fails

Read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Real bug or modelling error

Replay the counterexample step by step against the gate's loop and the app's reducer. An order they, Claude or a person can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
