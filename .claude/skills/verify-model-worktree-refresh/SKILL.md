---
name: verify-model-worktree-refresh
description: Model-checks how this Mac's worktree list is read again (the 30 s / 60 s timer, coming to the front, a gone folder, the user's refresh, projects added or removed while a read runs, slow git and slow Remote SSH) with TLA+, and checks the model still matches the code. Run it after changing RepositoryLoads / TrackedRepositoryLoads, ProjectChanges, AppFeature+WorktreeRefresh, MainWindowWatch, the app delegate's launch and activation, or how RepositoriesFeature loads, adds (openRepositories, addResolvedRoots, Home Terminal, a host registration) or removes (repositoriesRemoved, removeRemoteRepository, removeFailedRepository) projects.
---

# Verify the worktree refresh model

## Properties

- **TimerWaits.** A tick never cancels a running read (local or Remote SSH) and never starts one beside another. Harm: on a loaded Mac, where reading takes longer than the interval, every tick would cancel the read and the list would never change again.
- **BoundedWait / ChangeIsShown.** A worktree added or removed outside Kage is shown after at most `2 * Slow + 1` ticks (`Slow`: how many ticks one read may span), plus `Slow` for each click, activation, gone folder or removal that starts a read of its own, plus one more full wait for each project added meanwhile. Harm: rows of removed worktrees stay, new ones never appear.
- **AskedIsComing / AskedIsAnswered / FollowUpIsTriggered.** A refresh the user, an activation or a gone folder asked for is never lost while there is a project to read: a read that started after it runs or is owed, and something is still running that will start it. Harm: the click does nothing.
- **RemovedStaysRemoved.** No read brings back a project the user removed, whenever it began, also when no project is left. Harm: the removed project is in the sidebar again.
- **KeptStays.** No read drops a project that was shown or added while it ran, nor replaces the launch load's projects by the empty list from before it. Harm: a project just added vanishes, or the sidebar is empty.
- **SavedAgrees.** The saved projects agree with both once nothing is being added. Harm: the removed project is back, or the added one gone, after the next launch.

## Run

```sh
sh formal/worktree-refresh/tlc.sh formal/worktree-refresh/WorktreeRefresh.tla formal/worktree-refresh/WorktreeRefresh.cfg \
  && sh formal/worktree-refresh/drift.sh check formal/worktree-refresh/covers.tsv
```

About 2 minutes. Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

After changing the model itself, also run it with `TwoChanges.cfg` (two outside changes, about 1 minute) and `TwoProjects.cfg` (two projects, both removed, about 15 minutes) in place of `WorktreeRefresh.cfg`.

## What it covers

`formal/worktree-refresh/covers.tsv` lists the regions: all of `RepositoryLoads.swift`, `ProjectChanges.swift`, `AppFeature+WorktreeRefresh.swift` and `MainWindowWatch.swift`; the arms of `RepositoriesFeature` that load, add and remove projects; Home Terminal, the nested folder prompt and the host registration, which add projects beside them; the saved roots; and in `AppFeature` and the app delegate the user's refresh, the scene phase, the order of the reducers, and launch and activation. When `drift.sh check` exits 3 (an upstream sync can cause it), read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `sh formal/worktree-refresh/drift.sh record formal/worktree-refresh/covers.tsv` from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

One project and one that can be added, one removal, one outside change, one click, one activation or gone folder, a read spanning at most two ticks; the two other configurations widen one of these each. Every read ends: `git` that hangs forever (a dead network volume) would hold the timer back until the user refreshes; a Remote SSH read is bounded by `remoteLoadTimeout` (10 s per repository). A cancelled effect's end is counted some time later, which TCA guarantees by running the second effect of `.concatenate` after the first completes or is cancelled. An activation during the launch load asks for nothing, because that load is the refresh. A read's result reaches the reducer in the same turn of the main actor in which it was corrected. A removal is saved before a read that starts after it looks at the saved projects (both take microseconds, a user does one at a time).

Left out: which interval is running (the properties count ticks, not seconds; `WorktreeRefreshScheduleTests` pins 30 s and 60 s, the closed window, and that every kind of read that ends early is counted out); `openRepositories`, which adds a project in the slot instead of beside it and is corrected and saved the same way (`aProjectRemovedWhileAnotherIsAddedStaysRemovedAndTheNewOneStays`); a refresh by the user that cancels it before it has its result, which shows the project only after the next launch, as before.

## Real bug or modelling error

Replay the counterexample one action at a time in `WorktreeRefreshScheduleTests` (`ControlledListing` holds a read open, `SteppedClock` never moves past a timer that hasn't lain down). A step the code cannot take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
