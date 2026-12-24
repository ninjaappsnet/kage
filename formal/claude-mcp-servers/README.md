# Kage's sync of personal MCP servers

Two servers in the `.claude.json` of up to three accounts, and Kage's sync of them, one step at a time: read, plan, try in an empty folder, look again, remove, add, write down. A person edits, removes, makes a folder anew, adds and removes accounts at any moment. Kage is stopped, and the account refuses, at any step. A command can outlive the Kage that started it.

| File | What it is |
| --- | --- |
| `Servers.tla`, `Servers.cfg` | the model, with 2 changes by people and 1 stop or refusal |
| `TwoStops.cfg`, `ThreeEvents.cfg` | the same with 2 and 2, and with 3 and 1 |
| `Today.cfg`, `Guess.cfg` | Kage 2.7.0, and the design of 5ec63e88; both lose servers |
| `reds.sh` | runs those two, and the design with one rule left out at a time; each has to fail |

## What the check lets through

Each case is one the properties leave out on purpose. "Healed by" names what puts it right again.

| Name in the model | The order | Why it is let through | Healed by |
| --- | --- | --- | --- |
| `touched` (LeftOutOnlyByAPerson) | A person removes the server, or the account's folder goes, before or while the sync reads. | The server is missing because of a person, so leaving it out is right for a removal. For a folder it would be wrong, so that has properties of its own. | A removal: nothing, it stays gone on purpose (R2). A folder: FoldersAreFilled and NextSyncFills check that it is filled. |
| `seenEmptied` (FoldersAreFilled) | The running sync has read the account, then its folder goes. | This sync can't know. | The next sync that ends. Checked by NextSyncFills, in `reds.sh` as missingTakenForGone. |
| `others` (FoldersAreFilled, NextSyncFills) | A folder is made anew, and a person adds a server there, or a command of Kage's that ended late does, before Kage's next sync. | The `mcpServers` key is back, so the servers missing there look removed by a person. contract.md, Not verified. Kage's own add in a sync that is stopped is not let through: `ownAddForgotten`. | Nothing by itself. They stay in the other accounts, and Settings names them: `settingsNamesWhatIsMissingWhereAndWhatToDoByHand`. |
| `person` (NextSyncFills) | A person sets or removes that very server in that very account while the sync that should fill it runs. | What stands there is the person's. | The person's own change; the next sync reads it. |
| `landed` (NextSyncFills) | A late command of Kage changes that very server in that very account while the sync that should fill it runs. | The late `mcp remove` is R1's open case, the late `mcp add-json` puts the server there. | See `lateGone` and `stray`. |
| `At(p) \notin acc` (NextSyncFills) | The account was removed in Kage, or added after the sync began. | The first has no records any more (R4), the second gets a sync of its own (R2). | The next sync, for an added account. |
| `agreed # 0` when a sync begins, and `sure` (NextSyncFills) | A folder is made anew that held a server Kage never saw there, and no account has it. | Kage has no settings it could give. | Nothing: Kage never knew it. |
| `StaysGone` (NextSyncFills) | Kage noted the server as gone in that account. It comes back there without Kage reading it, by a late command of Kage's or by a person, and the folder is made anew; then Kage's own add of another server brings the key back. All of that lies between Kage's last look at the account and the end of its add; a look that finds the server there again ends the note (ReadEndsTheNote, red `backIgnored`). | Kage reads a file with the key and without the server, as after the removal, and keeps its note. A server Kage last saw there still has to be filled: `keyNotLookedAt`, `ownAddForgotten` and `missingTakenForGone` in `reds.sh`. So has one noted gone when the key is missing as the sync begins. | Nothing by itself. For a late command the server is out where a person removed it. For a person who had just added it again it is a miss, named in contract.md. It stays in the other accounts, and Settings names it: `aServerNotedGoneThatKageNeverReadThereAgainStaysOutAfterAFolderMadeAnew`. |
| `stray` (AnEditIsKept, NoOwnCopy) | Kage is stopped during `mcp add-json`; the command ends after the next sync has begun. | Its settings can't be told from a person's edit; the first account's edit wins. contract.md, Not verified. | No server is lost (OnlyReplacements leaves nothing out here). A replaced edit is in the kept file for 90 days, and Settings names it. |
| `lateGone`, `passed` (LeftOutOnlyByAPerson, LateRemoveIsMended) | A `mcp remove` outlives its Kage and ends after the next Kage was done with that account. | The open case of contract.md, R1. | Nothing by itself. The server stays in the others, and Settings names it. A remove that lands before that look is not left out: LateRemoveIsMended. |
| `wish` (GoneStaysGone) | A person removes the server while a sync runs, while Kage is writing that server there, while a late command is still running, or after Kage was stopped in an add in that account and before its next sync. | contract.md, Not verified: such a removal can come back once. The model doesn't count one more case (after `Back` the server is unknown there, not last read in 1..4): a server noted gone that a person adds there again, that Kage's last look finds, and that the person removes again before the next sync. It comes back once with the others' settings: `aServerPutBackAtTheLookAndRemovedAgainComesBackOnce`. | The person removes it again; from then on GoneStaysGone holds. A server that is only owed there doesn't count: `aRemovalStaysWhereAnotherServerIsStillOwed`. |
| `IsRefused` (FoldersAreFilled, AllHaveThem), `refused` (NextSyncFills) | Claude Code refuses the settings in the trial. | They can't be given to that account (R2). | New settings are tried again. Settings names the refusal. |
| Refused in this sync, or `hopeless`: refused in an earlier one (NextSyncFills) | Every account that had the server loses its folder or its server, and each account that should get it again has refused the settings Kage knows. With `TwoStops.cfg`: a person removes it in main during a sync, the other account refuses main's settings, then its folder goes. With `ThreeEvents.cfg`: a person edits it to settings Claude Code refuses, then both folders go; the settings before the edit went with main's folder. | No account has it and none takes it. | Nothing by itself. Its last settings go into the kept file, and Settings names it (R4, R5). |
| `p \in writing` (NextSyncFills) | The trial takes the settings and the account refuses them. | The server is owed (R1). | Every later sync tries again. OnlyReplacements checks that it is written down as owed, AllHaveThem that a quiet sync leaves none. |
| `clean` (AllHaveThem, ThenQuiet) | A person's change, a stop, a refusal by the account or a late landing falls into the sync. | The rule is about syncs in which nobody changes anything (R1). | The next sync without one, which these two check. |
| `given[p] = obs[p]` (NoOwnCopy) | An account's settings equal what Kage gave in form 1 or 2, but Kage never recorded giving them there. | Then they are somebody's own settings, not Kage's copy. | Nothing to heal: the first edit wins (R2). |

Three more limits are not cases but bounds:

- Only server x is edited in two ways, removed or refused, and z is only added.
- At most 3 changes and 2 stops happen together.
- The model simply knows the form Claude Code saves the settings before in (`Saved(before[p])`). The product learns it by a trial, which runs before `mcp remove`. When that trial fails there is no replacement: refused, the account keeps its server and the new settings count as refused there; broken off, the next sync begins anew. This refusal isn't a step of the model. `ClaudeMCPTrialBeforeTests.swift` (in ClaudeMCPParticipationTests) runs it against the code.

## Why the trial of the settings before is no step of its own

It runs between `Next1` and `LookAgain`, where the model already allows every change by a person, every late command and every stop. It writes nothing to the account and nothing to Kage's file, so a stop in it leaves what `Stop` at `pc = "look"` leaves. After it Kage reads the account again (`LookAgain`) and replaces only what it had read and tried; an edit made meanwhile stays (NoChangeWrittenOver, and `anEditWhileItRunsIsNotWrittenOver`). A put-back runs no trial: the form was saved with the settings before, ahead of `mcp remove`. The stop between its add and what is written down after it is `StopInPutBack`.
