# Kage for iPhone and iPad

Status: planned 2026-12-11. Nothing built yet. Slice 1's contract is proposed, not accepted.

## Goal

Use Kage from an iPhone or iPad: connect to Macs running Kage, see their projects and agents, and attach to their sessions. No shell runs on the device.

## Decisions (2026-12-11)

- **Session view:** live screen, plus a native compose bar and quick keys (1/2/3, Esc, Enter, Ctrl+C). Tapping the screen or a hardware keyboard types directly.
- **Access:** a device's key can use Kage only. Devices start view-only; typing needs Face ID.
- **Face ID:** to open the app, and again to type. Typing locks after 5 idle minutes or when the app leaves the screen.
- **Pairing:** a QR code shown by Kage on a Mac, valid once and for a few minutes, with a matching code confirmed on the Mac.
- **Screen size:** typing from the phone fits the session to the phone; watching never resizes it.
- **Alerts:** none in version 1.
- **Who:** the maintainer only, through TestFlight.
- **Version 1 extras:** new / start / close tabs, send images, unread list and pull requests, browse project files.

## Security design

- **Two keys per device,** both made in the Secure Enclave and bound to the currently enrolled Face ID or Touch ID: a view key and a typing key. Each uses its own SSH connection, so locking typing means closing that connection. The Mac enforces the difference, not the app.
- **Forced command:** each key's `authorized_keys` line is `restrict,pty,command="<kage cli> host gate …"`. The gate parses `SSH_ORIGINAL_COMMAND` as data against a list of actions and never passes it to a shell.
- **View-only watching:** the gate speaks zmx's own protocol. It sends `Capture`, then relays `Output` on the same connection, and never sends `Init`, `Input` or `Resize`: zmx makes the first client that sends `Init` or `Resize` to a leaderless session its leader, which would resize the session.
- **Typing** is a real `zmx attach`. A bracketed paste from the compose bar counts as input there, so the session fits the phone; `zmx send` would not resize it.
- **Files:** `host serve` accepts any absolute path and can write, so the gate must refuse `write` and confine paths to Kage's projects after resolving links.
- **Host keys:** pinned at pairing; a changed key is refused, with no "trust anyway".
- **Network:** no new listening port. The device reaches hosts over SSH, through Tailscale when away.

## Evidence (2026-12-11)

- A private `sshd` runs unprivileged on this Mac. With `restrict,pty,command=…` it passed the requested command as data, refused port forwarding and sftp, and the forced command reached both zmx and Kage's socket. This is the test seam for slice 1.
- The hosts run OpenSSH, not Tailscale SSH, so forced commands apply.
- swift-nio-ssh (0.15.4) accepts Secure Enclave P-256 keys. The iOS 27.2 simulator can create and use one; Face ID binding still needs a real device.
- The pinned Ghostty builds only `libghostty-vt` for iOS, so the screen needs another renderer. SwiftTerm (MIT) is the first candidate; try it on recorded Claude Code output before committing to it.

## Slices (one contract each)

1. **Device gate** (Mac side): forced command, view and typing keys, add / remove devices, log.
2. **Pairing and connection:** iOS app target, Secure Enclave keys, pinned host keys, QR pairing. Model-checked.
3. **Projects and live screen,** view-only.
4. **Typing:** Face ID unlock and lock (model-checked), compose bar, quick keys, images.
5. **Tabs:** new, start, close.
6. **Unread and pull requests.**
7. **Project files,** read-only.
8. **TestFlight:** needs an Apple Distribution certificate and an App Store Connect record.
