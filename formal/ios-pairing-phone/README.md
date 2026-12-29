# The phone's half of pairing

`Phone.tla` models what the iPhone or iPad does between scanning a Mac's code and the Mac standing in its list: the
request, the six digits, the wait until somebody typed them, and storing the Mac. It asks what is left of a pairing
that was cut off, by leaving the app, closing the sheet or Start Over, when the cancel misses it or comes too late.

`formal/ios-pairing` has the Mac's half (windows, requests, who gets in), `formal/ios-dial` how one connection is
opened. Neither is repeated here: a window is open, used or gone, and a connection opens or doesn't.

## What it covers

`covers.tsv` lists the regions: `PairingFeature`, the clients it asks with, how `AppFeature` closes a pairing and stores
its Mac, `PairedMacList.add`, `DeviceKeyStore.freshKeys`, where `PairingView` offers Start Over, `SendPermit`, and the
places where `KageSSH` and `KageSSHConnection` look at it.

| In the model | In the code |
|---|---|
| `pairing` | `AppFeature.State.pairing`; `attempt` is the permit it holds, `keyStep` is `stepTheKeyFailedAt` |
| `Begins`, `looksFirst` | `PairingFeature.attempt`, its first `permit.check()` |
| `TakesTheTurn`, `looksInTheTurn` | `DeviceKeyStore.freshKeys`, `Task.checkCancellation()` |
| `DialsFor…`, `Asks…`, `looksBeforeDialling` | `KageSSH.run` and `authenticate`, their first line |
| `HandsOver`, `looksLast` | `ExecHandler.channelActive`, `permit.handOver` |
| `Says`, `looksBeforeAnswering`, `answersCompared` | `PairingFeature.say` and `State.endAttempt` |
| `CutOff`, `withdraws…` | `State.cutOff`, called by `pause`, `startOverTapped` and `AppFeature.closePairing` |
| `Stores`, `Listed`, `NotStored` | `AppFeature`'s effect after `.delegate(.paired)`, and `macStored` |

In the model a cancel misses an attempt that hasn't begun, because TCA registers an effect only once its task runs
(`withTaskCancellation`). One that is found ends the attempt at any later moment or not at all, so nothing here rests on
a cancel but the look inside `freshKeys`.

## What it found

No fault in the code of a4da6ee4 (2026-12-28). Three orders worth knowing:

- An attempt never replaces another one (`NoAttemptIsReplaced`), so that `beginAttempt` only withdraws the permit of the
  one before, without cancelling it, does no harm.
- `macNotStored` can reach a pairing that isn't `.paired` (`failedWhileNotPaired` in `guards.sh`), and `macStored` can close
  a sheet that didn't confirm the Mac (`sameCodeAgain`). Both need the same code scanned again in a new sheet while the
  Mac is still being stored. The Mac's window is closed by then, so that second pairing can't succeed, and what the sheet
  does is true: the Mac is in the list, or it couldn't be saved. Left as it is.
- A Mac that already lets this device in counts as confirmed once the pairing window has ended, also when nobody typed
  the digits: the wait ends with a snapshot asked for with the device's own key, and that Mac takes it. It is then
  stored again under its old id. True as far as it goes, because that Mac does let the device in.

## What it lets through

- What was handed over before the cut-off may still arrive.
- New keys may still be put in place just after a cut-off that comes between `freshKeys`' look and the end of its turn. The
  next attempt waits for that turn, so its code is of the keys the device has.
- A cut-off is one step here. In the app it is one turn of the main thread: something may be handed over in the moment
  between the lock and the withdrawal, and `freshKeys` may look between the withdrawal and the cancel.
- A Mac forgotten while another one is being paired, a list of Macs that can't be read, a restart of the app and a pairing
  code that ran out before it was scanned aren't modelled. A code scanned after its window ended is.
- The Mac's own limits (five requests a window, one phone a window) are `formal/ios-pairing`'s. Here a person may type any
  digits they saw, also old ones, once per window.
- That the Face ID went with the lock lets a key fail, but nothing rests on it: in the Simulator keys aren't bound to it.
- Words, the scanner and the list of projects on the paired screen are left to the tests.

## Bounds

Two codes of two Macs, of which the first may be in the list from the start, the app opened twice, two scans, two
pairings. `Phone.cfg` lets everything fail; `PhoneEnds.cfg` lets nothing fail and asks what comes in the end. On
2026-12-28 `Phone.cfg` was also run once with the app opened three times: nothing found in 77,941,514 distinct states,
15 min 39 s.
