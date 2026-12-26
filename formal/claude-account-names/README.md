# Which login's status and usage Kage shows after a /login

One folder of Claude Code, the login in it, and what Kage shows for it. The model came before the code (contract claude-account-names, R1): nothing here describes product code yet. So there is no `covers.tsv`, and the `drift.sh` half of R1's check can't pass before the code exists.

| File | What it is |
| --- | --- |
| `LoginNames.tla`, `LoginNames.cfg` | the model; one login or logout and one mishap (a login that ends by itself, an unreadable file, or a restart of Kage). R1's check, about a minute |
| `TwoLogins.cfg` | two logins or logouts and one mishap, about ten minutes. Run it after a change of the model |
| `ShortTicks.cfg` | ticks of 2 s in place of 5 s, the two writes up to 8 s apart, no mishap |
| `designs.sh` | three designs, each write order, each property |
| `guards.sh` | takes out one safeguard at a time; TLC has to find the harm |

Questions, answers, renewals, status polls and usage refreshes come at any moment and as often as they like in every size, and take any time.

## The answer

A /login writes the Keychain and `.claude.json`, in an order nobody has measured. TLC, 2026-12-26, one login or logout, no mishap:

| Property | contract's bullets, Keychain first | contract's bullets, file first | usage waits, Keychain first | usage waits, file first | all waits, either order |
| --- | --- | --- | --- | --- | --- |
| NothingOfTheOneBefore | holds | holds | holds | holds | holds |
| UsageIsTheirs | holds | **fails** | holds | holds | holds |
| UsageRightAtRest | holds | **fails** | holds | holds | holds |
| StatusIsTheirs | holds | **fails** | holds | **fails** | holds |
| NoFalseAlarm | holds, fails with a restart | **fails** | holds | holds | holds |
| SeenAtTheNextLook, NeverBack | holds | holds | holds | holds | holds |
| ThenRight | **fails** | **fails** | holds | holds | holds |

- **Contract's bullets** (`asks`): the status is asked at once, "logged in" is shown and usage fetched, "logged out" is asked again after 10 s.
  - File first: the file names bob, the Keychain still holds ann. The status says logged in, the fetch uses ann's token, the identity is bob before and after it. Ann's usage stands under bob's name, and no look changes that, because the file doesn't change again. It ends at the next fetch: 5 minutes with the panel on screen, up to 30 without it.
  - Either order: a logout seen between its two writes is answered "logged in" and isn't asked again before the next poll.
- **Usage waits** (`usageWaits`, the remedy named in FACTS.md): usage is right, but for up to 10 s the plan and the end date of ann's login stand under bob's name, and a reminder can go out from them.
- **All waits** (`allWait`, the design to build): after a changed identity the folder says "Checking…" for 10 s. Then the status is asked, once, and after it usage. The name changes at once.

## What the design needs

Each line is a guard of the model; without it TLC finds the harm.

| Guard | Rule | Harm without it |
| --- | --- | --- |
| `look` | the file is looked at every 10 s | the new login isn't noticed |
| `after` | the identity is read before and after each question; an answer counts only when both are the one Kage knows | another login's usage or plan under the old name |
| `cancel` | a changed identity drops the status and usage questions on their way | an answer asked for under the login before is shown |
| `readOrder` | all reads of a folder's identity go through one place that numbers them; an older one that arrives late changes nothing | the name jumps back |
| `pollsWait` | a poll, or a refresh after a login or logout in Kage, asks nothing during the 10 s | the login before's plan under the new name |
| `fetchOnlyIn` | every way to a fetch, the one after a renewal too, asks whether the folder is logged in and not waiting. Today `refreshUsage` asks neither | the old usage under the new name |
| `throttle` | a changed identity ends the minute between two fetches | no usage for the new login until the next refresh |
| `identity` | "logged in" without an identity in the file is not said of the remembered name, and fetches nothing | another login's plan under that name |
| `youngFile` | at launch, and when the second account is added, a file written in the last 10 s counts as changed | the file-first gap again |
| `unread` | an answer with an unreadable file before or after it is dropped; the status is asked at the next look that can read | another login's usage under the old name |

A renewal (`claude doctor`) is never stopped: Claude Code may have spent the old token and not written the new one. The model lets one end at any moment, also after the login it was begun for.

## What the check lets through

- **Between the two writes, Keychain first.** An answer can belong to the new login while the file names the old one. It ends at the look that sees the file (`Ahead`). The contract says so.
- **A poll inside a /login Kage can't see yet**, before the file is touched or by the same person: it can say "logged out" and remind once, wrongly (`NotEvenAnUnseenOne`, red on purpose). So it is today. Asking every "logged out" a second time would make that rarer, not impossible.
- **A login that ends, or comes back as the same person**, changes nothing in the file; Kage learns it at the next poll (`silent`).
- **A failed status after a change** shows as failed until the next poll.

## Bounds and assumptions

- The two writes of a /login lie less than 10 s apart. The check holds for 5 s and, with short ticks, for 8 s; at 10 s it fails (`Gap=2` in `guards.sh`). **Not measured.** The planned watch of one /login sees only `.claude.json`, so it shows neither the order nor this time.
- A /login may clear both places first, in either order.
- After `.claude.json` was written, or could be read again, at least 15 s pass before the next login or logout in that folder. Without it a login can come and go between two looks (`Rest=0`).
- What `claude auth status` says in the middle of a /login is unknown, so both answers are possible there.
- Claude Code's own lock keeps a renewal from writing the old login back over a new one, and a running session leaves a new identity alone (seen once, FACTS.md).
- A read of the file reaches the reducer within 5 s.
- Names, the names file, several folders and what a running session uses aren't in the model.

## Run

```sh
bash formal/claude-account-names/tlc.sh formal/claude-account-names/LoginNames.tla formal/claude-account-names/LoginNames.cfg
bash formal/claude-account-names/guards.sh <empty folder>
bash formal/claude-account-names/designs.sh <empty folder>
```
