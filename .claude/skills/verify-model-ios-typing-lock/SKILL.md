---
name: verify-model-ios-typing-lock
description: Model-checks typing from the iOS app (Face ID for the app and for typing, the one typing connection, the attach to the session on screen, photos, actions such as Close Tab, locking) with TLA+, and checks the model still matches the code. Run it after changing TypingLockFeature, AppLockFeature, how AppFeature locks, or what ProjectsFeature tells typing, such as why a pull request action may no longer be sent.
---

# Verify the typing lock model

## Properties

- **NoStrayInput.** Harm: a key, a paste or a photo's path reaches an agent while typing looks locked, the screen is an old one or (a key or a paste) something is presented over the session, or reaches a session other than the one on screen when it was made or the photo was picked. A key may wait up to 100 ms for the character pressed before it, and a held key repeats, also one pressed in a cover that is gone by then. "1" approves something.
- **NoKeyWaitsUnderACover.** Harm: Return pressed for a session waits under what covers it, and answers what the agent asks once that is gone.
- **LockedMeansNoConnection, LeftMeansNoConnection.** Harm: the Mac keeps a typing connection the phone shows as locked. One stays only for actions already sent whose session ended, and never after the app is left.
- **SentActionsOutliveTheirSession** (an action property). Harm: a Close Tab that worked is reported as one nobody knows the end of, because closing ended the attached session first.
- **OneConnectionAtATime.** Harm: typing connections pile up on the Macs, or one lives on that nothing closes.
- **AttachedToWhatIsShown.** Harm: typing goes to a session the user isn't looking at.
- **OpenMeansOpened.** Harm: input is written before the Mac opened the session, and gets lost.
- **AppOpenOnlyOnScreen, UnlockedOnlyOnScreen, UnlockedOnlyByThisFaceID.** Harm: a late or earlier Face ID opens the app or unlocks typing without the user.
- **OnePromptAtATime.** Harm: the user answers a Face ID prompt they didn't ask for.
- **StoppedMacsAreLeftAlone.** Harm: a Mac that refused this device or changed its identity is asked again by typing.
- **ActionsRunOnlyOnTheirOwnFaceID, WaitingOnlyForItsOwnTurn, RunningOnItsOwnMac.** Harm: a Close or Merge the user gave up on runs after a later unlock, or on another Mac.
- **NothingOutdatedRuns.** Harm: a Merge or Close confirmed for one pull request is sent after a snapshot showed another one, or the same one merged, closed or unable to take it.

## Run

```sh
sh formal/ios-typing-lock/tlc.sh formal/ios-typing-lock/TypingLock.tla formal/ios-typing-lock/TypingLock.cfg \
  && sh formal/ios-typing-lock/drift.sh check formal/ios-typing-lock/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. A run takes one to four minutes (11,852,082 distinct states).

## What it covers

`formal/ios-typing-lock/covers.tsv` lists the regions. `TypingLockExplorerTests` walks the real reducers of the whole app (`AppFeature` with the app lock, the projects, the view connections and typing) with scripted Macs and a scripted Face ID. It keeps its own record of what should have happened, checks the same properties after every event and sends late answers in every state it reaches: one walk with two sessions on one Mac, one with a session on each of two Macs. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

Three sessions on two Macs, two Face ID prompts for the app and two for typing, two typing connections, two attaches, and two inputs, photos or actions. An inactive scene (Face ID's own prompt, the app switcher) counts as on screen; `AppLockTests` checks the cover that goes up then. Anything presented over a session, the photo picker too, is the one variable `covered`: that the view notices it is checked with real key events in `TypingLockFeatureTests+Covers.swift`, on an iPhone and an iPad. What waits in the terminal's view, and that each key, its repeats and its text keep the session it was pressed for, is checked with real key events in `TypingLockFeatureTests+Keyboard.swift`. Several actions running on one Mac count as one; the explorer runs two. An action that sends several requests one after the other (Mark All as Read) counts as one that runs longer. A snapshot may make a waiting action outdated, or right again, at any step; which changes do that is `ProjectsFeature.State.objection(to:)`, and `UnreadActionLockTests` walks them on the real app. The 5 minutes are not modelled as time: the model lets typing lock at any moment, and `TypingLockFeatureTests` checks the limit with a test clock and a date. The model trusts the link: `closed()` returns only once the connection is gone, and a cancelled `open` ends too. Reasons shown to the user, sizes and drafts are left to the tests.

## Real bug or modelling error

Replay the counterexample as events in `TypingLockExplorerTests`. An order the app can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
