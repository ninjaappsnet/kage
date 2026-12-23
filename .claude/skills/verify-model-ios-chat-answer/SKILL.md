---
name: verify-model-ios-chat-answer
description: Model-checks how a question of Claude is answered, and a shell command allowed or refused, from the iOS app (the waiting hook, Kage's list of open requests, the switches, the card, taps, answers at the Mac, two prompts at once, dropped connections, late and repeated answers, Kage or Claude ending) with TLA+, and checks the model still matches the code. Run it after changing Kage's Claude hook, ClaudeRequests, how the gate lists requests or passes an answer on, or the app's card.
---

# Verify the answering model

Two models: `Answer.tla` (requests, taps and answers; `Answer.cfg` for questions, `Allow.cfg` for commands, alone and beside a question) and `Sight.tla` (how the app learns whether its card, and the button below a command's last line, is seen while SwiftUI builds the card's view anew and the person scrolls).

## Properties

- **OnlyWhatWasMeant, ClaudeTakesWhatWasMeant.** Harm: an answer reaches another prompt than the one the person read, and Claude does something on the Mac nobody chose.
- **NothingWithoutATap.** Harm: the hook answers Claude by itself.
- **AtMostOnce, NeverIntoTheVoid.** Harm: the app says "sent" for an answer that was written over another one or to a hook that was gone.
- **SaysOnlyWhatIsKnown.** Harm: the app says an answer arrived, or didn't, when nobody can know it.
- **ClosedCardsClose.** Harm: a card keeps its buttons after its hook ended.
- **ReadInPeace.** Harm: a new question takes the place of the one being read.
- **ToldOnlyItsOwner.** Harm: a question reaches a Kage that doesn't have the tab (two Kages said "mine", or the tab moved on between "mine" and the question), and another Mac's or another window's devices answer it.
- **RunsOnlyWhatWasAllowed** (`Allow.cfg`). Harm: Claude runs a command although the person tapped Don't Allow, or tapped Allow Once on another one.
- **NothingAfterTheSwitch.** Harm: a command is allowed from a device after the person turned the switch off.
- **OnlyToThoseWhoAsk.** Harm: an app from before commands gets a list it can't read and shows no question any more.
- **TappedOnlyWhenWhole, NoStrayTap** (`Sight.tla`). Harm: a command is allowed whose last lines were never on the screen, or by a finger that was on its way when Allow Once came into sight.
- **SettledOnlyInSight, SettlesInTheEnd** (`Sight.tla`). Harm: a card takes a tap that was meant for what lay over it, or never takes one because the word of a view that is gone came after the new one was seen.

## Run

```sh
sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Sight.tla formal/ios-chat-answer/Sight.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/Answer.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/Allow.cfg \
  && sh formal/ios-chat-answer/drift.sh check formal/ios-chat-answer/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes about seventy minutes with `TLC_WORKERS=4`, two thirds of them for `Answer.cfg`. `sh formal/ios-chat-answer/guards.sh <folder for the logs>` leaves out one guard of the design at a time and fails when a property doesn't notice.

## What it covers

`formal/ios-chat-answer/covers.tsv` lists the regions. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

The card counts as seen only with nothing over it and with room to show a button (`Shows`, `Hides`); it settles after 0.7 s of that without a break, and what covers it takes the taps meanwhile. See `Answer.cfg`: two requests, two taps (of one device or two), two runs of Kage, one resend, one move of the tab (it leaves Kage, or another Kage has it). `Allow.cfg` has no move of the tab, an app that asks for commands or one that doesn't, the switch turned off at any moment, and of Kage starting anew, an answer sent again and a second tap only one per order (`OneAtATime`). `Sight.cfg`: a card of three parts, two cards one after the other; a closed card has no button and is put away from wherever it was scrolled to (`Closes`, `NextCardComes`). Assumed because it was measured, and checked against the installed Claude Code by `scripts/check-claude-answers.sh`: what a hook prints counts only for the request it was started for and only while that one is open, and an answer at the Mac may leave the hook waiting. The hook may end at any moment for any reason. Not in the model: time, typing being locked (`verify-model-ios-typing-lock`), and which requests the hook leaves alone (`ClaudeRequestHookTests`).

## Real bug or modelling error

Replay the counterexample as a test of `ClaudeRequests` or of the app's card. An order Claude Code, SSH or the sockets can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
