---
name: verify-model-claude-mcp-servers
description: Model-checks how Kage copies personal MCP servers between Claude accounts (accounts added or removed, folders made anew, a person's changes and removals, a sync stopped after any step) with TLA+, and checks the model still matches the code. Run it after changing ClaudeMCPSync, ClaudeMCPServerSync, ClaudeMCPSyncRecord, how ClaudeAccountsFeature starts and ends a sync, or how ClaudeAccountsClient reads, adds and removes servers.
---

# Verify the MCP server sync model

## Properties

- **OnlyAPersonRemoves.** Kage takes a server out of an account only when a person removed it in an account that had it at that account's own last finished sync. Harm: adding an account, or Kage quitting in the middle, deletes the person's MCP servers and their keys everywhere.
- **AnEditIsKept.** An edit wins over a removal in another account. Harm: new settings are lost, while a removal can be made again.
- **ARemovalArrives.** A removal goes to all accounts, also after a stop. Harm: the removed server keeps coming back.
- **NoChangeWrittenOver.** What a person changed since Kage read the account waits for the next sync. Harm: the change is gone without anybody having seen it.
- **AllAgree / ThenQuiet.** When nobody changes anything more, the next full sync leaves every account with the same servers, and the one after it writes nothing. Harm: `claude mcp` runs every 30 minutes for ever.

## Run

```sh
sh formal/claude-mcp-servers/tlc.sh formal/claude-mcp-servers/Servers.tla formal/claude-mcp-servers/Servers.cfg \
  && sh formal/claude-mcp-servers/drift.sh check formal/claude-mcp-servers/covers.tsv
```

About 6 minutes. Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed.

`TwoStops.cfg` allows two stops with three events. Two configurations must fail with OnlyAPersonRemoves: `Today.cfg` (the merge of Kage 2.7.0 against one common set) and `OpenLoss.cfg` (below).

## The one open loss

In an account that had synced, a folder made anew in which another server is added before Kage's next sync has the `mcpServers` key again, so what is missing there reads as removed. Claude Code gives no sign that the file is a new one. The model allows exactly this order (`open`); with `OpenLossCounts = TRUE` it is reported. `~/.config/kage/claude-mcp-removed.json` keeps the settings.

## What it covers

`formal/claude-mcp-servers/covers.tsv`: all of `ClaudeMCPSync.swift`, `ClaudeMCPSyncRecord.swift` and `ClaudeMCPServerSync.swift`, the arms of `ClaudeAccountsFeature` that start and end a sync, and the client's three MCP commands. When `drift.sh check` exits 3, read the change, update the model if the behaviour changed, run TLC, and only then `sh formal/claude-mcp-servers/drift.sh record formal/claude-mcp-servers/covers.tsv` from the repository root. Never record to make the check pass without reading the change.

`ClaudeMCPSyncWalkTests` walks the real sync through the same events, with a stop after every step.

## Bounds and assumptions

Main, one account and one added later; one server with two settings (servers don't affect each other: Kage handles them one by one); four events, one stop. Saving Kage's file is one step. Two Kages never sync at once, and a `claude mcp` command still running when Kage quits ends before the next launch reads. Between Kage's second look and its command there is a moment in which a person's change can be written over or a removal can come back once. After a stop, settings equal to those Kage was writing count as Kage's own.

Left out: an older Kage that synced in between (`ClaudeMCPSyncTakeoverTests`), a logout (it changes nothing a sync reads; the walk has it), and whether a copy of the settings was kept (`ClaudeMCPRemovedServersTests`).

## Real bug or modelling error

Replay the counterexample in `ClaudeMCPSyncWalkTests` or with `ClaudeMCPBench.afterStep`. A step the code cannot take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm.
