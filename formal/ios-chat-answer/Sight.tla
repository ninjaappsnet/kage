---- MODULE Sight ----
(* How the app learns whether its card is seen. SwiftUI may build the card's view anew while the
   card stays: the old view can say that it is gone only a moment later, when the new one may have
   been heard already.
     view     the number of the view that draws the card
     isBare   nothing lies over it, and it has room: a card pressed to nothing by a keyboard isn't seen
     told     what this view said last: nothing of the card is seen, the card, or its button too
     late     views that are gone and whose word of it is on its way
     app      by: the view the app takes the card to be seen in, or Nowhere. isSettled: for 0.7 s.
              hasButton: its button too. isButtonSettled: the button itself for 0.7 s
   A card taller than its room is scrolled as a whole. A part is what the room shows at a time:
     card     the number of the card, one takes the place of the other
     isOpen   its request still waits. A closed card has no button; its last words and Done stand below what scrolls,
              so the person puts it away from wherever they had scrolled to
     at       the part in sight
     read     the parts of this card that were in sight with nothing over them
     words    the person's words for a refusal stand in the field above the button, which is off as long as they do
     finger   on its way since before the button was in sight and on
     tapped   what the app took for a tap on the button, which stands below the last line:
              none, meant, or stray for a finger that was on its way to something else *)
EXTENDS Integers

CONSTANTS MaxViews, MaxCards, Parts, Guards

VARIABLES view, isBare, told, late, app, card, isOpen, at, read, words, finger, tapped

scroll == <<card, isOpen, at, read, words, finger, tapped>>
vars == <<view, isBare, told, late, app, scroll>>

Has(g) == g \in Guards
Nowhere == 0
Unseen == [by |-> Nowhere, isSettled |-> FALSE, hasButton |-> FALSE, isButtonSettled |-> FALSE]

Init ==
  /\ view = 1 /\ isBare = TRUE /\ told = "nothing" /\ late = {} /\ app = Unseen
  /\ card = 1 /\ isOpen = TRUE /\ at = 1 /\ read = {1} /\ words = FALSE /\ finger = FALSE /\ tapped = "none"

HasButton == isOpen /\ (at = Parts \/ ~Has("belowTheLastLine"))
InSight == IF ~isBare THEN "nothing" ELSE IF HasButton THEN "button" ELSE "card"

Seen(v, sight) ==
  IF Has("byView") \/ ~app.isSettled THEN [Unseen EXCEPT !.by = v, !.hasButton = sight = "button"] ELSE app

Gone(v) ==
  IF Has("byView") /\ app.by # v THEN app ELSE Unseen

Scrolled(v, sight) ==
  IF app.by # v THEN app ELSE [app EXCEPT !.hasButton = sight = "button", !.isButtonSettled = FALSE]

\* After each pass of the main run loop.
Looks ==
  /\ told # InSight /\ told' = InSight
  /\ app' = IF ~isBare THEN Gone(view)
            ELSE IF told = "nothing" THEN Seen(view, InSight) ELSE Scrolled(view, InSight)
  /\ UNCHANGED <<view, isBare, late, scroll>>

IsBuiltAnew ==
  /\ view < MaxViews /\ view' = view + 1 /\ told' = "nothing"
  /\ late' = IF told # "nothing" THEN late \cup {view} ELSE late
  /\ at' = 1 /\ read' = IF isBare THEN read \cup {1} ELSE read
  /\ UNCHANGED <<isBare, app, card, isOpen, words, finger, tapped>>

OldViewIsHeard(v) ==
  /\ v \in late /\ late' = late \ {v} /\ app' = Gone(v)
  /\ UNCHANGED <<view, isBare, told, scroll>>

SomethingCoversOrUncovers ==
  /\ isBare' = ~isBare /\ read' = IF isBare' THEN read \cup {at} ELSE read
  /\ UNCHANGED <<view, told, late, app, card, isOpen, at, words, finger, tapped>>

Settles ==
  /\ app.by # Nowhere /\ ~app.isSettled /\ app' = [app EXCEPT !.isSettled = TRUE]
  /\ UNCHANGED <<view, isBare, told, late, scroll>>

\* In 0.7 s a finger that was on its way when the button came into sight, or turned on, has come down.
ButtonSettles ==
  /\ app.hasButton /\ ~app.isButtonSettled /\ app' = [app EXCEPT !.isButtonSettled = TRUE]
  /\ finger' = FALSE
  /\ UNCHANGED <<view, isBare, told, late, card, isOpen, at, read, words, tapped>>

\* Allow Once is off while words stand. Clearing them turns it on under whatever finger is on its way.
TypesWords ==
  /\ told = InSight /\ isBare /\ isOpen /\ ~words /\ words' = TRUE
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, read, finger, tapped>>

ClearsWords ==
  /\ told = InSight /\ isBare /\ isOpen /\ words /\ words' = FALSE
  /\ app' = IF Has("settlesAfterWords") THEN [app EXCEPT !.isButtonSettled = FALSE] ELSE app
  /\ UNCHANGED <<view, isBare, told, late, card, isOpen, at, read, finger, tapped>>

\* A finger moves the card in one pass of the run loop, and the look comes after it. It passes every part on its way.
Scrolls ==
  /\ told = InSight /\ isBare /\ at' \in {at - 1, at + 1} \cap 1..Parts /\ read' = read \cup {at'}
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, words, finger, tapped>>

FingerSetsOut ==
  /\ told = InSight /\ (InSight # "button" \/ words) /\ ~finger /\ finger' = TRUE
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, read, words, tapped>>

\* Its request ends: at the Mac, by an answer, or with its hook.
Closes ==
  /\ isOpen /\ isOpen' = FALSE
  /\ UNCHANGED <<view, isBare, told, late, app, card, at, read, words, finger, tapped>>

\* The person puts the closed card away and the next one is in its place: a scroll view that isn't the card's own
\* stays where it was.
NextCardComes ==
  /\ ~isOpen /\ card < MaxCards /\ card' = card + 1 /\ isOpen' = TRUE /\ words' = FALSE /\ tapped' = "none"
  /\ at' = IF Has("startsAtTheTop") THEN 1 ELSE at
  /\ read' = IF isBare THEN {at'} ELSE {}
  /\ told' = "nothing" /\ app' = Unseen
  /\ UNCHANGED <<view, isBare, late, finger>>

FingerComesDown ==
  /\ told = InSight
  /\ tapped' = IF /\ InSight = "button" /\ ~words /\ app.isSettled /\ tapped = "none"
                  /\ app.isButtonSettled \/ ~Has("settlesItself")
               THEN IF finger THEN "stray" ELSE "meant"
               ELSE tapped
  /\ finger' = FALSE
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, read, words>>

Next ==
  \/ Looks \/ IsBuiltAnew \/ SomethingCoversOrUncovers \/ Settles \/ ButtonSettles
  \/ TypesWords \/ ClearsWords \/ Scrolls \/ FingerSetsOut \/ Closes \/ NextCardComes \/ FingerComesDown
  \/ \E v \in late : OldViewIsHeard(v)

Spec ==
  /\ Init /\ [][Next]_vars /\ WF_vars(Looks) /\ WF_vars(Settles) /\ WF_vars(ButtonSettles)
  /\ \A v \in 1..MaxViews : WF_vars(OldViewIsHeard(v))

(* What must hold *)

\* A settled card is in sight, or the word that it isn't is still to come.
SettledOnlyInSight == app.isSettled => told # "nothing" \/ late # {}

\* Who taps the button had every line of this card on the screen.
TappedOnlyWhenWhole == tapped # "none" => read = 1..Parts

\* A finger on its way to something else never counts.
NoStrayTap == tapped # "stray"

\* A card that stays in sight takes a tap in the end, once its button stays in sight and no words stand.
SettlesInTheEnd ==
  /\ <>[]isBare => <>[]app.isSettled
  /\ <>[](isBare /\ isOpen /\ at = Parts /\ ~words) => <>[]app.isButtonSettled
====
