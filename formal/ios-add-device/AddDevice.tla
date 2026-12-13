--------------------------- MODULE AddDevice ---------------------------
(* Add Device in Settings (docs/plans/kage-ios.md, slice 2): the pane asks this
   Mac to open a pairing window, shows it, and confirms or cancels it, and it
   lists the paired devices. Every request is answered later, in any order.
   Pairing.tla covers what the Mac does with the windows; this module covers
   which window an answer changes and which list the pane shows. *)
EXTENDS Integers, FiniteSets

CONSTANTS MaxWindows, MaxRemovals

VARIABLES
  starting,   \* the pane waits for a window it asked for
  starts,     \* number of requests for a window the Mac hasn't handled
  opened,     \* windows the Mac opened whose answer hasn't arrived
  shown,      \* the window the pane shows, or 0
  over,       \* the shown window can't take a code any more
  confirming, \* the pane waits for the answer to a typed code
  closing,    \* the pane waits for the answer to its cancel
  asked,      \* windows with a confirm the Mac hasn't handled
  answers,    \* set of <<w, "added" | "wrong" | "gone">>: confirm answers that haven't arrived
  cancelling, \* windows with a cancel the Mac hasn't handled
  cancelled,  \* set of <<w, closed>>: cancel answers that haven't arrived
  live,       \* windows open on the Mac
  blamed,     \* the window whose confirm failure the pane shows, or 0
  made,       \* number of windows made so far (bound)
  devices,    \* how often the Mac's device list has changed
  removals,   \* number of removals so far (bound)
  removed,    \* removals whose answer hasn't arrived
  loads,      \* list requests: Asked, or the list the Mac read for one that hasn't arrived
  listed      \* the list the pane shows

window == <<starting, starts, opened, shown, over, confirming, closing, asked, answers, cancelling, cancelled, live,
            blamed, made>>
list == <<devices, removals, removed, loads, listed>>
vars == <<window, list>>

Windows == 1..MaxWindows
Asked == -1

Init ==
  /\ starting = FALSE /\ starts = 0 /\ opened = {} /\ shown = 0 /\ over = FALSE /\ confirming = FALSE
  /\ closing = FALSE /\ asked = {} /\ answers = {} /\ cancelling = {} /\ cancelled = {} /\ live = {}
  /\ blamed = 0 /\ made = 0
  /\ devices = 0 /\ removals = 0 /\ removed = 0 /\ loads = {Asked} /\ listed = 0

Click ==
  /\ shown = 0 /\ ~starting
  /\ made + starts < MaxWindows
  /\ starting' = TRUE
  /\ starts' = starts + 1
  /\ UNCHANGED <<opened, shown, over, confirming, closing, asked, answers, cancelling, cancelled, live, blamed, made>>
  /\ UNCHANGED list

MacOpens ==
  /\ starts > 0
  /\ starts' = starts - 1
  /\ made' = made + 1
  /\ live' = live \cup {made + 1}
  /\ opened' = opened \cup {made + 1}
  /\ UNCHANGED <<starting, shown, over, confirming, closing, asked, answers, cancelling, cancelled, blamed>>
  /\ UNCHANGED list

\* Remote Login is off, or the window could not be opened.
MacRefuses ==
  /\ starts > 0
  /\ starts' = starts - 1
  /\ starting' = FALSE
  /\ UNCHANGED <<opened, shown, over, confirming, closing, asked, answers, cancelling, cancelled, live, blamed, made>>
  /\ UNCHANGED list

Started(w) ==
  /\ w \in opened
  /\ opened' = opened \ {w}
  /\ starting' = FALSE
  /\ shown' = w
  /\ over' = FALSE /\ confirming' = FALSE /\ closing' = FALSE /\ blamed' = 0
  /\ UNCHANGED <<starts, asked, answers, cancelling, cancelled, live, made>>
  /\ UNCHANGED list

Confirm ==
  /\ shown # 0 /\ ~confirming /\ ~over /\ ~closing
  /\ confirming' = TRUE
  /\ blamed' = 0
  /\ asked' = asked \cup {shown}
  /\ UNCHANGED <<starting, starts, opened, shown, over, closing, answers, cancelling, cancelled, live, made>>
  /\ UNCHANGED list

\* The code is right and the window still open, the code is wrong, or the window is gone.
MacConfirms(w) ==
  /\ w \in asked
  /\ asked' = asked \ {w}
  /\ \/ /\ w \in live /\ live' = live \ {w}
        /\ answers' = answers \cup {<<w, "added">>}
        /\ devices' = devices + 1
     \/ /\ w \in live /\ answers' = answers \cup {<<w, "wrong">>}
        /\ UNCHANGED <<live, devices>>
     \/ /\ w \notin live /\ answers' = answers \cup {<<w, "gone">>}
        /\ UNCHANGED <<live, devices>>
  /\ UNCHANGED <<starting, starts, opened, shown, over, confirming, closing, cancelling, cancelled, blamed, made>>
  /\ UNCHANGED <<removals, removed, loads, listed>>

Dismiss == shown' = 0 /\ over' = FALSE /\ confirming' = FALSE /\ closing' = FALSE /\ blamed' = 0

\* A new list request replaces one that hasn't arrived.
Load == loads' = {Asked}

\* An answer changes the pane only when it is about the window the pane shows, and
\* a refusal doesn't bring back a window that is over.
Confirmed(w, answer) ==
  /\ <<w, answer>> \in answers
  /\ answers' = answers \ {<<w, answer>>}
  /\ IF shown = w /\ answer = "added" THEN Dismiss
     ELSE IF shown = w /\ ~over
     THEN /\ confirming' = FALSE
          /\ blamed' = w
          /\ over' = (answer = "gone")
          /\ UNCHANGED <<shown, closing>>
     ELSE UNCHANGED <<shown, over, confirming, closing, blamed>>
  /\ IF answer = "added" THEN Load ELSE UNCHANGED loads
  /\ UNCHANGED <<starting, starts, opened, asked, cancelling, cancelled, live, made>>
  /\ UNCHANGED <<devices, removals, removed, listed>>

\* The window's 5 minutes pass, for the pane and for the Mac.
Expire ==
  /\ shown # 0 /\ ~over
  /\ over' = TRUE /\ confirming' = FALSE /\ blamed' = 0
  /\ live' = live \ {shown}
  /\ UNCHANGED <<starting, starts, opened, shown, closing, asked, answers, cancelling, cancelled, made>>
  /\ UNCHANGED list

\* An open window stays shown until the Mac says it is closed.
Cancel ==
  /\ shown # 0 /\ ~closing
  /\ IF over
     THEN Dismiss /\ UNCHANGED cancelling
     ELSE /\ closing' = TRUE
          /\ cancelling' = cancelling \cup {shown}
          /\ UNCHANGED <<shown, over, confirming, blamed>>
  /\ UNCHANGED <<starting, starts, opened, asked, answers, cancelled, live, made>>
  /\ UNCHANGED list

MacCancels(w) ==
  /\ w \in cancelling
  /\ cancelling' = cancelling \ {w}
  /\ \/ live' = live \ {w} /\ cancelled' = cancelled \cup {<<w, TRUE>>}
     \/ live' = live /\ cancelled' = cancelled \cup {<<w, FALSE>>}
  /\ UNCHANGED <<starting, starts, opened, shown, over, confirming, closing, asked, answers, blamed, made>>
  /\ UNCHANGED list

Cancelled(w, closed) ==
  /\ <<w, closed>> \in cancelled
  /\ cancelled' = cancelled \ {<<w, closed>>}
  /\ IF shown = w /\ closed THEN Dismiss
     ELSE IF shown = w THEN closing' = FALSE /\ UNCHANGED <<shown, over, confirming, blamed>>
     ELSE UNCHANGED <<shown, over, confirming, closing, blamed>>
  /\ UNCHANGED <<starting, starts, opened, asked, answers, cancelling, live, made>>
  /\ UNCHANGED list

MacRemoves ==
  /\ removals < MaxRemovals
  /\ removals' = removals + 1 /\ devices' = devices + 1 /\ removed' = removed + 1
  /\ UNCHANGED window /\ UNCHANGED <<loads, listed>>

Removed ==
  /\ removed > 0
  /\ removed' = removed - 1
  /\ Load
  /\ UNCHANGED window /\ UNCHANGED <<devices, removals, listed>>

MacLists ==
  /\ Asked \in loads
  /\ loads' = (loads \ {Asked}) \cup {devices}
  /\ UNCHANGED window /\ UNCHANGED <<devices, removals, removed, listed>>

Listed(read) ==
  /\ read \in loads \ {Asked}
  /\ loads' = loads \ {read}
  /\ listed' = read
  /\ UNCHANGED window /\ UNCHANGED <<devices, removals, removed>>

Next ==
  \/ Click \/ MacOpens \/ MacRefuses \/ Confirm \/ Expire \/ Cancel \/ MacRemoves \/ Removed \/ MacLists
  \/ \E w \in Windows :
       \/ Started(w) \/ MacConfirms(w) \/ MacCancels(w)
       \/ \E answer \in {"added", "wrong", "gone"} : Confirmed(w, answer)
       \/ \E closed \in BOOLEAN : Cancelled(w, closed)
  \/ \E read \in 0..(MaxWindows + MaxRemovals) : Listed(read)

Spec == Init /\ [][Next]_vars

\* Harm: two clicks open two windows and the Mac accepts pairing requests the pane doesn't show.
OneStart == starts + Cardinality(opened) <= 1

\* Harm: a window stays open on the Mac with nothing in Settings that can close it.
NoForgottenWindow == \A w \in live : (w = shown /\ ~over) \/ w \in opened

\* Harm: the pane says a code was wrong for a window it wasn't typed into.
FailureBelongs == blamed \in {0, shown}

\* Harm: the pane accepts a second code, or none at all, because of another window's answer.
WaitsForItsOwn ==
  (shown # 0 /\ ~over) =>
    (confirming <=> (shown \in asked \/ \E a \in {"added", "wrong", "gone"} : <<shown, a>> \in answers))

\* Harm: Cancel stays disabled although no answer is coming.
CanCancel == closing => (shown \in cancelling \/ \E closed \in BOOLEAN : <<shown, closed>> \in cancelled)

\* Harm: a window that is over asks for a code again.
OverStays == [][(over /\ shown' = shown) => over']_vars

\* Harm: Add Device stays disabled after the answer came.
NotStuck == starting <=> (starts + Cardinality(opened) > 0)

\* Harm: a removed device is listed as if it still had access, or an added one is missing.
ListIsCurrent ==
  (loads = {} /\ removed = 0 /\ \A w \in Windows : <<w, "added">> \notin answers) => listed = devices
=============================================================================
