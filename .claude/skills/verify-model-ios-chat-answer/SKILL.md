---
name: verify-model-ios-chat-answer
description: Model-checks how a question of Claude is answered, a shell command or a file change allowed or refused, and a plan sent back with words but never approved, from the iOS app (the waiting hook, Kage's list of open requests, the switches, the last look at a file, the card, taps, answers at the Mac, two prompts at once, dropped connections, late and repeated answers, Kage or Claude ending), and when the app says that a change or a plan is too long to show, with TLA+, and checks the model still matches the code. Run it after changing Kage's Claude hook, ClaudeRequests, ClaudeWaits, how Kage reads the file of a change or looks at it a last time (ClaudeFileChangeReader, ClaudeChangeLastLook, ClaudeChangeAccess), how the gate lists requests or passes an answer on, or the app's cards (ClaudeChangeView and DrawnChange for a file change, ClaudePlanView, ClaudePlanFoot, DrawnPlan and PlanCardWords for a plan, ChatPlanLine for the line without a card).
---

# Verify the answering model

Two models: `Answer.tla` (requests, taps and answers; `Answer.cfg` for questions, `Allow.cfg` for commands, alone and beside a question, `Change.cfg` for file changes, alone and beside a question, a command or another change, `Plan.cfg` for plans, alone, beside a command and beside another plan, `Size.cfg` and `SizeTap.cfg` for changes and plans that get no card, most of them because they are too long, without and with a finger on the phone) and `Sight.tla` (how the app learns whether its card, and the button below a command's last line, is seen while SwiftUI builds the card's view anew and the person scrolls).

## Properties

- **OnlyWhatWasMeant, ClaudeTakesWhatWasMeant.** Harm: an answer reaches another prompt than the one the person read, and Claude does something on the Mac nobody chose.
- **NothingWithoutATap.** Harm: the hook answers Claude by itself.
- **AtMostOnce, NeverIntoTheVoid.** Harm: the app says "sent" for an answer that was written over another one or to a hook that was gone.
- **SaysOnlyWhatIsKnown.** Harm: the app says an answer arrived, or didn't, when nobody can know it.
- **ClosedCardsClose.** Harm: a card keeps its buttons after its hook ended.
- **ReadInPeace.** Harm: a new question takes the place of the one being read.
- **ToldOnlyItsOwner.** Harm: a question reaches a Kage that doesn't have the tab (two Kages said "mine", or the tab moved on between "mine" and the question), and another Mac's or another window's devices answer it.
- **RunsOnlyWhatWasAllowed** (`Allow.cfg`, `Change.cfg`). Harm: Claude runs a command or changes a file although the person tapped Don't Allow, or tapped Allow Once on another one.
- **NothingAfterTheSwitch.** Harm: a command or a file change is allowed, or a plan sent back, from a device after the person turned its switch off.
- **OnlyToThoseWhoAsk.** Harm: an app that doesn't know commands, file changes or plans gets a list it can't read and shows no question any more.
- **OnlyTheFileShown** (`Change.cfg`). Harm: Kage hands on an allowance although its last look found another file than the one the card was made from, or the same one at another place, or although time went by between that look and the hand-over, and Claude changes something nobody saw.
- **NoPlanIsApproved** (`Plan.cfg`, `Size.cfg`). Harm: Claude leaves plan mode and carries a plan out because of something a device sent, whatever an app may send.
- **OnlyAnAllowanceIsDropped.** Harm: a Don't Allow doesn't reach Claude because somebody touched the file.
- **ADropIsTheEnd, TheSameTapHearsTheSame, NoTapAfterADrop.** Harm: an allowance that was dropped takes effect after all, once the file is changed back or the card comes again, or the app tells the person two different things about one tap.
- **TheWordIsOfItsPrompt, TheWordGoesAgain** (`Size.cfg`). Harm: "too long" stands beside another prompt than the one it was said of, because a hook came late, one prompt followed another, or a list without the word never came.
- **TheWordIsAboutSize** (`Size.cfg`). Harm: the word tells of a file Kage guards, hides or can't read.
- **TheWordIsOfItsTab, TheWordFollowsItsSwitch, TheWordGoesOnlyToThoseWhoAsk** (`Size.cfg`). Harm: a device hears of a change or a plan after the tab left this Kage or the switch was turned off, or a published app gets something it never got.
- **TooLongGetsNoCard** (`Size.cfg`). Harm: a device answers a change nobody could read.
- **TappedOnlyWhenWhole, NoStrayTap** (`Sight.tla`). Harm: a command or a change is allowed whose last lines were never on the screen, or by a finger that was on its way when Allow Once came into sight, or turned on because the words for a refusal were cleared.
- **SettledOnlyInSight, SettlesInTheEnd** (`Sight.tla`). Harm: a card takes a tap that was meant for what lay over it, or never takes one because the word of a view that is gone came after the new one was seen.

## Run

```sh
sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Sight.tla formal/ios-chat-answer/Sight.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/Answer.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/Allow.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/Change.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/Plan.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/Size.cfg \
  && sh formal/ios-chat-answer/tlc.sh formal/ios-chat-answer/Answer.tla formal/ios-chat-answer/SizeTap.cfg \
  && sh formal/ios-chat-answer/drift.sh check formal/ios-chat-answer/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes two and a half to three hours with `TLC_WORKERS=4`: about an hour each for `Answer.cfg` and `Change.cfg`, a quarter of an hour each for `Allow.cfg` and `Plan.cfg`, six minutes for `Size.cfg` and two for `SizeTap.cfg`. `sh formal/ios-chat-answer/guards.sh <folder for the logs>` leaves out one guard of the design at a time and fails when a property doesn't notice. Its last row of `Change.cfg`, `afterTheLook`, is no guard: it shows that TLC finds the moment nobody claims anything about, between Kage's last look at the file and Claude's writing (`IsTouched` before `ClaudeWrites`). `theWordComes` is none either: it shows that the word does reach the app in `Size.cfg`. `ClaudeTooLongWalkTests` walks the real `ClaudeWaits` and `ClaudeRequestRuntime` through every order of five steps.

## What it covers

`formal/ios-chat-answer/covers.tsv` lists the regions. For file changes they are `ClaudeChange`, `ClaudeFileChangeReader` (`find`, which asks every guard), `ClaudeChangeLastLook`, `ClaudeChangeAccess`, `ClaudeRequests` (`handOver`: the look and the hand-over in one step) and, in the app, `ClaudeChangeView` and `DrawnChange`; for plans `ClaudePlan` (what counts as one, and that only words answer it) and, in the app, `ClaudePlanView`, `ClaudePlanFoot`, `DrawnPlan`, `PlanCardWords` and `ChatPlanLine`. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

The card counts as seen only with nothing over it and with room to show a button (`Shows`, `Hides`); it settles after 0.7 s of that without a break, and what covers it takes the taps meanwhile. See `Answer.cfg`: two requests, two taps (of one device or two), two runs of Kage, one resend, one move of the tab (it leaves Kage, or another Kage has it). `Allow.cfg` has no move of the tab, an app that asks for commands or one that doesn't, the switch turned off at any moment, and of Kage starting anew, an answer sent again and a second tap only one per order (`OneAtATime`). `Change.cfg`: the file may be changed, removed, made again, or lie behind a link, as often as it likes, each time while Kage has taken an allowance in and not decided it yet (`Receives`, then `LooksLast`), because a touch changes nothing but what the last look sees (`TouchesAnytime = TRUE` lets it happen at any moment and is far too big for two requests; for one request it passed on 2026-12-23). Kage works a card out over some time (`KageHasRead`). With two requests one of these per order: a restart, a resend, a second tap, the switch for changes turned off, an app that doesn't ask for changes; with one request and one tap all of them. Kage forgets a drop when it quits: the same tap then hears "closed", which the app draws as not known. `Sight.cfg`: a card of three parts, two cards one after the other, words for a refusal typed and cleared at any moment; a closed card has no button and is put away from wherever it was scrolled to (`Closes`, `NextCardComes`). Assumed because it was measured, and checked against the installed Claude Code by `scripts/check-claude-answers.sh`: what a hook prints counts only for the request it was started for and only while that one is open, and an answer at the Mac may leave the hook waiting. The hook may end at any moment for any reason. `Size.cfg`: two prompts, one of them at least without a card (beside a plan only a change or another plan, and never a hidden or an unreadable file), an app that asks for reasons or one that doesn't, and one of these per order: a restart, a resend, the switch, a move of the tab, a report made twice (`OneWithoutAFinger`). An app that doesn't ask for reasons gets one prompt there, because Kage tells it the same but for the word. `SizeTap.cfg`: the same without any of these, but with a finger on the phone (`OnlyAFinger`), and the request beside the change is a question. No run covers a finger on the card of a second change beside a change that is too long: with it the queue still grew after 23 million states. Claude's reports reach Kage late and in order. `Plan.cfg`: beside a plan stands a command or another plan, no question; one of these per order (`OneAtATimeBesideAPlan`): a restart, a resend, a second tap, a move of the tab, the switch for plans turned off, an app that doesn't ask for plans. Two plans may be open at once, because Claude starts both hooks of one message together (`.git/contracts/ios-chat-plan/facts/two-plans.log`), with one report for both. Assumed because it was measured on 2.1.357 (`.git/contracts/ios-change-too-large/FACTS.md`, `.git/contracts/ios-chat-plan/facts/plan-times.log`): Claude's state file tells of a prompt before its hook begins to run, and two changes of one tool are never open at once. Not in the model: time, the words on a card, so neither that a plan's words stay when the person leaves the chat and comes back (`ChatPlanTests+Walk` walks the real app through every order of that), typing being locked (`verify-model-ios-typing-lock`), and which requests the hook leaves alone (`ClaudeRequestHookTests`).

## Real bug or modelling error

Replay the counterexample as a test of `ClaudeRequests` or of the app's card. An order Claude Code, SSH or the sockets can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
