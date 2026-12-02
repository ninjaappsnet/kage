---
name: verify-model-remote-add-repository
description: Model-checks adding a folder, cloning or opening Home on a remote Kage host (viewer retries, host journal, snapshots, restarts on either Mac) with TLA+, and checks the model still matches the code. Run it after changing HostRepositoryJournal, HostRepositoryOperationsFeature, HostRepositoryRuntime, HostRepositoryRegistration, RemoteKageRepositoryOperation(s), RemoteKageFeature+RepositoryOperations, or the snapshot fetch generations in RemoteKageFeature.
---

# Verify remote add-repository requests

## Properties

- **NoDoubleRun.** A request is started at most once on the host, however often this Mac resends it. Harm: a retried clone clones twice, or a second registration fights the first.
- **NoFalseAdded.** This Mac shows "added" only for a project the host has. Harm: the user is told it worked and nothing is there.
- **NoFalseFailure.** This Mac shows "failed" only when this request's job never put the project in place and never will. Harm: the user retries, or gives up, while the project appears later.
- **OutcomesFinal.** Once added or failed, an operation never changes again (a late answer or an old snapshot can't flip it).
- **EveryRequestEnds.** Every request sent ends as added or failed, given that ssh eventually answers and snapshots keep coming.

## Run

```bash
sh formal/remote-add-repository/tlc.sh formal/remote-add-repository/AddRepository.tla \
  && sh formal/remote-add-repository/tlc.sh formal/remote-add-repository/AddRepository.tla formal/remote-add-repository/AddRepositoryRefused.cfg \
  && sh formal/remote-add-repository/drift.sh check
```

Needs Java (tlc.sh fetches a pinned tla2tools). About 2.5 minutes for `AddRepository.cfg` (two valid requests at one target, one of them Home: 2.4 M states) and 10 s for `AddRepositoryRefused.cfg` (one valid request beside one the host refuses). Exit 0: the properties hold in the model and the covered code has not changed since the last record. `drift.sh check` exit 3 means covered code changed: see "Keeping it true".

## What the model is

`formal/remote-add-repository/AddRepository.tla`; its header maps each action to code. In short:

- `Send` / `Retry` / `Timeout`: `RemoteKageFeature+RepositoryOperations` (`submit`, `retry`, `answered` with an ssh failure). A resend keeps the operation id.
- `Deliver`: `HostRepositoryRuntime.respond` + `HostRepositoryJournal.receive`, one main-actor step. The entry is journaled before the reply; the reply carries the entry's phase. A malformed request is refused unjournaled (`Invalid`); an operation older than `requestLifetime` without an entry is answered with no phase and never started (`expired`).
- `Finish` / `Register`: the clone effect and `HostRepositoryRegistration` (`saveRoot` puts the saved roots back when Kage can't read the folder, so a failed registration leaves nothing).
- `HostRestart`: `HostRepositoryJournal.recoverAfterLaunch` (running clones fail, registrations run again). `ViewerRestart`: `RemoteKageRepositoryOperations.restartedAfterLaunch`.
- `Answer`: `RemoteKageRepositoryOperations.answered`. `Poll`: `applySnapshot`, which reads a missing entry as pruned only from a snapshot fetched after the answer (`answeredGeneration` against `fetchGenerations`; the model's atomic Poll is that guard).
- `Expire` / `Prune`: `requestLifetime` (24 h) and `retention` (7 days). The model merges the two; that is sound only while `retention >= requestLifetime`, so a pruned operation is always one the host would no longer start.

Bounds: at most one lost request or answer, one restart of each Mac. Left out: the host's user removing the project afterwards; an old host (`needsUpdate`, final and outside the protocol); clock skew between the Macs beyond the 24 h window (a viewer clock more than 24 h behind makes every request expire: safe, it reports failed, but wrong); several targets (operations aimed at different folders don't interact except through `Busy`, which only fails the later one).

## When it fails

TLC prints the steps. Replay them against the code one action at a time (a TestStore test for the viewer, the `HostRepositoryJournal` tests for the host). A step the code can't take is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm, and don't change product code unless asked.

## Keeping it true

`formal/remote-add-repository/covers.tsv` lists the covered regions and `covers.tsv.sha256` their fingerprints. The sync commit is the last commit that changed `covers.tsv.sha256` (`git log -1 -- formal/remote-add-repository/covers.tsv.sha256`). When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `sh formal/remote-add-repository/drift.sh record`. Never record to make the check pass without reading the change.

## Proven

On 2026-12-02 each of these model mutations was made, caught by TLC, and restored (logs in the contract's `red/` folder): a host restart forgetting a registration; a timeout treated as final; a pruned entry ignored while waiting; an expired answer treated as final; a failed registration that keeps the saved root (7 steps, NoFalseFailure). The last one was found by replaying the model against the code: with git blocked on the host, `HostRepositoryRegistration` used to report failed and keep the root; `saveRoot` now restores the roots, pinned by `HostRepositoryRequestTests.aRegistrationKageCantReadLeavesTheSavedRootsAsTheyWere`.
