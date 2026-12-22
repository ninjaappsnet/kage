---- MODULE Sight ----
(* How the app learns whether its card is seen. SwiftUI may build the card's view anew while the
   card stays: the old view can say that it is gone only a moment later, when the new one may have
   been heard already.
     view     the number of the view that draws the card
     isBare   nothing lies over it
     told     what this view said last: TRUE for seen
     late     views that are gone and whose word of it is on its way
     app      by: the view the app takes the card to be seen in, or Nowhere. settled: for 0.7 s *)
EXTENDS Integers

CONSTANTS MaxViews, Guards

VARIABLES view, isBare, told, late, app

vars == <<view, isBare, told, late, app>>

Has(g) == g \in Guards
Nowhere == 0

Init == view = 1 /\ isBare = TRUE /\ told = FALSE /\ late = {} /\ app = [by |-> Nowhere, isSettled |-> FALSE]

Seen(v) ==
  IF Has("byView") \/ ~app.isSettled THEN [by |-> v, isSettled |-> FALSE] ELSE app

Gone(v) ==
  IF Has("byView") /\ app.by # v THEN app ELSE [by |-> Nowhere, isSettled |-> FALSE]

\* After each pass of the main run loop.
Looks ==
  /\ told # isBare /\ told' = isBare
  /\ app' = IF isBare THEN Seen(view) ELSE Gone(view)
  /\ UNCHANGED <<view, isBare, late>>

IsBuiltAnew ==
  /\ view < MaxViews /\ view' = view + 1 /\ told' = FALSE
  /\ late' = IF told THEN late \cup {view} ELSE late
  /\ UNCHANGED <<isBare, app>>

OldViewIsHeard(v) ==
  /\ v \in late /\ late' = late \ {v} /\ app' = Gone(v)
  /\ UNCHANGED <<view, isBare, told>>

SomethingCoversOrUncovers == isBare' = ~isBare /\ UNCHANGED <<view, told, late, app>>

Settles ==
  /\ app.by # Nowhere /\ ~app.isSettled /\ app' = [app EXCEPT !.isSettled = TRUE]
  /\ UNCHANGED <<view, isBare, told, late>>

Next ==
  \/ Looks \/ IsBuiltAnew \/ SomethingCoversOrUncovers \/ Settles
  \/ \E v \in late : OldViewIsHeard(v)

Spec ==
  /\ Init /\ [][Next]_vars /\ WF_vars(Looks) /\ WF_vars(Settles)
  /\ \A v \in 1..MaxViews : WF_vars(OldViewIsHeard(v))

(* What must hold *)

\* A settled card is in sight, or the word that it isn't is still to come.
SettledOnlyInSight == app.isSettled => told \/ late # {}

\* A card that stays in sight takes a tap in the end.
SettlesInTheEnd == <>[]isBare => <>[]app.isSettled
====
