# Kage

**A personal fork of [Supacode](https://github.com/supabitapp/supacode), for my own use.**

Kage is not a product and is not offered or supported for anyone else. The repository and its
release builds are public only so that my own Macs can build from it and update themselves;
there is no issue tracker and no support. If you want this app, use
[Supacode](https://supacode.sh) by supabit, which made it and deserves the credit for the great
majority of this code.

## Features

The app's features come from Supacode; see [its documentation](https://supacode.sh). This fork's
own changes are documented for development in [AGENTS.md](AGENTS.md).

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
