# Kage for iPhone and iPad

Status, 2026-12-16: merged to main (PR #40, 4b9786a3) and shipped with Kage v2.5.0. Slice 1 (the device gate on the Mac: `kage host device` and `kage host gate`, commits 0c1d9430 and c74a0649) and slice 2 (pairing and connection: the iOS app in `ios/`, Settings → iPhone & iPad, `kage host device pair`; commits 826e660a, f532ff4e and b372a45f) are done, every rule of both contracts proven by independent verification. Slice 3 (projects and live screen, view-only; 1e0c445e and 37bc382f) is done and proven the same way; its models are in `formal/ios-connection/` and `formal/ios-session-watch/`. Slice 7 (project files, read-only) is done and proven the same way; it also changed when a connection is given up (see below). Slice 4 (typing, 3230fafe to 0312007a, model in `formal/ios-typing-lock/`), slice 5 (tabs, e63e4b86), slice 6 (unread notifications and pull requests, f581ee94) and slice 8 (an archive ready for TestFlight, 05420d5a; build 1.0 (1) uploaded to TestFlight on 2026-12-16 as the App Store Connect app "Kage Mobile", internal testers only, never sent for review; it crashed on the phone's first SSH connection because the Release link dropped conformance records, fixed by contract ios-release-conformances, c76443e1, merged with PR #42 (083f43ab) on 2026-12-18, and build 1.0 (2) uploaded the same day) are built; slice 6 is proven (its R1 and R4 again after the review fixes), slices 4, 5 and 8 had their proof skipped. Before the skip, slice 5's verifier found no rule broken, and slice 4's last round (on 0312007a) found one break of R4's wording, settled by amending the contract's Out of scope. The gate's Kage commands now go only to the Kage its snapshot came from (contract gate-socket-only, d87aa2be to a2db4935, proven by independent verification 2026-12-15: `KAGE_SOCKET_PATH_ONLY`, `KAGE_SOCKET_DIRECTORY`); `kage socket` honours path-only mode too (contract kage-socket-path-only, 23598f09, proven 2026-12-15). On a real iPhone since 2026-12-18: the maintainer paired build 1.0 (2) and controls the terminal and Claude Code from it. The next stage is the native chat, see "Native chat (from 2026-12-18)" below.

## Goal

Use Kage from an iPhone or iPad: connect to Macs running Kage, see their projects and agents, and attach to their sessions. No shell runs on the device.

## Decisions (2026-12-11)

- **Session view:** live screen, plus a native compose bar and quick keys (1/2/3, Esc, Enter, Ctrl+C). Tapping the screen or a hardware keyboard types directly.
- **Access:** a device's key can use Kage only. Devices start view-only; everything, typing included, needs Face ID.
- **Face ID:** once, to open the app; that unlocks typing too (since 2026-12-19, chat step 2a; before, typing asked again). Typing locks 5 minutes after the last use, with Lock Typing or when the app leaves the screen, and the next key or action then asks for a Face ID of its own.
- **Pairing:** a QR code shown by Kage on a Mac, valid once and for a few minutes, with a matching code confirmed on the Mac.
- **Screen size:** neither watching nor typing resizes a session; only Fit to This Screen in the tab's menu does, once (since 2026-12-19, chat step 2a; before, typing fitted the session to the phone).
- **Alerts:** none in version 1. Reversed on 2026-12-18 (chat step 4; the Mac's half was built on 2026-12-19).
- **Who:** the maintainer only, through TestFlight.
- **Version 1 extras:** new / start / close tabs, send images, unread list and pull requests, browse project files.

## Security design

- **Two keys per device,** both made in the Secure Enclave and bound to the currently enrolled Face ID or Touch ID: a view key and a typing key. Each uses its own SSH connection, so locking typing means closing that connection. The Mac enforces the difference, not the app.
- **Forced command:** each key's `authorized_keys` line is `restrict,pty,command="<kage cli> host gate …"`. The gate parses `SSH_ORIGINAL_COMMAND` as data against a list of actions and never passes it to a shell.
- **View-only watching:** the gate speaks zmx's own protocol. It sends `Capture`, then relays `Output` on the same connection, and never sends `Init`, `Input` or `Resize`: zmx makes the first client that sends `Init` or `Resize` to a leaderless session its leader, which would resize the session.
- **Typing** (`kage1 type`, since 2026-12-19; a real `zmx attach` before) only carries input, which the gate hands to zmx the way `zmx send` does, so the session keeps its size and its leader. What a tab shows always comes from the watch, and input is dropped while that screen isn't live, so nobody answers a question that is gone. Fit to This Screen is an action of its own (`kage1 fit`).
- **Files:** `host serve` accepts any absolute path and can write, so the gate must refuse `write` and confine paths to Kage's projects after resolving links.
- **Host keys:** pinned at pairing; a changed key is refused, with no "trust anyway".
- **Network:** no new listening port. The device reaches hosts over SSH, through Tailscale when away.

## Evidence (2026-12-11)

- A private `sshd` runs unprivileged on this Mac. With `restrict,pty,command=…` it passed the requested command as data, refused port forwarding and sftp, and the forced command reached both zmx and Kage's socket. This is the test seam for slice 1.
- The hosts run OpenSSH, not Tailscale SSH, so forced commands apply.
- swift-nio-ssh (0.15.4) accepts Secure Enclave P-256 keys. The iOS 27.2 simulator can create and use one; Face ID binding still needs a real device.
- The pinned Ghostty builds only `libghostty-vt` for iOS, so the screen needs another renderer. SwiftTerm (MIT) was the first candidate; see 2026-12-13.

## Evidence (2026-12-12)

- **Pairing over SSH instead of a new listener.** OpenSSH 10.5 honours `expiry-time` on an `authorized_keys` line: a past time is refused, a future one accepted. So Add Device can write a one-time pairing key with a 5-minute expiry and a forced `host gate --pairing` command, and the phone needs no other way in.
- From the iOS 27.2 Simulator, swift-nio-ssh authenticated to a private sshd with a raw P-256 key (the QR code's pairing key) and with a Secure Enclave key, ran the forced command, and refused a host key other than the pinned one. A refused host key left the connection open until sshd's login grace time ended, so the app must close the connection itself when the host key doesn't match.
- The Simulator refuses biometry-bound Secure Enclave keys ("This call is not supported on iOS Simulator"), so Face ID binding is tested by the access flags the key store asks for, and checked by hand on a device.
- SwiftTerm renders headless on iOS (colours, cursor moves, box drawing, wide characters). Its build-info plugin needs `-skipPackagePluginValidation` with xcodebuild.

## Evidence (2026-12-13)

- **Renderer: libghostty-vt, not SwiftTerm.** Both were fed the same random terminal output and compared with the screen zmx reports. SwiftTerm 1.99.6 differed in 70 of 300 sequences, libghostty-vt in none of 900. It also matched on 34 of 36 hand-written fixtures (the two others need tab stops and origin mode, which zmx's captures leave out) and on every step of real programs. Its render state gives the app rows, colours and the cursor to draw. The device build links; it hasn't run on a device.
- **A viewer that joins at an awkward moment got a wrong screen** from slice 1's watch: in the middle of an escape sequence, on the alternate screen, during a synchronized frame, or while the size changes. Slice 3 changed the watch for this: one frame with size and screen together, and a fresh one whenever the old can't be followed.

## Known small things, not planned in a slice

- Settings → iPhone & iPad: a device list that finishes loading late replaces the message saying why a removal failed. The device stays listed.
- `kage host device pair` with missing arguments doesn't remove an expired pairing key line. sshd refuses that key all the same.
- A Mac whose list of host keys changed between two pairings is listed twice on the device, and both entries connect until one is forgotten.
- The live screen can miss the end of a very large burst (seen from about 500 KB) printed right before a session exits: zmx drops what a reader hasn't taken by then. The gate keeps about the newest 15 MB it reads while it waits for a screen.
- A visible screen too large for one 16 MB frame (seen at 500 rows by 1,000 columns with another colour in every cell) ends the live screen with an error.
- On a slow connection the live screen lags behind by what is queued on the way, about 20 seconds at 100 KB/s, and a folder opened while a tab keeps printing takes about a minute.
- If only the file browser's connection to the Mac hangs, "Loading…" lasts 3 minutes. Leaving the page ends it at once.
- What is still on the way for something the user left counts as a working connection only in reads over 1,024 bytes, so a connection with very small packets can be dropped and opened again.
- Two Macs typing into one session at the same moment: what one sends can be dropped while the other has just taken the lead. Typing from a device isn't affected (since 2026-12-19): the gate hands it on as zmx's `Send`, which zmx queues whoever has the lead. Fit to This Screen still takes the lead, and so does typing with the app of build 1.0 (2), which attaches.
- From a Mac that wasn't the last to type, zmx still drops Alt with [ ] O P X ^ _ as the first key, and F3 with Shift, Ctrl or Alt as xterm sends it (the same bytes as a terminal's cursor report).
- Sessions started by an older Kage keep the old key rule until they end: Esc, Ctrl keys, arrows or text outside ASCII reach them from a second Mac only after another key was typed there. A device's keys reach them all, but Fit to This Screen can't change their size and says so.
- A photo cut off midway stays incomplete on the Mac for up to 7 days; its path is never pasted.
- A hardware keyboard on a layout other than U.S.: iOS doesn't say what Shift writes on a key, so Option-Shift on a key not yet pressed with Shift alone in that window sends the U.S. layout's shifted character (German Option-Shift-7 sends ESC & instead of ESC /), and so does Ctrl-Shift where iOS gives a control character. Dead keys with Ctrl or Option, and Ctrl-Option on the U.S. layout's § key, don't match the Mac either. With Option as Meta, a German keyboard can't type @ [ ] { } | \ ~.
- Where Ghostty and xterm differ (Ctrl-Option with I, M or [, keypad Enter), the app sends what Ghostty sends on the Mac.

- Tests, not the app: a `WorktreeTerminalManager` whose last reference goes away off the main thread ends the test run (its deinit uses `MainActor.assumeIsolated`). Seen once, in the first CI run of PR #43: swift-dependencies' cleanup let go of it on a background thread. Any CI run can hit it; not fixed yet.

## Slices (one contract each)

1. **Device gate** (Mac side): forced command, view and typing keys, add / remove devices, log.
2. **Pairing and connection:** iOS app target, Secure Enclave keys, pinned host keys, QR pairing. Model-checked.
3. **Projects and live screen,** view-only.
4. **Typing:** Face ID unlock and lock (model-checked), compose bar, quick keys, images.
5. **Tabs:** new, start, close.
6. **Unread and pull requests.**
7. **Project files,** read-only.
8. **TestFlight:** needs an Apple Distribution certificate and an App Store Connect record.

## Native chat (from 2026-12-18)

Why: typing from the phone narrows the Mac's session to the phone's width, and a terminal is hard to read there. The maintainer mainly uses Claude Code, not the shell, so Claude sessions become a native chat; the terminal stays one tap away.

Decisions (2026-12-18):

- **Chat in Kage,** not the Claude app's Remote Control, so projects, worktrees, accounts, pull requests and chat are in one place. The Mac reads the conversation file Claude Code writes and sends the device a small form of it. That format is internal to Claude Code and can change with any version, so the terminal is the fallback.
- **Width:** the device never resizes a session when it types; input goes in the way `zmx send` does, which leaves the leader alone (`ThirdParty/zmx/src/loop.zig`, `handleSend`). Only a "Fit to this screen" button resizes.
- **Face ID:** once, when the app opens. No separate unlock for typing; only after 5 minutes without use, after Lock Typing, or when the typing key can't sign any more, the next key or action asks again.
- **Notifications:** questions, permissions, finished turns and errors, quiet only for the tab on the Mac's screen. The Mac sends them to Apple itself, with encrypted text; no server.
- **Files outside projects:** only files and folders Claude named in that conversation (other worktrees and /tmp included), checked by the Mac. Keys and credential files stay blocked; naming the home folder or anything above it opens nothing.

Steps, one accepted contract each. On 2026-12-18 the maintainer let the advisor approve the rules of steps 2 to 5, so the work goes on without waiting; a release, a TestFlight upload and the Apple push key stay with the maintainer:

1. **Read-only chat** (contract ios-chat): merged on 2026-12-19 (PR #43, ed82acc0); its tests made, signed and deleted throwaway programs, which most likely crashed macOS's syspolicyd 17 times and ended the maintainer's login session on 2026-12-19 at 08:45; changed on 2026-12-19 (3089f9cb, in PR #44), so a branch without that commit must not run them; how it looks waits for the maintainer's eyes, and the last fix for unreadable messages was not seen by the independent verifier. On a Mac without Kage's Claude hooks (Settings → Developer), as on the maintainer's, the merged chat never opens: the Mac finds a tab's Claude by a process number only those hooks report (found 2026-12-19). The fix is contract ios-chat-without-hooks, merged on 2026-12-19 (PR #44, 3dbea84f); named files and sending use the same lookup. Rows Claude cuts from its file while the device is disconnected can stay on screen: fixed by contract ios-chat-cut-rows, proved and merged on 2026-12-19 (PR #45, af2d4b17); its four check gaps were closed with ios-named-files. Left for later: a waiting question shows its text only when opened (step 5); to-do lists open as JSON; abandoned branches stay visible.
2. **Sending and starting Claude,** no resizing, one Face ID; a folder without a session gets a message box and an account picker. Split in three: 2a, typing without resizing (contract ios-type-without-resizing): proved and merged on 2026-12-19 (PR #46, cada6716); open from its pictures: ⌃C in the row of keys is cut off at the largest text size, and the switched-off Send arrow is faint in dark mode; 2b, sending (contract ios-chat-send, branch feat/ios-chat-send, accepted 2026-12-19 and twice amended that day, model checked, both sides built on 2026-12-19). Its first independent check (2026-12-20) found a fault, so it isn't merged: with a shell draft (`!`) of 17 rows or more in Claude's prompt on the Mac, the second message sent from the phone joined the rest of the draft and its Return ran it in the shell; the gate now has to see on the screen that the prompt is empty before it types, and type nothing when it can't. The second check (2026-12-20) found that fix right but three ways to lose a draft in Claude's prompt (a draft of empty lines, a screen older than the last message's keys, a line beginning with U+0E33); fixed red-first the same day, model first, tests still running. Two risks stay in 2b: a permission prompt or question that opens in the last 25 ms or so (more on a busy Mac) before Claude takes the Return can be answered by it, and a /clear at the Mac in that moment puts the message into the new conversation. 2c, starting Claude in a folder (ios-chat-start, rules approved by the advisor on 2026-12-19, not started).
3. **Files Claude mentions:** images, formatted Markdown, text, folders (contract ios-named-files): proved and merged on 2026-12-20 (PR #47, 272ceea3); the pictures wait for the maintainer's eyes. Known from its check, not planned: at the end of a chat new messages move the chat on behind the open file; a quoted path with a space in running text names only its first part; a closed file in a folder shows "Zero kB". Then video (ios-named-video): MP4, MOV and M4V up to 500 MB play in pieces; proved and merged on 2026-12-20 (PR #48, b9cb6982), the pictures wait for the maintainer's eyes. Left for later, from its proof: one line in the gate so that a handmade list or stat request for a file that was played is logged too (`goesOn` ignores the operation, `HostGateNamedFiles.swift`); eight check gaps; `aVideoStillLoadingSaysSoAndItsNameCanBeReadOnTheBlack` fails now and then on a busy Mac. Then replying with the file open (ios-named-reply, after 2b), each its own contract.
4. **Notifications.** The maintainer made the Apple push key on 2026-12-19 and keeps it until Kage's Settings has a place for it. Push Notifications still has to be turned on for the App ID `net.ninjaapps.kage.mobile` (`asc bundle-ids capabilities add`), when the build is ready, because it can invalidate the App Store profile. The notification extension gets an App ID and a Keychain group of its own, which Xcode should make at the next upload. Two contracts, the Mac's sending (ios-push-mac) and the device's half (ios-push-device), both accepted 2026-12-19, branch feat/ios-push: Claude Code's own status reports (OSC 7501) tell the four events apart without Kage's hooks. The model is done and checked (2026-12-19); the Mac half (Settings → iPhone & iPad asks for the key) was proved and merged on 2026-12-20 (PR #49, cc8ea19e); before the first real send it needs a shortest wait when Apple answers "Retry-After: 0" (in its proof, for the maintainer to decide); the device half isn't started.
5. **Answer buttons** for questions and permissions. Measured on 2026-12-19; rules drafted as two contracts, ios-chat-answer (questions, with a switch on the Mac that is off until turned on) and ios-chat-allow (permissions and plans, after the first is proven). Not started. Tested on 2026-12-18 with throwaway sessions of Claude Code 2.1.353: a `PermissionRequest` hook runs while the terminal's own prompt is shown and usable, for questions (`AskUserQuestion`) and commands alike, and the first answer wins. The hook answered a question with `behavior: allow` plus `updatedInput.answers` and refused a command with `behavior: deny`. After a key in the terminal the late hook answer was ignored; Esc in the terminal ended the waiting hook with SIGTERM. The payload has no `tool_use_id`; `PreToolUse`, which runs right before, has it. Claude Code doesn't document this, so step 5 needs a check that notices when it changes. Allowing a command through the hook was not tried.
6. **Ship:** a Kage release (Mac side) and a new TestFlight build, each only when the maintainer asks; possible after any step. Open. For notifications the build needs: Push Notifications on the App ID net.ninjaapps.kage.mobile, a new App ID net.ninjaapps.kage.mobile.notifications for the decrypting extension, and an export that keeps the aps-environment and keychain-access-groups entitlements (`archive-ios.sh` archives with CODE_SIGNING_ALLOWED=NO; noted 2026-12-20 by the ios-push-device builder).
