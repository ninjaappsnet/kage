---
name: verify-model-file-preview
description: Model-checks the file explorer's preview pane (clicks, arrow keys resting on a file, closing, switching worktrees, slow, failed or late reads) with TLA+, checks the model still matches the code, and explores the real code through every order up to a bound. Run it after changing FilePreview, FilePreviews, click / press / take in FileExplorerBrowser, onDisappear in FileExplorerPanel, or startOpening / beginLoading / finish / close in FileViewerModel.
---

# Verify the file preview model

## Properties

- **ShowsTheWantedFile.** A worktree's pane shows the file clicked or rested on last, or nothing once closed. Harm: the user reads one file under another row, or a pane they closed comes back.
- **NoLateAnswer.** What the pane renders belongs to the file it names. Harm: a slow read of an earlier file puts its text under the new file's name.
- **LoadingEnds / RestEnds.** A spinner ends with the file or a reason, and a file rested on is shown. Harm: "Opening…" forever, or keys that preview nothing.

## Run

```sh
sh formal/file-preview/tlc.sh formal/file-preview/FilePreview.tla formal/file-preview/FilePreview.cfg \
  && sh formal/file-preview/drift.sh check formal/file-preview/covers.tsv \
  && xcodebuild test -workspace supacode.xcworkspace -scheme supacode-tests -destination "platform=macOS" \
    -derivedDataPath .build/DerivedData -only-testing:supacodeTests/FilePreviewExplorerTests \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" -skipMacroValidation
```

TLC takes about 10 s, the explorer about 30 s after the build. TLC exit 1 prints a counterexample, drift exit 3 means covered code changed, and a failing explorer test prints the shortest sequence of events that breaks a property.

## What it covers

`formal/file-preview/covers.tsv` lists the regions the model describes. The sync commit is the last commit that changed `covers.tsv.sha256` (`git log -1 -- formal/file-preview/covers.tsv.sha256`). When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then `sh formal/file-preview/drift.sh record formal/file-preview/covers.tsv` from the repository root. Never record to make the check pass without reading the change.

`supacodeTests/FilePreviewExplorerTests.swift` runs the real `FilePreviews`, `FilePreview`, `FileExplorerBrowser`, `FileExplorerModel` and `FileViewerModel`, so it needs no syncing.

## Bounds and assumptions

Model: two worktrees, two files, 5 user events. Explorer: two worktrees, a folder and two files, 4 user events, every order of timers and reads between them, each read ending with the file or a reason. A cancelled timer may still wake (cancelling can't take back one that already woke). Reading the same file again with Reload is in the explorer only; a file opening in a tab counts as closing. The explorer stands in for the panel when a worktree leaves the screen (`stopResting`, a new browser, `syncSelection`); `FileExplorerKeyboardTests.aFileAKeyReachedIsForgottenWhenTheExplorerGoesAway` pins that the real panel does it. Left out: the 150 ms themselves (`FileExplorerKeyboardTests`), rendering, and a preview replaced because its host was edited (`FilePreviewTests`).

## Real bug or modelling error

Replay the counterexample against the code one step at a time; the explorer's numbered steps are real calls already. A step the code cannot take in that order is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
