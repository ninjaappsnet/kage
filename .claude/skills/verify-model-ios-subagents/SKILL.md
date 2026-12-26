---
name: verify-model-ios-subagents
description: Model-checks what Kage knows about the subagents that run under a tab's Claude session (their starts and ends, the session's turns, its end or loss, the shell's prompt, a tab that falls asleep or is woken, a restart of Kage) with TLA+, and checks the model still matches the code. Run it after changing ClaudeSubagents, AgentPresenceFeature+Subagents, how AgentPresenceFeature takes reports, prompts, gone processes and restored records, or what tells it that reports may have got lost (WorktreeContentHost, LayoutSurfaceConduit, WorktreeTerminalManager).
---

# Verify the subagents model

## Properties

- **OnlyWhatWasLastSaidToWork.** Kage lists a subagent only while the last it was told about it is that it works. Harm: the phone shows a task that ended.
- **NoneOfAnEndedSession.** A report that belongs to an ended session brings none back. Harm: a finished session looks busy.
- **ANumberIsRight.** With nothing on its way, a number is the number that run. Kage has one only from the session's first "idle" or "done" on; after a restart of Kage and after a tab changed between its live terminal and the watcher it can't tell until the next one. Harm: the phone says two while three run, or "none" while one does.
- **NothingIsListedForAClosedTab.**
- **ItTellsOnceItCan.** After an "idle" or "done" Kage does have a number. Harm: the row never shows anything.

## Run

```sh
bash formal/ios-subagents/tlc.sh formal/ios-subagents/Subagents.tla formal/ios-subagents/Subagents.cfg \
  && bash formal/ios-subagents/drift.sh check formal/ios-subagents/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

Then the real reducer: `SubagentPresenceTests` has a test for each sentence, replays what the installed Claude Code reported, and `inEveryOrderANumberIsTheNumber` walks `AgentPresenceFeature` through every order up to its bound (`SubagentPresenceTests+Walk.swift`). `SubagentWayTests` holds that each change of a tab reaches the reducer.

After changing the model itself, also run `bash formal/ios-subagents/guards.sh <empty folder>` (about two minutes): it leaves out one guard of the design at a time and expects TLC to find the harm. Add a line there for every new guard.

## What it covers

The model was made before the code. `covers.tsv` lists the regions. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `drift.sh record` from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

One tab, two Claude sessions one after the other, two ids, two starts, two turns, two mishaps in all (a turn that ends in an error, a report lost, a subagent's report that arrives after its session's end, a tab that falls asleep or is woken, a restart of Kage), four reports on their way. Assumed:

- Claude Code says "idle" or "done" only while no subagent runs, "working" before a subagent says anything, and "clear" with the id at a subagent's end (measured on 2.1.358, 2026-12-24; `scripts/check-claude-subagents.sh` measures it again and a new Claude Code needs that).
- When a nested subagent ends and the one that started it goes on, Claude Code says "done" and "working" in the same instant. The one that goes on counts as a new start; the model has no nesting.
- Esc ends no subagent; it changes nothing Kage is told.
- What a session said before its end is read before Kage looks whether its process is gone, which it does every two seconds. The process number of an ended session can still be in the record when the next session's comes (the model counts one number a session, and has tabs with and without Kage's hooks); once Kage sees that one gone it can't tell until the next "idle" or "done", also when the next session was idle before. Without a known process the shell's prompt ends it, also after an "error", which Kage goes on showing.
- What the watcher of a sleeping tab had read when the tab was woken arrives late, marked as such (`ProgramStatusReport.isLate`): the reducer takes the report and its "can't tell" in one step, as the model does. Two events would let a snapshot fall between them.
- zmx keeps no report for a Kage that isn't there.

The walk of the real reducer has three variants (reports alone, each session's hooks, an inner Claude's hooks with one subagent that starts once). It allows one mishap only, and an error counts as one: it never has an error together with a lost report, a restart or a sleeping tab. The model has those pairs.

Not in the model: Kage's hook for a session's end (`session_end`) while another session's process number is in the record. The reducer then takes the number out and can't tell, as when it sees a process gone. Only the walk of the real reducer holds this, in its variants with hooks; one of them has a Claude started inside the other one's tab.

Not in the model either: a report that gets lost without anything telling Kage (the watcher's own connection to zmx breaking on an error, Kage's event buffer overflowing). Then a number can be too small until the next "idle" or "done". The walk and the model both have a lost report and hold that this mends it. How long anything takes, descriptions, their order and what leaves the Mac aren't in it either; `SubagentSnapshotTests` has those.

## Real bug or modelling error

Replay the counterexample against the code step by step with `SubagentKage` in `SubagentPresenceTests`. A step the code, zmx or Claude Code can't take is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
