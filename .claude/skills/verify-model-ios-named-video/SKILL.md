---
name: verify-model-ios-named-video
description: Model-checks how the iOS app plays a video a message of Claude names (the player's ranges, pieces asked of the Mac, jumps, closing, dropped connections, late and lost answers, a file that is changed or replaced) with TLA+, and checks the model still matches the code. Run it after changing VideoFeed, VideoLoader, how FilesFeature plays a video, or how DeviceNamedFiles reads a piece.
---

# Verify the video model

## Properties

- **RightBytes.** Harm: the player gets bytes of another place, file or version and shows a broken picture, or a part of a file it was never given.
- **NoMoreThanAsked, NothingForWhatWasGivenUp.** Harm: bytes of before a jump land in what the player wants after it.
- **NothingIsAskedAfterTheEnd.** Harm: the app goes on loading a video nobody watches, over the connection the chat needs.
- **OnePieceAtATime.** Harm: pieces pile up on a slow connection, and the app's memory has no bound.
- **NothingIsForgotten.** Harm: the player waits forever for a range nobody asks for any more.
- **EndsOnlyForAReason.** Harm: the playing stops with a wrong reason, or with none.

## Run

```sh
sh formal/ios-named-video/tlc.sh formal/ios-named-video/Video.tla formal/ios-named-video/Video.cfg \
  && sh formal/ios-named-video/drift.sh check formal/ios-named-video/covers.tsv
```

Exit 0: the properties hold in the model and the covered code is unchanged since the model was last confirmed. TLC exit 1 prints a counterexample; drift exit 3 means covered code changed. TLC takes about three minutes; `TLC_WORKERS=4` in front leaves the Mac some room. `sh formal/ios-named-video/guards.sh` takes out one check of the design at a time and fails when a property doesn't notice.

## What it covers

`formal/ios-named-video/covers.tsv` lists the regions: on the device `VideoFeed` (decides), `VideoLoader` (does) and how `FilesFeature` opens, closes and reconnects a video; on the Mac how a piece is read, what makes a version, and what is looked up anew for each request. `inEveryOrderThePlayerGetsOnlyTheBytesItAskedForInTheirPlaceAndOfOneVersion` (`NamedVideoTests+Walk`) walks the real `VideoFeed` through every order of events within small bounds; `DeviceNamedVideoTests` and `NamedVideoFlowTests` run the real gate. When `drift.sh check` exits 3, read the changed regions, update the model if the behaviour changed (formal-verify skill, maintain branch), run TLC, and only then run `drift.sh record` on the same file from the repository root. Never record to make the check pass without reading the change.

## Bounds and assumptions

See `Video.cfg`. The file is a few bytes long, the player wants one of three ranges (the beginning, everything, everything from a place on), and a piece has a fixed length. Only the file that is open changes, and the search stops when the last video is closed. A version is the file and a counter, so two states of a file always differ; in the code it is the file's number, size and times, which a program that writes through mapped memory can change late. The Mac looks at the version before and after it reads, on one open file. Answers of an earlier connection can still arrive; word of a connection itself comes in order in the model, and in the code connections are numbered, so a late word about an earlier one changes nothing (`connected`, `disconnected` in `VideoFeed`, also walked by the test above). Time, how large pieces are and what the system's player does with the bytes are not in the model.

## Real bug or modelling error

Replay the counterexample as a test of `VideoFeed` in `NamedVideoTests`. An order SSH or the player can't produce is a model error: fix the model. Otherwise it is a real bug: report the steps and the harm; don't change product code unless asked.
