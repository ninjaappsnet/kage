# Kage

**A personal fork of [Supacode](https://github.com/supabitapp/supacode), for my own use.**

Kage is not a product and is not offered or supported for anyone else. The repository and its
release builds are public only so that my own Macs can build from it and update themselves;
there is no issue tracker and no support. If you want this app, use
[Supacode](https://supacode.sh) by supabit, which made it and deserves the credit for the great
majority of this code.

## What this fork adds

### File explorer and file viewer

A docked file tree for the selected worktree, toggled with **⌥⌘E** (View → Toggle File Explorer).
It re-roots itself to the focused terminal's working directory, so `cd` in the terminal moves the
tree with you, and it refreshes live as files change on disk.

Clicking a file opens it in an adjacent viewer pane that is a real editor, not a preview: text
files get syntax highlighting, native find, and ⌘S to save, with an unsaved-changes indicator,
reload-from-disk, and a banner when the file changes underneath you. Markdown and HTML render, with
a Rendered / Raw toggle to drop into the source. Images and PDFs get read-only previews; anything
binary or oversized offers **Open in Default App**. Close the pane with **Esc**.

### Sidebar workspaces

A workspace is a named filter over your projects. Assign repos and folders to one from the section
menu (**Move to Workspace**), then switch with the picker above the sidebar to hide everything else.
**All Projects** is the default and filters nothing. Each workspace remembers its own last
selection, and a repo added while a filter is active joins that workspace automatically.

### Remote Kage hosts

See and drive the coding agents that Kage runs on your other Macs. Add each Mac in **Settings →
Remote Hosts** with a friendly name, a username (defaults to yours) and its DNS name or IP (a
Tailscale MagicDNS name works). Kage asks each host's own Kage for its projects over SSH every few
seconds and shows them in the sidebar, one section per host, grouped by that host's workspaces.
Rows carry live agent badges, and you get a notification when a remote agent starts waiting for
you.

Open a remote tab to attach to its running session as a full terminal: read the output, type
prompts. Closing the tab, or pressing **ctrl+\\**, detaches; the session keeps running on the host.
Simple prompts can be answered without attaching, and you can open a new tab on the host. Every
host must run a Kage build that answers `kage host snapshot` (1.3.2 or later). Needs key-based SSH
access to the host.

A remote worktree's files can be browsed and edited too: **⌥⌘E** (or the folder button in its
header) shows the same file explorer as a local worktree, rooted at the shown tab's folder, and a
file opens in a viewer beside the terminal, with the same previews (code, Markdown, HTML, images,
PDF), **⌘S** to save, and a warning when the file changed on the host since you opened it. The
list follows changes on the host as they happen and costs nothing while nothing changes. Browsing
needs the host to run the release that has `kage host serve` (the next release); an older host
says so instead.

### No telemetry

The analytics and crash-reporting SDKs are unlinked in this fork. Kage phones home only for Sparkle
update checks, and only to this repository's appcast.

## Upstream features

Everything else (worktrees, session persistence, remote SSH repositories, agent presence, the CLI
and deeplinks, the command palette, pull request tracking, scripts) comes from Supacode; see
[its documentation](https://supacode.sh).

## Requirements

- macOS 26.0+
- [mise](https://mise.jdx.dev/) for the pinned toolchain. Add `~/.local/bin` to your `PATH`.
- git submodules: `git submodule update --init --recursive`
- Xcode, with its license accepted and first launch complete.

## Quick start

```bash
git clone --recursive git@github.com:ninjaappsnet/kage.git
cd kage
mise install
make doctor    # check every build prerequisite and print fixes for anything missing
make run-app   # build and launch the Debug app
```

`make doctor` verifies mise, submodules, Xcode, the Metal Toolchain, and the
pinned tools, and prints the exact command to fix anything that is missing. The build targets
run it automatically as a quiet preflight.

The Xcode project, target, and source directories are still named `supacode`; only the product is
branded Kage. Renaming them would conflict with every upstream merge.

## Building

```bash
make build-ghostty-xcframework   # build GhosttyKit from Zig source (slow, cached)
make build-app                   # build the macOS app (Debug)
make run-app                     # build and launch
```

On a fresh Xcode, finish its setup once:

```bash
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
sudo xcodebuild -downloadComponent MetalToolchain
```

See [AGENTS.md](AGENTS.md) for the rest of the architecture, and
[docs/kage-fork-operations.md](docs/kage-fork-operations.md) for this fork's release, CI, and
signing setup.

## Development

```bash
make check   # swift-format + swiftlint
make test    # run the tests
make format  # swift-format only
```

## Website

The landing page and download Worker live in [apps/supacode.sh](apps/supacode.sh/README.md).

## Technical stack

- [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture)
- [libghostty](https://github.com/ghostty-org/ghostty)
- [zmx](https://zmx.sh) for session persistence

## Relationship to upstream

This fork syncs from `supabitapp/supacode` regularly and aims to stay mergeable rather than
diverge. Fork changes are written to minimize conflict surface: new features live in their own
files, and integration into upstream files is kept to thin, appended edits. The rules are in
[AGENTS.md](AGENTS.md#minimizing-upstream-merge-conflicts).

## Contributing

This fork does not take issues or pull requests. Report bugs and ideas
[upstream](https://github.com/supabitapp/supacode).

## License

Functional Source License 1.1 with an Apache 2.0 future license, inherited unchanged from
upstream. See [LICENSE](LICENSE).
