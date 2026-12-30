# Kage fork operations

Everything in this file is specific to the `ninjaappsnet/kage` fork and does not
apply to upstream `supabitapp/supacode`. It lives in its own file so an upstream
sync never conflicts with it.

## Release cadence — what warrants what

A nightly should mean the **app** changed, not the machinery around it.

**No build at all.** `main.yml`'s `paths-ignore` covers `.github/**`,
`.claude/**`, `**/*.md`, `docs/**` and a few dotfiles. Pushes touching only those
produce nothing. On this fork every run is a full Release archive plus two
notarization round-trips on a single self-hosted Mac, serialized behind one
concurrency group — so a skipped run is real time saved.

The trade-off: a change to the pipeline is **not** exercised by merging it.
Validate those with `workflow_dispatch` on the `main` workflow.

Deliberately *not* ignored, because they change what gets built or tested:
`scripts/**` (feeds the ghostty build), `.swiftlint.yml`, `.swift-format.json`.

**Nightly (`tip` prerelease).** Automatic on any push to `main` touching app
code — `supacode/`, `Features/`, `Resources/`, `Project.swift`, `Info.plist`,
package dependencies. Never a deliberate act; just merge.

**Superseded runs bow out.** `main.yml`'s macOS jobs run
`.github/scripts/superseded.sh` at the start, before archiving and before
notarizing. When a newer `main.yml` run on `main` exists (queued, running or
done, not cancelled or skipped), the older run skips its remaining steps, ends
green and leaves `tip` to the newer run, which builds the same changes and
more. A merge followed by a version bump therefore notarizes once, not twice.
A release commit (its `v<MARKETING_VERSION>` tag points at the SHA) never bows
out, and neither does a run that can't read the tag or the run list. A push
skipped by `paths-ignore` starts no run, so it never takes an app build's place.
Tests: `bash .github/scripts/superseded_test.sh` (stubbed `gh` / `git`, needs `jq`).

**Versioned release.** Only via `make bump-and-release VERSION=x.y.z`, and only
when a user-facing change is complete and the maintainer asks for it. Never bump
a version unprompted. Run the model checks first, for a TestFlight upload too:
"Model checks" in `AGENTS.md` says which ones.

The `detect` job publishes a stable release only when `v$MARKETING_VERSION` tags
the exact pushed SHA — which is why the bump commit and its signed tag must
travel together via `--follow-tags`. It also requires the release to have zero
assets, making re-runs idempotent. Patch bumps need nothing extra; minor and
major require a `## title` + blank line + body headline that rides the tag into
both the release notes and the Sparkle appcast. A headline is `TITLE=… BODY=…`
together: `BODY` without `TITLE` is refused, for a patch too, before anything
changes.

To move a release tag (a release that failed, fixed on a later commit), run
`make retag-release VERSION=x.y.z [TARGET=rev]`, never a hand-made `git tag`:
git's default message cleanup strips the `## ` headline as a comment, and the
release then ships without it (v2.2.0, 2026-12-01). It keeps the headline
unless `TITLE=… BODY=…` replace it (`BODY` alone is refused), refuses a commit
whose `MARKETING_VERSION` differs, and prints the force-push.
`detect` reads the tag after the build, so push it before that run's build
ends, or re-run the run afterwards. Tests: `scripts/bump-version_test.sh`.

A run whose tests fail still publishes its build as a nightly, so re-running the
failed job releases a build the feed already lists on the `tip` channel.
`generate_appcast` keeps such an item as it is, and v2.9.1 (2026-12-30) was
published without being offered until its item was added by hand. Since then
`publish-stable` starts from the feed without its nightlies
(`.github/scripts/stable_appcast.py`). After every release check that the live
feed's first item is the new version. Tests:
`python3 .github/scripts/stable_appcast_test.py`.

## Syncing from upstream

Run the `/pull-upstream` skill (`.claude/skills/pull-upstream/`). It fetches,
merges, re-applies the rebrand, and runs the checks in the order that matters.
The rest of this section is what the skill automates, for when you do it by hand.

Upstream writes its own name into user-facing copy — alert bodies, settings
descriptions, error messages, onboarding cards. This fork renames those to Kage,
which means every upstream edit to one of those lines conflicts on sync. That is
accepted, and it is cheap, because resolving is mechanical:

```sh
make rebrand-check   # report anything still saying Supacode; exits 1 if so
make rebrand-fix     # rewrite it
```

Take **upstream's** side on any such conflict, then re-run `make rebrand-fix`.
The script is idempotent, so running it on a clean tree is a no-op, and it also
catches copy upstream *added* since the last sync — which a conflict never
surfaces, because a new line does not conflict with anything.

This supersedes the original `scripts/rebrand.sh`, which swept a hand-maintained
list of files. A list cannot catch copy upstream *adds* to a file nobody thought
to list, and it had in fact drifted: 40 user-facing strings across 22 files were
never on it. Discovery is now automatic and the judgment lives in two small
exception lists instead.

`scripts/rebrand-strings.sh` renames the standalone word `Supacode` only inside
string literals — double-quoted runs on a line, plus `"""` blocks, whose state it
tracks across lines. Comments and identifiers (`SupacodePaths`,
`SupacodeSettingsShared`, the `supacode` CLI name, `supacode://`, `~/.supacode`
paths) are therefore structurally out of reach rather than blocklisted.

The `"""` handling is not incidental: onboarding-card copy lives in `"""` blocks,
so a line-local rule silently misses the most visible strings in the app. It did,
for three cards, until a screenshot caught it.

Two lists at the top of the script carry what that rule cannot infer:

- `GUARDED_LITERALS` — strings that carry the old name as an identifier rather
  than as prose. Currently the `Supacode Light` / `Supacode Dark` theme
  filenames, which are looked up in the bundle by name.
- `EXCLUDED_GLOBS` — the `*Content.swift` agent-integration templates. Their
  installers decide "is this file still managed by us" by comparing the file on
  disk against the template byte for byte, so editing even a comment inside one
  marks every already-installed user as outdated. Matched as a glob, because
  upstream adds an agent template every few releases and an enumerated list goes
  stale silently.

If upstream adds a resource name, persisted raw value, or on-disk template that
contains `Supacode`, add it to the right list in the same commit — and prefer a
pattern over a name. Review the `rebrand-fix` diff before committing; it is the
only check on those lists being complete.

`supacodeTests/` is deliberately **not** swept. Most of its `Supacode` mentions
are fixtures the rename would corrupt — fake `/Applications/Supacode.app` paths,
`Supacode.xcodeproj` filenames, a `NotSupacode` negative case, and an assertion
on the contents of one of the excluded templates. The handful of assertions that
mirror renamed product copy therefore fail after a sweep, which is the intended
signal: run `make test` after `make rebrand-fix` and update whatever it names.

## Signing the bump commit

`scripts/bump-version.sh` uses `git commit -S` and `git tag -s`. Git builds the
signer spec as `"Name <email>"` and hands it to gpg verbatim. If the gpg uid and
git's `user.name` differ by even one character — an accented letter, say — gpg
answers `No secret key` and the bump dies with the config already rewritten
(`git checkout -- Configurations/Project.xcconfig` to recover).

Pin the key by id so the name never matters:

```sh
git config user.signingkey <KEYID>     # or --global
```

## CI runs on self-hosted runners

The macOS jobs of every ninjaappsnet repository run on **one org runner per Mac**:
`ahmets-mac-mini`, `ahmets-mac-mini-2`, `ahmets-mac-mini-3` and the MacBook
(`Ahmets-MacBook-Pro-2`), listed in `scripts/ci-runner/fleet.tsv`. Each runner lives
in `~/actions-runner-1` with the default labels (`self-hosted`, `macOS`, `ARM64`),
so any `[self-hosted, macOS]` job can land on any Mac. The Ubuntu jobs stay
GitHub-hosted. The code and its checks are in `scripts/ci-runner/` (contract
`runner-gate`, accepted 2026-12-01).

- **`kage-release` pins the release to the minis.** `main.yml`'s `build` (archive,
  sign, notarize) and `publish-stable` request `kage-release`, which the three
  minis carry and the MacBook does not. Nothing a release needs lives on the Mac:
  the Developer ID identity, the notarization key and the Sparkle key all come from
  secrets each run, so any mini signs the same way and Sparkle accepts its updates.
  The MacBook is left out because `build` switches the user's default keychain to
  a throwaway one for the run and only switches it back in its last step; a Mac that
  sleeps or loses its runner mid-release keeps pointing at a deleted keychain.
  `tests/check-workflow-labels.sh` fails if any other job in the org asks for it,
  or for a label no Mac carries.
- **The gate** (`ci-runner-gate`, launchd agent `net.ninjaapps.ci-runner-gate`, log in
  `~/Library/Logs/ci-runner-gate.log`) checks every 30 s and pauses the Mac's runner
  while file events take over 2 s to arrive (the fseventsd overload that timed out
  kage's FSEvents tests on 2026-11-30), another session runs `xcodebuild`, `swift
  build`/`swift test` or a simulator test run, or the disk has under 25 GB free. It
  resumes after 6 calm checks in a row and never stops a runner with a job (a job
  counts from the listener's "job received", and it checks again right before
  stopping). Its own job's leftovers never count. On the MacBook it also needs AC
  power and 10 minutes without keyboard or mouse input (`--laptop`). Every Mac
  runs it with `--enforce` (since 2026-12-01: a mini whose gate only logged kept
  taking jobs while overloaded), so a busy Mac takes itself out of the pool; when all
  are busy, jobs wait in the queue. `check-fleet.sh` counts a runner its gate paused
  as healthy.
- **New Macs join on probation.** `install.sh` registers a runner with only
  `probation-<host>` (no default labels); `runner-probation.yml`, dispatched with
  that label, runs `facts.sh` (2-minute limit), boots an iOS 27.2 simulator and runs kage's `make test` there. Only after it is green and
  `tests/check-fleet-requirements.sh` passes is the runner registered again with the
  default labels. `check-fleet.sh` and `check-rollout.sh` check the result.
- **A runner keeps the PATH it was configured with** (`~/actions-runner-1/.path`).
  `install.sh` configures it with a login shell's PATH plus Homebrew, because one
  installed over plain ssh got `/usr/bin:/bin:/usr/sbin:/sbin` and its jobs could not
  find `brew` (2026-12-01). `check-fleet.sh` fails a Mac whose runner PATH lacks `brew`.
- **One runner per Mac is why there is no `macos-runner` lock any more.** The lock
  existed because three runners on one Mac shared `~/.local/share/mise` and two
  concurrent installs corrupted it; one runner per Mac never runs two jobs at once.
- **Xcode updates itself without the Metal Toolchain.** On 2026-12-15 mini-2, mini-3 and the MacBook moved to Xcode 27.3 on their own, and every build then failed at Ghostty's shaders ("cannot execute tool 'metal' due to missing Metal Toolchain"). `xcodebuild -downloadComponent MetalToolchain` (no sudo) fixes it on each Mac; mini-2 also had a `xcodebuild -runFirstLaunch` stuck for days waiting for a password, so its gate stayed paused until it was run with sudo. `tests/check-fleet-requirements.sh` still names Xcode 27.2.
- **Every Mac carries the same set** (`tests/check-fleet-requirements.sh`): Xcode 27.2
  with first launch done and the Metal Toolchain, only the iOS 27.2 simulator runtime,
  xcodegen, node, gh, jq, JDK 17 with pl-liceum-app's Android SDK packages, and at least
  50 GB free. A workflow or test that pins a runtime some Mac lacks fails that check.
- **The runner's developer folders stay on the internal disk.** macOS gates
  external volumes behind a per-program consent: a runner touching `/Volumes/...`
  first hangs on a prompt nobody sees, and after any re-register the grant is gone
  (on 2026-12-01 ahmets-mac-mini's runner was denied, and SwiftPM failed with
  "Operation not permitted"). `~/Library/Developer/*`, `~/Library/Caches/org.swift.swiftpm`,
  `~/Library/org.swift.swiftpm`, `~/Library/Caches/com.apple.dt.*`, mise and the runner
  folder must not be symlinks to another volume; `tests/check-fleet-requirements.sh`
  names any that are. The minis' old SSD copies were kept as
  `*.moved-to-internal-20261201` on `/Volumes/SSD`.
- **Cleanup hooks** (`scripts/ci-runner/hooks/`, installed to
  `~/actions-runner-hooks`): the job-completed hook cleans the job's workspace; the
  daily sweep (`local.dev-cleanup`, 04:00) cleans idle workspaces, old `_diag` logs and
  stale DerivedData.
- **The runner group must allow public repositories.** kage is public; without
  that checkbox, jobs queue forever while the runners still display as Idle.
- **Select the signing identity by SHA-1, never by name.** The runner's login
  keychain holds its own `Developer ID Application: …` certificate under the same
  name as the CI secret's. A name lookup can resolve to that copy, whose key the
  runner session cannot use, and codesign fails with `errSecInternalComponent`
  (v1.0.0's export broke this way). Use `$DEVELOPER_ID_IDENTITY_SHA`, which
  `Setup keychain` reads from `build.keychain`.
- **The runner hosts need a full Xcode** with a macOS 26+ SDK (license accepted,
  first launch run, Metal Toolchain installed). Since the Zig 0.16 bump no
  specific Xcode version is required by kage itself. Verify the whole set there with `make doctor`.

Because the repo is public and PR CI is self-hosted, untrusted code from a pull
request executes on these machines. Keep "Require approval for all outside
collaborators" enabled.

## Upstream workflows switched off on GitHub

Some upstream workflows have no use on this fork. They are disabled in GitHub
(`gh workflow disable <file> -R ninjaappsnet/kage`) rather than deleted, so an
upstream edit to them still merges without a conflict:

| Workflow | Why it is off |
| --- | --- |
| `pr-policy.yml`, `labels.yml`, `issue-normalize.yml`, `issue-ready.yml`, `issue-received.yml` | Need upstream's paid `depot-ubuntu-24.04` runners; runs queued for 24 h and were cancelled. |
| `website.yml` | Builds and deploys upstream's supacode.sh site (`apps/supacode.sh/`). Deploy is gated on repository variables and Cloudflare secrets this fork does not have. |

GitHub only lists a workflow after it reaches `main`, so a new upstream
workflow can only be disabled after the push that brings it in. Check
`gh workflow list -R ninjaappsnet/kage --all` after pushing every sync.
`pullfrog.yml` stays enabled: it only runs on `workflow_dispatch`.

## Signing and notarization secrets

`main.yml` needs these Actions secrets on the repo:

| Secret | Notes |
| --- | --- |
| `DEVELOPER_ID_CERT_P12` | base64 of a `.p12` exported from the login keychain |
| `DEVELOPER_ID_CERT_PASSWORD` | the export password |
| `DEVELOPER_ID_IDENTITY` | full name, `Developer ID Application: … (TEAMID)` |
| `KEYCHAIN_PASSWORD` | any random value; scopes the throwaway build keychain |
| `APPLE_TEAM_ID` | |
| `APPLE_NOTARIZATION_ISSUER` | UUID from App Store Connect → **Team Keys** |
| `APPLE_NOTARIZATION_KEY_ID` | matches the `AuthKey_<KEYID>.p8` filename |
| `APPLE_NOTARIZATION_KEY` | the `.p8` contents |
| `SPARKLE_PRIVATE_KEY` | ed25519 key matching `SUPublicEDKey` in `Info.plist` |
| `GH_RELEASE_TOKEN` | optional; `main.yml` falls back to `github.token` |

Validate notarization credentials in seconds before trusting a 25-minute
pipeline to them:

```sh
xcrun notarytool history --key AuthKey_XXXXXXXXXX.p8 --key-id XXXXXXXXXX --issuer <uuid>
```

"No submission history" means they are good. An Individual API key has no issuer
and cannot be used here — it must be a Team key.

## Sparkle key rotation

`SUPublicEDKey` in `supacode/Info.plist` must match the private key in
`SPARKLE_PRIVATE_KEY`. Rotating it means every already-installed build rejects
the new appcast with *"The update is improperly signed"* and needs a one-time
manual reinstall. Verify a published appcast without shipping anything, since
ed25519 signatures are deterministic — re-signing the same zip must reproduce
the `edSignature` in `appcast.xml`:

```sh
Tuist/.build/artifacts/sparkle/Sparkle/bin/sign_update Kage.app.zip
```

## Notarize the app before it goes into the DMG

`.github/scripts/notarize.sh` handles both targets. The app is notarized and
stapled first, then the DMG is built from the stapled bundle, then the image
itself is notarized and stapled. Stapling the app *after* `create-dmg` leaves the
copy inside the image ticketless, so a user who drags it to `/Applications` gets
an app Gatekeeper can only validate over the network — which fails offline.

Verify a published DMG the way a user receives it:

```sh
gh release download <tag> --pattern '*.dmg'
xcrun stapler validate Kage.dmg
spctl -a -t open --context context:primary-signature -v Kage.dmg   # want: accepted
hdiutil attach -nobrowse -readonly Kage.dmg
xcrun stapler validate /Volumes/Kage/Kage.app                      # must also pass
```

## Tuist has no project linked to this fork

`Tuist.swift`'s `fullHandle` points at upstream's project, so `tuist auth login`
fails here. That is tolerated — `optionalAuthentication` lets generation and
building work unauthenticated, and the login step reports and continues.

Upstream's `warm` job is removed on this fork for the same reason: binary-cache
warming only pays off when a separate job can read what it produced, which needs
a remote cache, which needs a linked project. Restore the job alongside a real
`fullHandle` if this repo ever gets one.

## TestFlight for the iOS app

`make archive-ios` makes an unsigned Release archive of the iOS app and prints its path as the last line. It uses no Apple account: no provisioning updates, no team, no profile. Everything below needs your Apple account. `make archive-ios` also refuses an archive whose KageMobileKit lacks a protocol conformance record one of its static libraries defines (`scripts/check-ios-conformance-records.sh`): build 1.0 (1) lacked 365 of them, and crashed on its first SSH connection because NIO's `ManagedAtomic<Bool>` needs `Bool : AtomicValue`. KageMobileKit links its libraries with `-all_load` for that reason; never drop it. The first upload went through on 2026-12-16 (build 1.0 (1), App Store Connect app "Kage Mobile", SKU `KAGEMOBILE`, an internal TestFlight group "Internal" with access to all builds; never submitted for review). Steps 6 and 7 can run without Xcode's Organizer through the `asc` CLI and its App Store Connect API key: `asc xcode export --archive-path build/KageMobile.xcarchive --ipa-path build/KageMobile.ipa --team-id <team id> --xcodebuild-flag=-allowProvisioningUpdates` signs it with an Apple Distribution certificate and an App Store profile, then `asc publish testflight --app <app id> --ipa build/KageMobile.ipa --upload-only --wait` uploads it and waits for processing. Creating the app record needs a web login (`asc web apps create`), which the API key can't do; the record was made in the browser.

1. **Membership.** Enrol in the Apple Developer Program (paid) with the Apple ID that will own the app.
2. **App identifier.** In Certificates, Identifiers & Profiles, register an explicit App ID for `net.ninjaapps.kage.mobile`. It needs Push Notifications. The extension has its own App ID, `net.ninjaapps.kage.mobile.notifications`, without a capability. The camera, Face ID and local network are Info.plist reasons only. The embedded `KageMobileKit.framework` needs no identifier of its own.
3. **App Store Connect record.** My Apps, then New App: platform iOS, a name (the store name must be unique, so "Kage" may be taken: pick another and the Home Screen name stays "Kage"), primary language, the bundle ID from step 2, and any SKU.
4. **Certificate.** In Xcode, Settings, Accounts, select the team, Manage Certificates, and add an Apple Distribution certificate. Xcode makes the App Store provisioning profile for you when you distribute.
5. **Export compliance.** The app uses only standard encryption (SSH to your own Mac), and the maintainer declared it exempt on 2026-12-16: `ITSAppUsesNonExemptEncryption` is `NO` in the target's Info.plist keys (`ios/Project.swift`), so App Store Connect no longer asks on each build. Revisit that if the app ever adds encryption of its own.
6. **Archive.** `make archive-ios` makes an unsigned archive, whose export has no notifications and no shared Keychain group. For TestFlight archive signed instead, from `ios/`: `xcodebuild archive -workspace KageMobile.xcworkspace -scheme KageMobile -configuration Release -destination generic/platform=iOS -archivePath ../build/KageMobile.xcarchive -derivedDataPath ../.build/DerivedData-ios-archive -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=<team id> CURRENT_PROJECT_VERSION=<n>`, then run `scripts/check-ios-conformance-records.sh` as `archive-ios.sh` does. In the exported IPA `codesign -d --entitlements -` must show `aps-environment` = `production` and both Keychain groups for the app, and the `.push` group for `PlugIns/KageNotifications.appex` (build 3, 2026-12-23). Every upload of the same version (1.0) needs a build number `n` higher than the last one uploaded; without `BUILD` it is 1. The archive is `build/KageMobile.xcarchive`.
7. **Sign and upload.** Run `open build/KageMobile.xcarchive`: Xcode's Organizer opens. Choose Distribute App, App Store Connect, Upload, let Xcode manage signing, pick your team, and finish. Xcode signs the app and its framework with the distribution certificate and uploads it. Apple's own upload check runs now, so a rejection for a missing reason text or privacy declaration shows up here.
8. **TestFlight.** In App Store Connect, open the app's TestFlight tab. The build shows "Processing" for some minutes. Add yourself and other App Store Connect users as internal testers: no review is needed. External testers need a Beta App Review and test information.
9. **Install and pair.** Install from the TestFlight app. On a real device, iOS asks "Kage would like to find and connect to devices on your local network" the first time the app reaches your Mac. That prompt can make the first pairing attempt fail, because the connection starts before you answer it. Tap Allow, then add the device again on the Mac (its 5-minute window may have run out: open a new one). If you tapped Don't Allow, turn Kage on in Settings, Privacy & Security, Local Network, and pair again. The prompt appears only on a device, so it was not tried here.

What was checked without Apple: the archive's names, version, build number, arm64-only binaries, icon looks, reason texts, orientations, launch screen and privacy manifest (`ios/KageMobile/PrivacyInfo.xcprivacy`). The manifest declares file timestamp reason C617.1 for the file system calls that NIO, swift-sharing and libghostty-vt import; the app's own code reads no file timestamps, and nothing in it touches a file outside its container. Re-check it after adding a dependency: a new import of a required-reason API makes Apple's upload check fail.
