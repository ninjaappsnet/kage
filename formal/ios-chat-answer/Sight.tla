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
     reached  the parts the card stood still at or below, whatever counted as shown there: a room can be too low to
              read in. The line being typed may take the card past them again, until a scroll takes the card back up
     mover    who moved the card last: the person's finger, the system, which scrolls to a field with the keyboard or
              for a reason of its own, or the app
     time     the number of the card's 0.7 s and of its button's, 0 when none runs that counts. The app never clears a
              number whose time is over; no end on its way bears it, so 0 stands for it here
     ends     ends of times that were replaced or stopped, on their way all the same. A replaced time is cancelled only
              once the new one's task runs, and a stop finds nothing before the task of the time it means has begun.
              An end that was heard gives its number back: the numbers above it move down by one, so the ends bear
              1, 2, and so on, and the time that runs bears the next. An end names its card only for the design in
              which that is asked
     isNew    the card was drawn again and no time began since. Only of use without numbersNeverRepeat
     dead     the latest time was ended by the one before it, so its end never comes. Two times that begin in one pass
              register in whatever order the pool runs them, and one that ends what is registered under its name then
              ends the newer (overtaken). Only of use without noTimeEndsAnother: with it every time runs out, however
              many there are, and its number alone says whether its end counts. MaxLate bounds the ends that are told
              apart here; one more would bear no number that counts either
     words    the person's words for a refusal stand in the field above the button, which is off as long as they do
     finger   on its way since before the button was in sight and on (late), or since before the card itself was, or its
              lines were laid out anew (early)
     tapped   what the app took for a tap on the button, which stands below the last line:
              none, meant, or stray for a finger that was on its way to something else. strayOnCard: the same on a
              button that waits for the card's time alone, such as Don't Allow, a question's Send or a plan's Send Back *)
EXTENDS Integers, FiniteSets

CONSTANTS MaxViews, MaxCards, MaxLayouts, MaxSpan, Parts, MaxLate, LateWays, Guards

VARIABLES view, isBare, told, late, app, card, isOpen, at, read, reached, words, finger, tapped, span, layout, heard, typing,
  mover, time, ends, isNew, dead

room == <<span, layout, typing>>
scroll == <<card, isOpen, at, read, reached, words, finger, tapped, room, mover>>
times == <<time, ends, isNew, dead>>
vars == <<view, isBare, told, late, app, times, scroll, heard>>

Has(g) == g \in Guards
End(n) == IF Parts > n THEN Parts - n + 1 ELSE 1
Shown(first, n) == first..(first + n - 1) \cap 1..Parts
UpTo(first, n) == 1..(first + n - 1) \cap 1..Parts
ReachedAfterAScroll == reached' = reached \cap UpTo(at', span')
IsAllShown == read = 1..Parts
\* Going there takes no part out of sight above that wasn't shown, unless the card stood at it or below it already.
PassesNothing(there) == at..(there - 1) \subseteq read \cup reached
Nowhere == 0
Unseen == [by |-> Nowhere, isSettled |-> FALSE, hasButton |-> FALSE, isButtonSettled |-> FALSE]

Kinds == {"card", "button"}
Runs(of) == IF of = "card" THEN app.by # Nowhere /\ ~app.isSettled ELSE app.hasButton /\ ~app.isButtonSettled

\* The card of an end is asked for only without endsNameTheirTime. Without numbersNeverRepeat two ends may bear one number.
NamesItsCard == ~Has("endsNameTheirTime") \/ ~Has("numbersNeverRepeat")

\* The app counts up. Only whether two numbers are the same is ever asked, so the smallest that no end on its way bears
\* stands for the next one. A count kept with the card would begin again when the card is drawn again.
NextNumber(of, onTheirWay) ==
  IF isNew THEN 1
  ELSE CHOOSE n \in 1..(MaxLate + 1) :
    /\ \A end \in onTheirWay : end.of = of => end.no # n
    /\ \A m \in 1..(n - 1) : \E end \in onTheirWay : end.of = of /\ end.no = m

\* One step of the reducer: the times it starts anew, and those it stops. The end of either may be on its way already.
Hears(new, starts, stops) ==
  LET replaced == IF "replaced" \in LateWays THEN starts ELSE {}
      stopped == IF "stopped" \in LateWays THEN stops \ starts ELSE {}
      canBeLate == {of \in replaced \cup stopped : Runs(of)}
      canBeOvertaken == {of \in starts : Runs(of) /\ "overtaken" \in LateWays /\ ~Has("noTimeEndsAnother")}
  IN \E those \in SUBSET canBeLate, overtaken \in SUBSET canBeOvertaken :
       LET onTheirWay == ends \cup {[of |-> of, no |-> time[of], card |-> IF NamesItsCard THEN card ELSE 0] : of \in those}
       IN /\ Cardinality(onTheirWay) <= MaxLate
          /\ ends' = onTheirWay /\ app' = new
          /\ time' = [of \in Kinds |-> IF of \in starts THEN NextNumber(of, onTheirWay)
                                       ELSE IF of \in stops /\ Has("stopsRetireTheNumber") THEN 0 ELSE time[of]]
          /\ dead' = [of \in Kinds |-> of \in overtaken \/ (dead[of] /\ of \notin starts \cup stops)]

Init ==
  /\ view = 1 /\ isBare = TRUE /\ told = "nothing" /\ late = {} /\ app = Unseen
  /\ card = 1 /\ isOpen = TRUE /\ at = 1 /\ span \in 1..MaxSpan /\ read = {} /\ reached = {} /\ mover = "app"
  /\ words = FALSE /\ finger = "none" /\ tapped = "none" /\ layout = 0 /\ heard = 0 /\ typing = "no"
  /\ time = [of \in Kinds |-> 0] /\ ends = {} /\ isNew = FALSE /\ dead = [of \in Kinds |-> FALSE]

HasButton ==
  /\ isOpen /\ at = End(span)
  /\ IsAllShown \/ ~Has("allowsOnlyWhatWasShown")
InSight == IF ~isBare THEN "nothing" ELSE IF HasButton THEN "button" ELSE "card"

IsLaidOutAnew == Has("settlesAfterLayout") /\ heard # layout
HasLooked == told = InSight /\ ~IsLaidOutAnew

ButtonOf(sight) == IF sight = "button" THEN {"button"} ELSE {}

Seen(v, sight) ==
  IF Has("byView") \/ ~app.isSettled
  THEN /\ Hears([Unseen EXCEPT !.by = v, !.hasButton = sight = "button"], {"card"} \cup ButtonOf(sight), Kinds)
       /\ isNew' = FALSE
  ELSE UNCHANGED <<app, times>>

Gone(v) ==
  IF Has("byView") /\ app.by # v THEN UNCHANGED <<app, times>> ELSE Hears(Unseen, {}, Kinds) /\ UNCHANGED isNew

Scrolled(v, sight) ==
  IF app.by # v THEN UNCHANGED <<app, times>>
  ELSE /\ Hears([app EXCEPT !.hasButton = sight = "button", !.isButtonSettled = FALSE], ButtonOf(sight), {"button"})
       /\ UNCHANGED isNew

LaidOut(v, sight) ==
  IF app.by # v THEN UNCHANGED <<app, times>>
  ELSE /\ Hears([Unseen EXCEPT !.by = v, !.hasButton = sight = "button"], {"card"} \cup ButtonOf(sight), Kinds)
       /\ UNCHANGED isNew

\* After each pass of the main run loop.
Looks ==
  /\ ~HasLooked /\ told' = InSight /\ heard' = layout
  /\ IF ~isBare THEN Gone(view)
     ELSE IF told = "nothing" THEN Seen(view, InSight)
     ELSE IF IsLaidOutAnew THEN LaidOut(view, InSight) ELSE Scrolled(view, InSight)
  /\ UNCHANGED <<view, isBare, late, scroll>>

\* What was shown lives with the view, so a new one starts with nothing, and so does the tap that is looked for.
IsBuiltAnew ==
  /\ view < MaxViews /\ view' = view + 1 /\ told' = "nothing"
  /\ late' = IF told # "nothing" THEN late \cup {view} ELSE late
  /\ at' = 1 /\ read' = {} /\ reached' = {} /\ typing' = "no" /\ tapped' = "none" /\ mover' = "app"
  /\ UNCHANGED <<isBare, app, times, card, isOpen, words, finger, span, layout, heard>>

OldViewIsHeard(v) ==
  /\ v \in late /\ late' = late \ {v} /\ Gone(v)
  /\ UNCHANGED <<view, isBare, told, scroll, heard>>

SomethingCoversOrUncovers ==
  /\ isBare' = ~isBare
  /\ UNCHANGED <<view, told, late, app, times, scroll, heard>>

\* The card stood still for a moment.
Rests ==
  /\ isBare /\ isOpen /\ ~(Shown(at, span) \subseteq read /\ UpTo(at, span) \subseteq reached)
  /\ read' = read \cup Shown(at, span) /\ reached' = reached \cup UpTo(at, span)
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, at, words, finger, tapped, room, mover, heard>>

\* In a room too low to read in nothing counts as shown.
RestsInALowRoom ==
  /\ isBare /\ isOpen /\ ~(UpTo(at, 1) \subseteq reached) /\ reached' = reached \cup UpTo(at, 1)
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, at, read, words, finger, tapped, room, mover, heard>>

\* The lines get other heights, so the same distance from the top is another line. A finger may be on its way to what
\* stood where the button stands now.
LaysOutAnew ==
  /\ layout < MaxLayouts /\ layout' = layout + 1
  /\ span' \in 1..MaxSpan /\ at' \in 1..End(span')
  /\ \/ ~Has("keepsTheLine") \/ at' <= at
     \/ typing = "follows" /\ (Has("followsOnlyFromTheEnd") => PassesNothing(at'))
  /\ finger' \in {finger, "early"} /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, read, reached, words, tapped, typing, heard>>

\* The field stands between the last line and the button. A finger reaches it only there, but a key, or the system, can
\* give it the keyboard from anywhere, and the app then goes to the line being typed.
StartsTyping ==
  /\ HasLooked /\ isBare /\ isOpen /\ typing = "no"
  /\ IF at # End(span) /\ Has("followsOnlyFromTheEnd")
     THEN typing' = "stays" /\ at' = at
     ELSE typing' = "follows" /\ at' = End(span)
  /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, read, reached, words, finger, tapped, span, layout, heard>>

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
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, read, reached, words, finger, tapped, heard>>

\* A scroll of the system for another reason, which the app can't tell from one an assistive way makes for the person,
\* and doesn't undo. It may come while a finger is down, and only the part where the card comes to rest is shown.
SystemScrolls ==
  /\ isBare /\ isOpen /\ typing # "no" /\ span' \in 1..span /\ at' \in 1..End(span')
  /\ layout' = IF span' = span THEN layout ELSE layout + 1
  /\ layout' <= MaxLayouts
  /\ typing' = IF at' = End(span') THEN "follows" ELSE typing
  /\ mover' = "system" /\ (IF span' = span THEN ReachedAfterAScroll ELSE reached' = reached)
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, read, words, finger, tapped, heard>>

StopsTyping ==
  /\ typing # "no" /\ typing' = "no"
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, at, read, reached, words, finger, tapped, span, layout, mover, heard>>

\* A line more in the field, wherever the person had scrolled to since.
GoesToTheTypedLine ==
  /\ HasLooked /\ isBare /\ typing = "follows" /\ at # End(span) /\ at' = End(span)
  /\ Has("followsOnlyFromTheEnd") => PassesNothing(at')
  /\ mover' = "app"
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, read, reached, words, finger, tapped, room, heard>>

\* The person leaves the chat and comes back: the same request is drawn again.
ChatIsLeftAndComesBack ==
  /\ view < MaxViews /\ view' = view + 1 /\ told' = "nothing"
  /\ late' = IF told # "nothing" THEN late \cup {view} ELSE late
  /\ Hears(Unseen, {}, Kinds) /\ isNew' = ~Has("numbersNeverRepeat")
  /\ at' = 1 /\ read' = {} /\ reached' = {} /\ typing' = "no" /\ tapped' = "none" /\ mover' = "app" /\ words' = FALSE
  /\ finger' = IF finger = "none" THEN "none" ELSE "early"
  /\ UNCHANGED <<isBare, card, isOpen, span, layout, heard>>

\* Without numbersNeverRepeat a number is more than a name: a card drawn again begins at 1.
Without(no, n) == IF n > no /\ Has("numbersNeverRepeat") THEN n - 1 ELSE n

\* An end that comes although its time was replaced or stopped.
LateEndIsHeard(end) ==
  /\ end \in ends
  /\ ends' = {IF other.of = end.of THEN [other EXCEPT !.no = Without(end.no, @)] ELSE other : other \in ends \ {end}}
  /\ time' = [time EXCEPT ![end.of] = IF @ = end.no THEN 0 ELSE Without(end.no, @)]
  /\ LET counts == IF Has("endsNameTheirTime") THEN end.no = time[end.of] ELSE end.card = card
     IN app' = IF ~counts THEN app
               ELSE IF end.of = "card" THEN [app EXCEPT !.isSettled = TRUE] ELSE [app EXCEPT !.isButtonSettled = TRUE]
  /\ UNCHANGED <<view, isBare, told, late, isNew, dead, scroll, heard>>

\* In 0.7 s a finger that was on its way when the card came into sight has come down.
Settles ==
  /\ app.by # Nowhere /\ ~app.isSettled /\ ~dead["card"] /\ app' = [app EXCEPT !.isSettled = TRUE]
  /\ time' = [time EXCEPT !["card"] = 0]
  /\ finger' = IF finger = "early" /\ heard = layout THEN "none" ELSE finger
  /\ UNCHANGED <<view, isBare, told, late, ends, isNew, dead, card, isOpen, at, read, reached, words, tapped, room, mover, heard>>

\* In 0.7 s a finger that was on its way when the button came into sight, or turned on, has come down. One that set out
\* before a later layout may still be on its way.
ButtonSettles ==
  /\ app.hasButton /\ ~app.isButtonSettled /\ ~dead["button"] /\ app' = [app EXCEPT !.isButtonSettled = TRUE]
  /\ time' = [time EXCEPT !["button"] = 0]
  /\ finger' = IF heard = layout THEN "none" ELSE finger
  /\ UNCHANGED <<view, isBare, told, late, ends, isNew, dead, card, isOpen, at, read, reached, words, tapped, room, mover, heard>>

\* Allow Once is off while words stand. Clearing them turns it on under whatever finger is on its way.
TypesWords ==
  /\ HasLooked /\ isBare /\ isOpen /\ ~words /\ words' = TRUE
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, at, read, reached, finger, tapped, room, mover, heard>>

ClearsWords ==
  /\ HasLooked /\ isBare /\ isOpen /\ words /\ words' = FALSE
  /\ IF Has("settlesAfterWords") /\ app.hasButton
     THEN Hears([app EXCEPT !.isButtonSettled = FALSE], {"button"}, {}) /\ UNCHANGED isNew
     ELSE UNCHANGED <<app, times>>
  /\ UNCHANGED <<view, isBare, told, late, card, isOpen, at, read, reached, finger, tapped, room, mover, heard>>

\* A finger moves the card in one pass of the run loop, and the look comes after it. It passes every part on its way.
Scrolls ==
  /\ HasLooked /\ isBare /\ at' \in {at - 1, at + 1} \cap 1..End(span) /\ read' = read \cup Shown(at', span)
  /\ typing' = IF typing = "stays" /\ at' = End(span) THEN "follows" ELSE typing
  /\ mover' = "person" /\ ReachedAfterAScroll
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, words, finger, tapped, span, layout, heard>>

\* Measured on an iPad: with the keyboard in the card's field, End goes to the end of the card at once, and of 400 lines
\* only some are drawn on the way. Nothing it passes is shown. Where a part above wasn't shown, a key goes back to it.
KeyMovesTheCard ==
  /\ isBare /\ isOpen /\ typing # "no" /\ at' \in 1..End(span) \ {at}
  /\ Has("keysSkipNothing") => 1..(at' - 1) \subseteq read
  /\ typing' = IF typing = "stays" /\ at' = End(span) THEN "follows" ELSE typing
  /\ mover' = "app" /\ ReachedAfterAScroll
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, read, words, finger, tapped, span, layout, heard>>

FingerSetsOut ==
  /\ HasLooked /\ (InSight # "button" \/ words) /\ finger = "none"
  /\ finger' = IF InSight = "nothing" THEN "early" ELSE "late"
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, at, read, reached, words, tapped, room, mover, heard>>

\* Its request ends: at the Mac, by an answer, or with its hook.
Closes ==
  /\ isOpen /\ isOpen' = FALSE /\ typing' = "no"
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, at, read, reached, words, finger, tapped, span, layout, mover, heard>>

\* The person puts the closed card away and the next one is in its place: a scroll view that isn't the card's own
\* stays where it was.
NextCardComes ==
  /\ ~isOpen /\ card < MaxCards /\ card' = card + 1 /\ isOpen' = TRUE /\ words' = FALSE /\ tapped' = "none"
  /\ at' = IF Has("startsAtTheTop") THEN 1 ELSE at
  /\ read' = {} /\ reached' = {} /\ mover' = "app"
  /\ told' = "nothing" /\ Hears(Unseen, {}, Kinds) /\ UNCHANGED isNew
  /\ finger' = IF finger = "none" THEN "none" ELSE "early"
  /\ UNCHANGED <<view, isBare, late, room, heard>>

\* A tap can come in the same pass as a change, before the look.
FingerComesDown ==
  /\ tapped' = IF /\ InSight = "button" /\ (HasLooked \/ ~Has("looksBeforeATap")) /\ ~words /\ app.isSettled /\ tapped = "none"
                  /\ app.isButtonSettled \/ ~Has("settlesItself")
               THEN IF finger # "none" THEN "stray" ELSE "meant"
               ELSE tapped
  /\ finger' = "none"
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, at, read, reached, words, room, mover, heard>>

\* On a button that waits for the card's time alone. Where on the card it stands makes no difference.
FingerComesDownOnTheCard ==
  /\ finger = "early" /\ finger' = "none"
  /\ tapped' = IF InSight # "nothing" /\ isOpen /\ (HasLooked \/ ~Has("looksBeforeATap")) /\ app.isSettled /\ tapped = "none"
               THEN "strayOnCard" ELSE tapped
  /\ UNCHANGED <<view, isBare, told, late, app, times, card, isOpen, at, read, reached, words, room, mover, heard>>

Next ==
  \/ Looks \/ IsBuiltAnew \/ SomethingCoversOrUncovers \/ Settles \/ ButtonSettles
  \/ Rests \/ RestsInALowRoom \/ KeyboardComes \/ SystemScrolls
  \/ LaysOutAnew \/ StartsTyping \/ StopsTyping \/ GoesToTheTypedLine \/ KeyMovesTheCard
  \/ TypesWords \/ ClearsWords \/ Scrolls \/ FingerSetsOut \/ Closes \/ NextCardComes \/ FingerComesDown
  \/ ChatIsLeftAndComesBack \/ FingerComesDownOnTheCard
  \/ \E v \in late : OldViewIsHeard(v)
  \/ \E end \in ends : LateEndIsHeard(end)

Spec ==
  /\ Init /\ [][Next]_vars /\ WF_vars(Looks) /\ WF_vars(Rests) /\ WF_vars(Settles) /\ WF_vars(ButtonSettles)
  /\ \A v \in 1..MaxViews : WF_vars(OldViewIsHeard(v))

(* What must hold *)

\* A settled card is in sight, or the word that it isn't is still to come.
SettledOnlyInSight == app.isSettled => told # "nothing" \/ late # {}

\* Who taps the button had every line of this card on the screen.
TappedOnlyWhenWhole == tapped \in {"meant", "stray"} => read = 1..Parts

\* No move of the app's takes a part out of sight above that wasn't shown and that the card never stood at or below. On
\* a new card, or in a new view of one, that is every part above the first in sight.
PassesNoUnshownPart ==
  [][mover' = "app" => \A part \in 1..(at' - 1) : part \in read' \cup reached' \/ (card' = card /\ view' = view /\ part < at)]_vars

\* A finger on its way to something else never counts.
NoStrayTap == tapped \notin {"stray", "strayOnCard"}

\* A card that stays in sight takes a tap in the end, once every part was shown, its button stays in sight and no words
\* stand.
SettlesInTheEnd ==
  /\ <>[]isBare => <>[]app.isSettled
  /\ <>[](isBare /\ isOpen /\ at = End(span) /\ ~words /\ IsAllShown) => <>[]app.isButtonSettled

\* The same about a card whose request still waits, which follows from SettlesInTheEnd: only such a card takes a tap.
AnOpenCardSettles == <>[](isBare /\ isOpen) => <>[]app.isSettled
====
