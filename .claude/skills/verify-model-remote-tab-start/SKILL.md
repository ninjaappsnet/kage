---
name: verify-model-remote-tab-start
description: Model-checks starting a not-started remote tab from this Mac (show or Attach sends kage host tab start, the answer, snapshot polls fresh or stale, the host closing the tab or its shell exiting) with TLA+, and checks the model still matches the code. Run it after changing RemoteKageFeature+TabSessions, RemoteKageTabStart, HostTabRuntime / HostTabRequest.effect, or selectTab / attachTab / detachTab / refreshScreen / fetchSnapshot / snapshotResponse / forget in RemoteKageFeature.
---

# Verify the remote tab start model

## Properties

- **AtMostOneStart.** At most one `kage host tab start` per tab is on its way (request or answer). Harm: showing a tab, the 5 s poll re-showing it and Attach would each send a start, so a slow host gets a pile of ssh calls.
- **AttachOnlyRunning.** A tab is attached only while the applied snapshot says its session runs. Harm: attaching before the session exists fails (the attach script refuses a session `zmx list` lacks) and the user sees a dead terminal.
- **NotStuck / StartSettles.** An answered start is settled by the first snapshot fetched after the answer (running: done, attach if asked; not running: failed with Retry). Harm: the preview says "Starting on <host>…" forever.
- **FailedStays.** A failed start keeps its reason and Retry until Retry or Attach sends a new start, a snapshot reports the session running, or the tab goes away. Harm: the reason flashes away on the next poll and the start is re-sent every 5 s.

## Run

```sh
sh formal/remote-tab-start/tlc.sh formal/remote-tab-start/RemoteTabStart.tla formal/remote-tab-start/RemoteTabStart.cfg \
  && sh formal/remote-tab-start/drift.sh check
```

About 5 s. Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

## What it covers

`formal/remote-tab-start/covers.tsv` lists the regions (the tab-session extension, `RemoteKageTabStart`, `HostTabRuntime`, `HostTabRequest.effect`, and `selectTab` … `detachTab`, `refreshScreen`, `fetchSnapshot`, `snapshotResponse`, `forget` in `RemoteKageFeature`). The sync commit is the last commit that changed `covers.tsv.sha256` (`git log -1 -- formal/remote-tab-start/covers.tsv.sha256`). When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `sh formal/remote-tab-start/drift.sh record formal/remote-tab-start/covers.tsv` (from the repository root, or `cd` there first). Never record to make the check pass without reading the change.

## Bounds and assumptions

One tab; 4 snapshot fetches, 3 starts, 2 host events (the host's user opens or closes the tab, or its shell exits). The host answers a start as started, refused (tab gone, or its session didn't appear within `HostTabRuntime.sessionWait`), or the ssh call fails before or after the host acted. "Started" is one step with the session existing because `HostTabRuntime.handle` (which `respond` awaits before replying) returns only once `awaitSession` sees the socket; if the code ever answers before that, the model is coarser than the code. Snapshots are sampled at any time between the fetch starting and its reply, and only the newest fetch's reply is applied (`fetchGenerations`), which the reducer bumps synchronously in `fetchSnapshot`. Left out: editing or removing a host (`forget` drops every start, screen error and close of that host together with its fetch generations, so nothing is left to settle; pinned by `editingAHostsAddressDropsItsStartsAlongWithItsFetchGenerations`), several tabs (starts are per tab and independent), the screen fetch itself, closing a tab from this Mac (it only changes the host's tab existence, which HostEvent covers).

## Real bug or modelling error

Replay the counterexample against the code one action at a time (a TestStore test in `RemoteKageTabStartTests` is quickest). A step the reducer cannot take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
