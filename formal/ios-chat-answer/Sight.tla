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
   A card taller than its room is scrolled as a whole. Its lines are cut into parts, and the room shows one or more:
     card     the number of the card, one takes the place of the other
     isOpen   its request still waits. A closed card has no button; its last words and Done stand below what scrolls,
              so the person puts it away from wherever they had scrolled to
     at       the first part in sight
     span     how many parts the room shows. It changes with the room, and when the lines are laid out anew
     layout   how often the lines of a card were laid out anew: the phone was turned, the chat got another width, the
              text size or the room changed. heard: the layout the last look found
     typing   the field above the button has the keyboard. follows: the app keeps the line being typed in sight.
              stays: the field got the keyboard while the end of the card was out of sight, and the card keeps its line
              until its end was in sight
     read     the parts of this card that were shown: with nothing over them, under the person's finger or with the
              card at rest. What passes while anything else moves the card isn't
     mover    who moved the card last: the person's finger, the system, which scrolls to a field with the keyboard or
              for a reason of its own, or the app
     words    the person's words for a refusal stand in the field above the button, which is off as long as they do
     finger   on its way since before the button was in sight and on
     tapped   what the app took for a tap on the button, which stands below the last line:
              none, meant, or stray for a finger that was on its way to something else *)
EXTENDS Integers

CONSTANTS MaxViews, MaxCards, MaxLayouts, MaxSpan, Parts, Guards

VARIABLES view, isBare, told, late, app, card, isOpen, at, read, words, finger, tapped, span, layout, heard, typing, mover

room == <<span, layout, typing>>
scroll == <<card, isOpen, at, read, words, finger, tapped, room, mover>>
vars == <<view, isBare, told, late, app, scroll, heard>>

Has(g) == g \in Guards
End(n) == IF Parts > n THEN Parts - n + 1 ELSE 1
Shown(first, n) == first..(first + n - 1) \cap 1..Parts
IsAllShown == read = 1..Parts
\* Going there takes no part out of sight above that wasn't shown.
PassesNothing(there) == at..(there - 1) \subseteq read
Nowhere == 0
Unseen == [by |-> Nowhere, isSettled |-> FALSE, hasButton |-> FALSE, isButtonSettled |-> FALSE]

Init ==
  /\ view = 1 /\ isBare = TRUE /\ told = "nothing" /\ late = {} /\ app = Unseen
  /\ card = 1 /\ isOpen = TRUE /\ at = 1 /\ span \in 1..MaxSpan /\ read = {} /\ mover = "app"
  /\ words = FALSE /\ finger = FALSE /\ tapped = "none" /\ layout = 0 /\ heard = 0 /\ typing = "no"

HasButton ==
  /\ isOpen /\ at = End(span)
  /\ IsAllShown \/ ~Has("allowsOnlyWhatWasShown")
InSight == IF ~isBare THEN "nothing" ELSE IF HasButton THEN "button" ELSE "card"

IsLaidOutAnew == Has("settlesAfterLayout") /\ heard # layout
HasLooked == told = InSight /\ ~IsLaidOutAnew

Seen(v, sight) ==
  IF Has("byView") \/ ~app.isSettled THEN [Unseen EXCEPT !.by = v, !.hasButton = sight = "button"] ELSE app

Gone(v) ==
  IF Has("byView") /\ app.by # v THEN app ELSE Unseen

Scrolled(v, sight) ==
  IF app.by # v THEN app ELSE [app EXCEPT !.hasButton = sight = "button", !.isButtonSettled = FALSE]

LaidOut(v, sight) ==
  IF app.by # v THEN app ELSE [Unseen EXCEPT !.by = v, !.hasButton = sight = "button"]

\* After each pass of the main run loop.
Looks ==
  /\ ~HasLooked /\ told' = InSight /\ heard' = layout
  /\ app' = IF ~isBare THEN Gone(view)
            ELSE IF told = "nothing" THEN Seen(view, InSight)
            ELSE IF IsLaidOutAnew THEN LaidOut(view, InSight) ELSE Scrolled(view, InSight)
  /\ UNCHANGED <<view, isBare, late, scroll>>

\* What was shown lives with the view, so a new one starts with nothing, and so does the tap that is looked for.
IsBuiltAnew ==
  /\ view < MaxViews /\ view' = view + 1 /\ told' = "nothing"
  /\ late' = IF told # "nothing" THEN late \cup {view} ELSE late
  /\ at' = 1 /\ read' = {} /\ typing' = "no" /\ tapped' = "none" /\ mover' = "app"
  /\ UNCHANGED <<isBare, app, card, isOpen, words, finger, span, layout, heard>>

OldViewIsHeard(v) ==
  /\ v \in late /\ late' = late \ {v} /\ app' = Gone(v)
  /\ UNCHANGED <<view, isBare, told, scroll, heard>>

SomethingCoversOrUncovers ==
  /\ isBare' = ~isBare
  /\ UNCHANGED <<view, told, late, app, scroll, heard>>

\* The card stood still for a moment.
Rests ==
  /\ isBare /\ isOpen /\ ~(Shown(at, span) \subseteq read) /\ read' = read \cup Shown(at, span)
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, words, finger, tapped, room, mover, heard>>

\* The lines get other heights, so the same distance from the top is another line. A finger may be on its way to what
\* stood where the button stands now.
LaysOutAnew ==
  /\ layout < MaxLayouts /\ layout' = layout + 1
  /\ span' \in 1..MaxSpan /\ at' \in 1..End(span')
  /\ \/ ~Has("keepsTheLine") \/ at' <= at
     \/ typing = "follows" /\ (Has("followsOnlyFromTheEnd") => PassesNothing(at'))
  /\ finger' \in {finger, TRUE} /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, read, words, tapped, typing, heard>>

\* The field stands between the last line and the button. A finger reaches it only there, but a key, or the system, can
\* give it the keyboard from anywhere, and the app then goes to the line being typed.
StartsTyping ==
  /\ HasLooked /\ isBare /\ isOpen /\ typing = "no"
  /\ IF at # End(span) /\ Has("followsOnlyFromTheEnd")
     THEN typing' = "stays" /\ at' = at
     ELSE typing' = "follows" /\ at' = End(span)
  /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, read, words, finger, tapped, span, layout, heard>>

\* Measured on an iPhone and an iPad: each time the keyboard comes on the screen the system scrolls to the field that has
\* the focus, wherever the card stands. The app stops that scroll and puts the card back, unless it is keeping the line
\* being typed in sight. The keyboard takes some of the room.
KeyboardComes ==
  /\ isOpen /\ typing # "no" /\ span' \in 1..span
  /\ layout' = IF span' = span THEN layout ELSE layout + 1
  /\ layout' <= MaxLayouts
  /\ LET follows == typing = "follows" /\ PassesNothing(End(span'))
     IN IF Has("staysWhenTheKeyboardComes") /\ ~follows THEN at' = at /\ typing' = typing
        ELSE at' = End(span') /\ typing' = "follows"
  /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, read, words, finger, tapped, heard>>

\* A scroll of the system for another reason, which the app can't tell from one an assistive way makes for the person,
\* and doesn't undo. It may come while a finger is down, and only the part where the card comes to rest is shown.
SystemScrolls ==
  /\ isBare /\ isOpen /\ typing # "no" /\ span' \in 1..span /\ at' \in 1..End(span')
  /\ layout' = IF span' = span THEN layout ELSE layout + 1
  /\ layout' <= MaxLayouts
  /\ typing' = IF at' = End(span') THEN "follows" ELSE typing
  /\ mover' = "system"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, read, words, finger, tapped, heard>>

StopsTyping ==
  /\ typing # "no" /\ typing' = "no"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, read, words, finger, tapped, span, layout, mover, heard>>

\* A line more in the field, wherever the person had scrolled to since.
GoesToTheTypedLine ==
  /\ HasLooked /\ isBare /\ typing = "follows" /\ at # End(span) /\ at' = End(span)
  /\ Has("followsOnlyFromTheEnd") => PassesNothing(at')
  /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, read, words, finger, tapped, room, heard>>

Settles ==
  /\ app.by # Nowhere /\ ~app.isSettled /\ app' = [app EXCEPT !.isSettled = TRUE]
  /\ UNCHANGED <<view, isBare, told, late, scroll, heard>>

\* In 0.7 s a finger that was on its way when the button came into sight, or turned on, has come down. One that set out
\* before a later layout may still be on its way.
ButtonSettles ==
  /\ app.hasButton /\ ~app.isButtonSettled /\ app' = [app EXCEPT !.isButtonSettled = TRUE]
  /\ finger' = (finger /\ heard # layout)
  /\ UNCHANGED <<view, isBare, told, late, card, isOpen, at, read, words, tapped, room, mover, heard>>

\* Allow Once is off while words stand. Clearing them turns it on under whatever finger is on its way.
TypesWords ==
  /\ HasLooked /\ isBare /\ isOpen /\ ~words /\ words' = TRUE
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, read, finger, tapped, room, mover, heard>>

ClearsWords ==
  /\ HasLooked /\ isBare /\ isOpen /\ words /\ words' = FALSE
  /\ app' = IF Has("settlesAfterWords") THEN [app EXCEPT !.isButtonSettled = FALSE] ELSE app
  /\ UNCHANGED <<view, isBare, told, late, card, isOpen, at, read, finger, tapped, room, mover, heard>>

\* A finger moves the card in one pass of the run loop, and the look comes after it. It passes every part on its way.
Scrolls ==
  /\ HasLooked /\ isBare /\ at' \in {at - 1, at + 1} \cap 1..End(span) /\ read' = read \cup Shown(at', span)
  /\ typing' = IF typing = "stays" /\ at' = End(span) THEN "follows" ELSE typing
  /\ mover' = "person"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, words, finger, tapped, span, layout, heard>>

\* Measured on an iPad: with the keyboard in the card's field, End goes to the end of the card at once, and of 400 lines
\* only some are drawn on the way. Nothing it passes is shown. Where a part above wasn't shown, a key goes back to it.
KeyMovesTheCard ==
  /\ isBare /\ isOpen /\ typing # "no" /\ at' \in 1..End(span) \ {at}
  /\ Has("keysSkipNothing") => 1..(at' - 1) \subseteq read
  /\ typing' = IF typing = "stays" /\ at' = End(span) THEN "follows" ELSE typing
  /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, read, words, finger, tapped, span, layout, heard>>

FingerSetsOut ==
  /\ HasLooked /\ (InSight # "button" \/ words) /\ ~finger /\ finger' = TRUE
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, read, words, tapped, room, mover, heard>>

\* Its request ends: at the Mac, by an answer, or with its hook.
Closes ==
  /\ isOpen /\ isOpen' = FALSE /\ typing' = "no"
  /\ UNCHANGED <<view, isBare, told, late, app, card, at, read, words, finger, tapped, span, layout, mover, heard>>

\* The person puts the closed card away and the next one is in its place: a scroll view that isn't the card's own
\* stays where it was.
NextCardComes ==
  /\ ~isOpen /\ card < MaxCards /\ card' = card + 1 /\ isOpen' = TRUE /\ words' = FALSE /\ tapped' = "none"
  /\ at' = IF Has("startsAtTheTop") THEN 1 ELSE at
  /\ read' = {} /\ mover' = "app"
  /\ told' = "nothing" /\ app' = Unseen
  /\ UNCHANGED <<view, isBare, late, finger, room, heard>>

\* A tap can come in the same pass as a change, before the look.
FingerComesDown ==
  /\ tapped' = IF /\ InSight = "button" /\ (HasLooked \/ ~Has("looksBeforeATap")) /\ ~words /\ app.isSettled /\ tapped = "none"
                  /\ app.isButtonSettled \/ ~Has("settlesItself")
               THEN IF finger THEN "stray" ELSE "meant"
               ELSE tapped
  /\ finger' = FALSE
  /\ UNCHANGED <<view, isBare, told, late, app, card, isOpen, at, read, words, room, mover, heard>>

Next ==
  \/ Looks \/ IsBuiltAnew \/ SomethingCoversOrUncovers \/ Settles \/ ButtonSettles
  \/ Rests \/ KeyboardComes \/ SystemScrolls
  \/ LaysOutAnew \/ StartsTyping \/ StopsTyping \/ GoesToTheTypedLine \/ KeyMovesTheCard
  \/ TypesWords \/ ClearsWords \/ Scrolls \/ FingerSetsOut \/ Closes \/ NextCardComes \/ FingerComesDown
  \/ \E v \in late : OldViewIsHeard(v)

Spec ==
  /\ Init /\ [][Next]_vars /\ WF_vars(Looks) /\ WF_vars(Rests) /\ WF_vars(Settles) /\ WF_vars(ButtonSettles)
  /\ \A v \in 1..MaxViews : WF_vars(OldViewIsHeard(v))

(* What must hold *)

\* A settled card is in sight, or the word that it isn't is still to come.
SettledOnlyInSight == app.isSettled => told # "nothing" \/ late # {}

\* Who taps the button had every line of this card on the screen.
TappedOnlyWhenWhole == tapped # "none" => read = 1..Parts

\* No move of the app's takes a part out of sight above that wasn't shown. On a new card, or in a new view of one, that
\* is every part above the first in sight.
PassesNoUnshownPart ==
  [][mover' = "app" => \A part \in 1..(at' - 1) : part \in read' \/ (card' = card /\ view' = view /\ part < at)]_vars

\* A finger on its way to something else never counts.
NoStrayTap == tapped # "stray"

\* A card that stays in sight takes a tap in the end, once every part was shown, its button stays in sight and no words
\* stand.
SettlesInTheEnd ==
  /\ <>[]isBare => <>[]app.isSettled
  /\ <>[](isBare /\ isOpen /\ at = End(span) /\ ~words /\ IsAllShown) => <>[]app.isButtonSettled
====
