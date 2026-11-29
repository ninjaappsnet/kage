# Remote Kage hosts: bell and pull requests

Status: released in 2.0.0 (2026-11-29, PR #23 merged as 239f8352); verified in
the dev sandbox against a fake host CLI on mini-1. End to end against a host
running this build waits on a release (ssh to this Mac is off, so no loopback). Decisions (user,
2026-11-29): remote notifications show where local ones do (sidebar rows +
toolbar bell / inspector), reading here marks read on the host too, and pull
requests come from the host's snapshot (no `gh` on this Mac).

## Findings

- The host already loads pull requests for every repository when tracking
  turns on (`WorktreeInfoWatcherManager.setPullRequestTrackingEnabled`), then
  refreshes on branch / file changes, so its sidebar state carries a PR per
  worktree. The snapshot reuses that; it is as fresh as the host's own sidebar.
- The inspector is one global `.inspector` in `WorktreeDetailView` bound to
  the local selection; `toggleInspectorPane` / `setInspectorPresented` are
  plain state toggles. One appended `ViewModifier` on
  `WorktreeStatusInspectorContainer(...)` can return remote content instead of
  `content` for a remote selection (one upstream line).
- The CLI finds the app by `SUPACODE_SOCKET_PATH` or the single live socket
  in `/tmp/supacode-<uid>`.

## Wire (HostSnapshot, optional fields, no schemaVersion bump)

Nil means an older host: never render it as "no notifications".

- `Worktree.unreadNotificationCount: Int?` (host's unseen counters).
- `Worktree.notifications: [Notification]?`: unread only, newest first, at
  most 10 per worktree, body cut to 300 characters (polled every 5 s).
  `Notification { id, tabID?, title, body, createdAt (Unix seconds), isRead }`.
- `Worktree.pullRequest: PullRequest?`: a fork-owned DTO (number, sigil,
  title, state, isDraft, url, review decision, checks capped at 30), mapped
  back to `ForgePullRequest` on the viewer. `ForgePullRequest` stays as is.

## Host command

`kage host notifications read|dismiss --worktree <id> [--id <uuid>]` (no
`--id` = all of the worktree's) → socket resource `host-notifications` →
`HostNotificationsRuntime` → the `WorktreeTerminalManager` methods, so the
host's rows and dock badge update. An older host answers "unknown resource" /
exit 64 → `needsUpdate`.

## Viewer

- Sidebar: remote worktree rows show the local unseen dot; a collapsed host
  heading shows it too.
- Toolbar: `RemoteKageToolbarContent` adds the PR status button and the bell,
  toggling the shared inspector panes; the appended inspector modifier shows
  the remote PR (open / copy here; merge, close, mark ready, re-run failed jobs
  on the host via `kage host pr`, merge and close confirmed here) and the host's unread
  notifications. Clicking one selects the remote worktree and tab and marks it
  read on the host.
- Seen by viewing: showing a remote tab marks its notifications read on the
  host, as focusing a local surface does.
- Read sync: optimistic local overlay, cleared only by a snapshot whose fetch
  started after the host acknowledged.
- Showing a tab reads only while the window is key and visible in the active
  app (`RemoteKageWorktreeDetail.tabToMarkRead`); a sandbox opened in the
  background read the host's notifications within seconds before this gate.
- Showing a tab asks the host at most once per notification id
  (`shownReadRequests`): the sandbox caught a resend loop, about two ssh calls a
  second, against a host that acknowledged reads without applying them.
- Not in v1: dock badge, macOS notifications for the remote bell (awaiting
  input already notifies). A failed PR action shows its error on the host only.

## Phases (each test-first; host and viewer commits each build alone)

1. Loose ends from #22 (AGENTS.md remote toolbar bullet, accessibility label).
2. Host: snapshot fields, `HostSnapshotBuilder` + runtime.
3. Host: `host notifications` command (CLI, socket, runtime).
4. Viewer: model (counts, PR mapping), feature actions, optimistic reads.
5. Viewer: rows, toolbar buttons, inspector panes.
6. Verify: sandbox; end to end needs a host running this build (loopback
   with `SUPACODE_SOCKET_PATH` wrapper if ssh to this Mac works, else after a
   release).
