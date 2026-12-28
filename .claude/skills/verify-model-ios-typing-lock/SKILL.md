---
name: verify-model-ios-typing-lock
description: Model-checks typing from the iOS app (the app's Face ID and the one typing asks for later, the one typing connection, the attach to the session on screen, photos, actions such as Close Tab and Fit to This Screen, locking, and that nothing cut off by it still goes out) with TLA+, and checks the model still matches the code. Run it after changing TypingLockFeature, SendPermit, AppLockFeature, how AppFeature locks, or what ProjectsFeature tells typing, such as why a pull request action may no longer be sent.
---

# Verify the typing lock model

## Properties

- **TypingFollowsTheApp** (an action property). Harm: whoever picks up the phone after 5 minutes types without Face ID, because the app is still open. Typing unlocks only in the step that opens the app, or with a Face ID of its own asked for since; 5 minutes without use end that, whatever is touched afterwards.
- **NoStrayInput.** Harm: a key, a paste or a photo's path reaches an agent while typing looks locked or after 5 minutes without use, the screen is an old one or (a key or a paste) something is presented over the session, or reaches a session other than the one on screen when it was made or the photo was picked. A key may wait up to 100 ms for the character pressed before it, and a held key repeats, also one pressed in a cover that is gone by then. "1" approves something.
- **NoKeyWaitsUnderACover.** Harm: Return pressed for a session waits under what covers it, and answers what the agent asks once that is gone.
- **NoKeyOutlivesItsTurn.** Harm: a key pressed before typing locked is written once the next Face ID unlocks it, or asks for that Face ID.
- **LockedMeansNoConnection, LeftMeansNoConnection.** Harm: the Mac keeps a typing connection the phone shows as locked, or one the app left behind.
- **LocksOnlyForAReason** (an action property). Harm: the user is asked for Face ID again although they used the app a moment ago, because a connection dropped, a session ended or a Mac was forgotten. Only the 5 minutes, Lock Typing, a refused signature and leaving the app lock typing.
- **PromptsAreForTheUser** (an action property). Harm: Face ID comes up for nothing the user did, for a message the app sends by itself, again and again for one action, or while something else covers the session.
- **OnlyTheUserTriesAgain** (an action property), **RestingMacsAreLeftAlone.** Harm: a Mac that won't let this device type is dialled over and over, or a session that ended is opened again and again, by the app itself.
- **SentActionsOutliveTheirSession** (an action property). Harm: a Close Tab that worked is reported as one nobody knows the end of, because closing ended the attached session first.
- **OneConnectionAtATime.** Harm: typing connections pile up on the Macs, or one lives on that nothing closes.
- **AttachedToWhatIsShown.** Harm: typing goes to a session the user isn't looking at.
- **OpenMeansOpened.** Harm: input is written before the Mac opened the session, and gets lost.
- **AppOpenOnlyOnScreen, UnlockedOnlyOnScreen, UnlockedOnlyByThisFaceID.** Harm: a late or earlier Face ID opens the app or unlocks typing without the user.
- **OnePromptAtATime.** Harm: the user answers a Face ID prompt they didn't ask for, or one that typing no longer waits for.
- **StoppedMacsAreLeftAlone.** Harm: a Mac that refused this device or changed its identity is asked again by typing.
- **ActionsRunOnlyInTheirOwnTurn, WaitingOnlyForItsOwnTurn, RunningOnItsOwnMac.** Harm: a Close or Merge the user gave up on runs after a later unlock, after 5 minutes without use, or on another Mac.
- **NothingOutdatedRuns.** Harm: a Merge or Close confirmed for one pull request is sent after a snapshot showed another one, or the same one merged, closed or unable to take it; or Fit to This Screen resizes a session that is no longer on screen.
- **NothingGoesAfterItWasCutOff.** Harm: an allowance, a message or a photo still reaches the Mac after typing locked, the app was left, the Mac was forgotten or (a photo) another session was opened, because cancelling its work came to nothing: the work hadn't begun yet, or its SSH channel was still opening. Each action and each attach has a permit of its own, which the step that cuts it off withdraws and which is looked at right before each handing over (`late` holds what went too late).

## Run

```sh
sh formal/ios-typing-lock/tlc.sh formal/ios-typing-lock/TypingLock.tla formal/ios-typing-lock/TypingLock.cfg \
  && sh formal/ios-typing-lock/tlc.sh formal/ios-typing-lock/TypingLock.tla formal/ios-typing-lock/LateActions.cfg \
  && sh formal/ios-typing-lock/tlc.sh formal/ios-typing-lock/TypingLock.tla formal/ios-typing-lock/LateActionsTwoMacs.cfg \
  && bash formal/ios-typing-lock/guards.sh .build/typing-lock-guards \
  && sh formal/ios-typing-lock/drift.sh check formal/ios-typing-lock/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. On 2026-12-27 and 28, with seven threads, `TypingLock.cfg` took 26 minutes (36,991,240 distinct states), `LateActions.cfg` 12 minutes (22,206,694) and `LateActionsTwoMacs.cfg` about 35 minutes (57,161,908); `guards.sh` takes about as long as `LateActions.cfg`. It leaves out one part of the permit at a time, or puts back the design without one, and exits 0 only when TLC finds the harm each of them prevents.

## What it covers

`formal/ios-typing-lock/covers.tsv` lists the regions. `TypingLockExplorerTests` walks the real reducers of the whole app (`AppFeature` with the app lock, the projects, the view connections and typing) with scripted Macs and a scripted Face ID. It keeps its own record of what should have happened, checks the same properties after every event and sends late answers in every state it reaches: one walk with two sessions on one Mac, one with a session on each of two Macs. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

`TypingLock.cfg` doesn't follow what a cut-off action or photo still does; `LateActions.cfg` (one Mac with two sessions) and `LateActionsTwoMacs.cfg` (two Macs with one session each) do, with one Face ID for the app and one for typing, two connections, two attaches and three pieces of work on their way. That the look at the permit and the handing over are one step, and that the code looks where the model does, is left to `SendPermitTests`, `SendPermitFlowTests`, `TypingCutOffTests` and `SendPermitSourcesTests`. What was handed over before the cut-off may still arrive.

`TypingLock.cfg` has three sessions on two Macs, two Face ID prompts for the app and two for typing, two typing connections, two attaches, and any number of keys, photos and actions. On 2026-12-19 the model was also checked once with three typing connections (50,193,184 distinct states), before Lock Typing was added to it. An inactive scene (Face ID's own prompt, the app switcher) counts as on screen; `AppLockTests` checks the cover that goes up then. Anything presented over a session, the photo picker too, is the one variable `covered`: that the view notices it is checked with real key events in `TypingLockFeatureTests+Covers.swift`, on an iPhone and an iPad. What waits in the terminal's view, and that each key, its repeats and its text keep the session it was pressed for, is checked with real key events in `TypingLockFeatureTests+Keyboard.swift`. The first message of a conversation started here (`SendLater`, a `TypingAction` with a turn, contract ios-chat-start) goes out without a tap; when that is, and what takes it back, is in formal/ios-chat-start. Several actions running on one Mac count as one; the explorer runs two. An action that sends several requests one after the other (Mark All as Read) counts as one that runs longer. A snapshot may make a waiting action outdated, or right again, at any step; which changes do that is `ProjectsFeature.State.objection(to:)` for a pull request and `overFileObjections` for a message written over a file whose conversation isn't the chat's any more (formal/ios-named-reply), and `UnreadActionLockTests` walks them on the real app. The 5 minutes are not modelled as time: they can be over at any moment while typing is unlocked (`overdue`), before the timer says so, and any step may come in between; `TypingLockFeatureTests` checks the limit with a test clock and a date. A use that comes in time changes nothing in the model. What counts as a use is left to the tests: touches, scrolls and keys in the app's window (`UseWatchTests`), and a changed draft, because the on-screen keyboard has a window of its own (`writingAMessageIsUseThoughNothingIsSentYet`). The typing key may fail to sign with any Face ID at any time. A tab that gets another session counts as the user opening one. The model trusts the link: `closed()` returns only once the connection is gone, and a cancelled `open` ends too. Reasons shown to the user, sizes and drafts are left to the tests.

## Real bug or modelling error

Replay the counterexample as events in `TypingLockExplorerTests`. An order the app can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
