---
name: verify-model-claude-mcp-servers
description: Model-checks how Kage copies personal MCP servers between Claude accounts and never removes one by itself (accounts added or removed, folders made anew, a person's changes and removals, settings Claude Code refuses, a sync stopped after any step, a command that outlives its Kage) with TLA+, and checks the model still matches the code. Run it after changing ClaudeMCPSync, ClaudeMCPServerSync, ClaudeMCPSyncRecord, ClaudeMCPTrial, how ClaudeAccountsFeature starts and ends a sync, or how ClaudeAccountsClient reads, tries, adds and removes servers.
---

# Verify the MCP server sync model

## Properties

- **OnlyReplacements.** Kage takes a server out of an account only as the first half of a replacement it wrote down before, with the settings before beside it. Harm: a person's MCP servers and their keys are gone.
- **LateRemoveIsMended.** A `mcp remove` that outlived its Kage and ends before the next one looks at the account again is mended by that sync. Harm: the same.
- **LeftOutOnlyByAPerson, FoldersAreFilled, NextSyncFills.** A server Kage had seen in an account stays missing only where a person removed it; a folder made anew is filled by the next sync that ends. Harm: an account quietly stays without its servers.
- **GoneStaysGone.** What a person removed in an account isn't added there again. Harm: it keeps coming back.
- **AnEditIsKept, NoOwnCopy, NoChangeWrittenOver.** An edit goes round, what Claude Code makes of Kage's own add is no edit, and what a person changed since Kage read the account waits for the next sync. Harm: settings are replaced by older or shorter ones.
- **RefusedPutsBack, EverySyncEnds.** Refused settings bring the ones before back, and refusals never keep a sync going round. Harm: a server is missing, or `claude mcp` runs for ever.
- **AllHaveThem, ThenQuiet.** When nobody changes anything more, the next full sync gives every account every server it isn't gone or refused in, and the one after it writes nothing.

`formal/claude-mcp-servers/README.md` lists every case these let through, with its order, why, and what heals it. Add a line there with every exemption added to the model.

## Run

```sh
sh formal/claude-mcp-servers/tlc.sh formal/claude-mcp-servers/Servers.tla formal/claude-mcp-servers/Servers.cfg \
  && sh formal/claude-mcp-servers/drift.sh check formal/claude-mcp-servers/covers.tsv
```

About 3 minutes with two threads. Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

After changing the model also run `TwoStops.cfg` and `ThreeEvents.cfg` (longer), and `bash formal/claude-mcp-servers/reds.sh <folder for the logs>`: Kage 2.7.0, the design that guessed removals, and the design with one rule left out at a time must each fail.

## What it covers

`formal/claude-mcp-servers/covers.tsv`: all of `ClaudeMCPSync.swift`, `ClaudeMCPSyncRecord.swift`, `ClaudeMCPServerSync.swift` and `ClaudeMCPTrial.swift`, the arms of `ClaudeAccountsFeature` that start and end a sync, and the client's MCP commands. When `drift.sh check` exits 3, read the change, update the model if the behaviour changed, run TLC, and only then `sh formal/claude-mcp-servers/drift.sh record formal/claude-mcp-servers/covers.tsv` from the repository root. Never record to make the check pass without reading the change.

`ClaudeMCPSyncWalkTests` walks the real sync through every order of three events with a stop after every step; `ClaudeMCPLostServerTests` has the orders in which an earlier design lost a server.

## Bounds and assumptions

Main, one account and one added later; two servers, because one of them brings back the `mcpServers` key the other is judged by; two events and one stop or refusal (three and one, two and two in the longer runs). Saving one of Kage's files is one step. Two Kages never sync at once. Between Kage's second look and its command there is a moment in which a person's change can be written over or a removal can come back once.

Left out: an older Kage that synced in between (`ClaudeMCPSyncTakeoverTests`), a folder that is missing altogether and names Claude Code doesn't take (`ClaudeMCPParticipationTests`), and the kept file (`ClaudeMCPRemovedServersTests`).

## Real bug or modelling error

Replay the counterexample in `ClaudeMCPSyncWalkTests` or with `ClaudeMCPBench.afterStep`. A step the code cannot take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm.
