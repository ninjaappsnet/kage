------------------------------ MODULE Chat ------------------------------
(* The iOS app's chat of a tab that runs Claude Code (contracts ios-chat and
   ios-chat-cut-rows). Claude appends rows to a conversation file, and can cut rows
   off its end and write on from there (a rewind). The gate answers kage1 chat with
   "opened" (the newest rows), then "added" for each later piece, "older" when the
   app asks for rows before the first one it has, and "opened" again when the tab
   moves to another conversation or the gate finds its last row gone. Every frame
   names its conversation and the rows it holds, from (exclusive) on, as file
   positions do in the code.
   A row is its place and the number of cuts made before it was written, so a row
   that was cut and the one written in its place later differ. All rows have the
   same length, so a new row can begin exactly where a cut one began.
   A conversation is a session id and the file that holds it, so a file that is
   replaced counts as another conversation. Every channel is a gate process of its
   own, which knows nothing of the ones before it: the app says in its request what
   it last had, and the gate goes on from there when that row still stands. A
   version names a file as long as nothing is cut off it. The code makes a new one
   up at random; here it is the channel and the number of cuts.
   Frames of a channel the app has left can still arrive. What its gate does from
   then on is left out, because the app can't tell it from what was on its way.
   The app drops such frames (ownChannel), so with the guard they end with the
   channel here, which only saves states.
   The gate reads a row, or the bytes it marks one by, with calls of their own, and Claude
   can write or cut between any two of them. A turn of its loop begins with the last row
   of the file, the turn's end, and reads nothing after it. Claude cuts only the end of its
   file, so as long as that row stands, so does every row before it: the gate looks at it
   once more when it has read all, and throws the turn away when it is gone (endStands).
   Only a cut can change what a turn reads, so a turn without one is a single step
   (WholeTurn). A cut finds the gate anywhere in a turn (Cuts), and the rest of that turn
   then takes the steps one by one. All other events change nothing the turn reads, so they
   come before it or after it.
   Each app action is one main-actor step.
   The constants in Guards name the checks the design rests on; Chat.cfg has them
   all, and leaving one out must break a property. *)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS Tabs, MaxRows, MaxCuts, MaxConversations, MaxWatch, MaxAsks, MaxOnTheWay, Guards

VARIABLES
  rows,      \* the complete rows in each conversation's file, each as the number of cuts made before it was written
  cuts,      \* how often Claude has cut rows off a file
  half,      \* conversations whose file ends in a row that is still being written
  owner,     \* the tab each conversation belongs to, 0 while unused
  current,   \* the conversation each tab is in
  viewed,    \* the tab on screen, 0 for none
  watch,     \* the app's chat channel, 0 for none
  started,   \* channels opened so far
  had,       \* until the gate first opens: the last row the app had when it opened the channel
  gate,      \* the conversation, its version, and the last row the gate has sent on the channel
  turn,      \* what the gate has read so far in a turn that a cut came into
  frames,    \* per channel: frames on the way to the app, in order
  asks,      \* requests for older rows on the way to the gate, in order
  asked,     \* requests made so far
  asking,    \* the app waits for older rows
  shown,     \* the rows on screen
  broken,    \* new rows came that don't follow the shown ones
  startedOver \* rows that could have stayed on screen were dropped

vars == <<rows, cuts, half, owner, current, viewed, watch, started, had, gate, turn, frames, asks, asked, asking, shown, broken, startedOver>>

Conversations == 1..MaxConversations
Watches == 1..MaxWatch
Nothing == [conversation |-> 0, version |-> 0, from |-> 0, rows |-> <<>>, last |-> 0]
NoRow == [conversation |-> 0, version |-> 0, to |-> 0, last |-> 0]
NotStarted == NoRow
NotReading == [kind |-> "none", step |-> "none", conversation |-> 0, version |-> 0, end |-> 0, last |-> 0, from |-> 0,
               to |-> 0, rows |-> <<>>]
Unused == {c \in Conversations : owner[c] = 0}
Has(guard) == guard \in Guards

HalfWritten == MaxCuts + 1
Written(c, place) == IF place = 0 THEN 0 ELSE IF place <= Len(rows[c]) THEN rows[c][place] ELSE HalfWritten
IsInFile(c, row) == row[1] <= Len(rows[c]) /\ rows[c][row[1]] = row[2]
End(page) == IF page.rows = <<>> THEN page.from ELSE page.rows[Len(page.rows)][1]

Init ==
  /\ rows = [c \in Conversations |-> <<>>] /\ cuts = 0 /\ half = {}
  /\ owner = [c \in Conversations |-> IF c \in Tabs THEN c ELSE 0]
  /\ current = [t \in Tabs |-> t]
  /\ viewed = 0 /\ watch = 0 /\ started = 0
  /\ had = NoRow /\ gate = NotStarted /\ turn = NotReading
  /\ frames = [w \in Watches |-> <<>>] /\ asks = <<>>
  /\ asked = 0 /\ asking = FALSE /\ shown = Nothing /\ broken = FALSE /\ startedOver = FALSE

File == <<rows, cuts, half, owner, current>>
Harm == <<broken, startedOver>>
Gate == <<had, gate, turn, frames, asks>>
App == <<viewed, watch, started, asked, asking, shown, Harm>>

(* The gate's turn: what it reads, without sending anything *)

\* Without the guard the gate reads a row before its end was written.
Readable(c) == Len(rows[c]) + (IF ~Has("wholeRows") /\ c \in half THEN 1 ELSE 0)

Begun(kind, c) ==
  [NotReading EXCEPT !.kind = kind, !.step = "check", !.conversation = c, !.end = Readable(c),
   !.last = Written(c, Readable(c)), !.to = Readable(c)]

\* The last row the gate has sent is gone, or another one is in its place.
SeesCut == Has("seesCuts") /\ Written(gate.conversation, gate.to) # gate.last

IsCaughtUp ==
  gate.conversation = current[viewed] /\ asks = <<>> /\ ~SeesCut /\ Readable(gate.conversation) <= gate.to

\* A look at a file that holds nothing new reads nothing either.
TurnsToTake ==
  IF watch = 0 \/ turn # NotReading \/ IsCaughtUp THEN {}
  ELSE {Begun(IF gate.conversation # current[viewed] THEN "opened" ELSE IF asks # <<>> THEN "older" ELSE "added",
              current[viewed])}

Stands(row, c) == row.conversation = c /\ (Written(c, row.to) = row.last \/ ~Has("lastRowStands"))

\* A request about another conversation or version than the gate's gets no answer: an "opened" is already on its way.
\* Rows the gate can't read are answered with an empty page, where from is before.
AfterTheCheck(t) ==
  CASE t.kind = "opened" ->
         {[t EXCEPT !.step = "rows", !.version = IF Stands(had, t.conversation) /\ Has("goesOn") THEN had.version
                                                ELSE watch * (MaxCuts + 1) + cuts]}
    [] t.kind # "opened" /\ SeesCut -> {Begun("opened", t.conversation)}
    [] t.kind = "added" /\ ~SeesCut -> {[t EXCEPT !.step = "rows", !.version = gate.version, !.from = gate.to]}
    [] t.kind = "older" /\ ~SeesCut ->
         LET ask == Head(asks) IN
         IF ask.conversation = gate.conversation /\ ask.version = gate.version
         THEN {[t EXCEPT !.step = step, !.version = ask.version, !.to = ask.before] :
                 step \in IF ask.before <= gate.to THEN {"rows", "end"} ELSE {"end"}}
         ELSE {[t EXCEPT !.kind = "ignored", !.step = "end"]}

\* New rows are read onwards from the last one sent, all others backwards from the end of the page.
NextPlace(t) == IF t.kind = "added" THEN t.from + Len(t.rows) + 1 ELSE t.to - Len(t.rows)
HasNext(t) == NextPlace(t) > 0 /\ NextPlace(t) <= t.to

\* Without endStands a row can be gone, which ends the page.
AfterARow(t) ==
  LET row == <<NextPlace(t), Written(t.conversation, NextPlace(t))>> IN
  IF row[1] > Readable(t.conversation) THEN [t EXCEPT !.step = "end"]
  ELSE [t EXCEPT !.rows = IF t.kind = "added" THEN Append(@, row) ELSE <<row>> \o @]

AfterOneStep(t) ==
  CASE t.step = "check" -> AfterTheCheck(t)
    [] t.step = "rows" /\ HasNext(t) -> {AfterARow(t)}
    [] OTHER -> {}

RECURSIVE Onwards(_)
Onwards(turns) == turns \cup UNION {Onwards(AfterOneStep(t)) : t \in turns}

\* A page ends after any number of rows.
CanEnd(t) == t.step = "end" \/ (t.step = "rows" /\ (t.rows # <<>> \/ ~HasNext(t)))

(* Claude *)

\* Nobody reads the file of a tab that is not on screen, so what happens in it could as well happen once it is.
IsOnScreen(c) == viewed # 0 /\ current[viewed] = c

StartsRow(c) ==
  /\ IsOnScreen(c) /\ c \notin half /\ Len(rows[c]) < MaxRows
  /\ half' = half \cup {c}
  /\ UNCHANGED <<rows, cuts, owner, current, App, Gate>>

EndsRow(c) ==
  /\ c \in half
  /\ half' = half \ {c} /\ rows' = [rows EXCEPT ![c] = Append(@, cuts)]
  /\ UNCHANGED <<cuts, owner, current, App, Gate>>

\* Bounds the search: no other file has a bearing on what a turn reads.
IsAlone(c) == \A d \in Conversations \ {c} : rows[d] = <<>>

\* A rewind. The gate can be anywhere in a turn.
Cuts(c) ==
  /\ IsOnScreen(c) /\ cuts < MaxCuts /\ rows[c] # <<>>
  /\ turn' \in {turn} \cup IF IsAlone(c) THEN Onwards(TurnsToTake) ELSE {}
  /\ \E left \in 0..(Len(rows[c]) - 1) : rows' = [rows EXCEPT ![c] = SubSeq(@, 1, left)]
  /\ cuts' = cuts + 1 /\ half' = half \ {c}
  /\ UNCHANGED <<owner, current, App, had, gate, frames, asks>>

\* /clear, or a file that was replaced.
BeginsConversation ==
  /\ viewed # 0 /\ Unused # {}
  /\ LET c == CHOOSE c \in Unused : \A d \in Unused : c <= d IN
       /\ owner' = [owner EXCEPT ![c] = viewed] /\ current' = [current EXCEPT ![viewed] = c]
  /\ UNCHANGED <<rows, cuts, half, App, Gate>>

\* /resume
Resumes(c) ==
  /\ viewed # 0 /\ owner[c] = viewed /\ current[viewed] # c
  /\ current' = [current EXCEPT ![viewed] = c]
  /\ UNCHANGED <<rows, cuts, half, owner, App, Gate>>

(* The gate *)

\* The page's last row is marked here, after the rows were read.
Sends(t) ==
  LET from == IF t.kind = "added" THEN t.from ELSE t.to - Len(t.rows)
      to == from + Len(t.rows)
      last == IF t.kind = "older" THEN 0 ELSE Written(t.conversation, to) IN
  /\ frames' = [frames EXCEPT ![watch] = Append(@, [kind |-> t.kind, conversation |-> t.conversation,
                 version |-> t.version, from |-> from, rows |-> t.rows, last |-> last])]
  /\ IF t.kind = "older"
     THEN asks' = Tail(asks) /\ UNCHANGED <<had, gate>>
     ELSE /\ gate' = [conversation |-> t.conversation, version |-> t.version, to |-> to, last |-> last]
          /\ had' = NoRow /\ UNCHANGED asks

Ends(t) ==
  /\ turn' = NotReading
  /\ IF Has("endStands") /\ Written(t.conversation, t.end) # t.last THEN UNCHANGED <<had, gate, frames, asks>>
     ELSE IF t.kind = "added" /\ t.rows = <<>> THEN UNCHANGED <<had, gate, frames, asks>>
     ELSE IF t.kind = "ignored" THEN asks' = Tail(asks) /\ UNCHANGED <<had, gate, frames>>
     ELSE Sends(t)

WholeTurn == \E t \in Onwards(TurnsToTake) : CanEnd(t) /\ Ends(t) /\ UNCHANGED <<File, App>>

RestOfATurn ==
  /\ turn # NotReading
  /\ \/ turn' \in AfterOneStep(turn) /\ UNCHANGED <<had, gate, frames, asks>>
     \/ CanEnd(turn) /\ Ends(turn)
  /\ UNCHANGED <<File, App>>

(* The app *)

LastRow == [conversation |-> shown.conversation, version |-> shown.version, to |-> End(shown),
            last |-> shown.last]

\* Without endStands the last row of a page can be gone before it is marked.
HasMark == End(shown) > 0 /\ shown.last # HalfWritten

EndsChannel ==
  /\ gate' = NotStarted /\ asks' = <<>> /\ UNCHANGED turn
  /\ frames' = IF Has("ownChannel") THEN [w \in Watches |-> <<>>] ELSE frames

OpensChannel(row) ==
  /\ started < MaxWatch
  /\ watch' = started + 1 /\ started' = started + 1 /\ had' = row /\ EndsChannel

Leaves == watch' = 0 /\ had' = NoRow /\ EndsChannel /\ UNCHANGED started

\* The tabs differ in nothing but their number, so the first one on screen is called tab 1.
View(t) ==
  /\ t # viewed /\ (started > 0 \/ t \in {0, 1})
  /\ viewed' = t /\ shown' = Nothing /\ asking' = FALSE
  /\ IF t = 0 THEN Leaves ELSE OpensChannel(NoRow) \/ Leaves
  /\ UNCHANGED <<File, asked, Harm>>

\* The connection drops or the app leaves the screen; what is shown stays.
Disconnect ==
  /\ watch # 0 /\ Leaves /\ asking' = FALSE
  /\ UNCHANGED <<File, viewed, asked, shown, Harm>>

Reconnect ==
  /\ viewed # 0 /\ watch = 0 /\ OpensChannel(IF HasMark THEN LastRow ELSE NoRow)
  /\ UNCHANGED <<File, viewed, asked, asking, shown, Harm>>

AsksForOlder ==
  /\ watch # 0 /\ ~asking /\ asked < MaxAsks /\ shown.from > 0
  /\ asks' = Append(asks, [conversation |-> shown.conversation, version |-> shown.version, before |-> shown.from])
  /\ asking' = TRUE /\ asked' = asked + 1
  /\ UNCHANGED <<File, viewed, watch, started, had, gate, turn, frames, shown, Harm>>

IsSame(f) == f.conversation = shown.conversation /\ f.version = shown.version

\* The page begins no later than the end of the last shown row, so no row between them is missing.
Reaches(f) == f.from <= End(shown)

\* Rows the app has from before are kept when the new ones reach them.
Opened(f) ==
  LET keeps == IsSame(f) /\ (Reaches(f) \/ ~Has("reach"))
      before == SelectSeq(shown.rows, LAMBDA row : row[1] <= f.from)
      from == IF keeps /\ shown.from < f.from THEN shown.from ELSE f.from
      couldStay == /\ f.conversation = shown.conversation /\ shown.rows # <<>> /\ Reaches(f)
                   /\ \A i \in DOMAIN shown.rows : IsInFile(shown.conversation, shown.rows[i]) IN
  /\ shown' = [conversation |-> f.conversation, version |-> f.version, from |-> from,
               rows |-> IF keeps THEN before \o f.rows ELSE f.rows, last |-> f.last]
  /\ startedOver' = (startedOver \/ (couldStay /\ shown.from < from))
  /\ asking' = (asking /\ ~Has("openedEndsAsking"))
  /\ UNCHANGED broken

Added(f) ==
  /\ shown' = [shown EXCEPT !.rows = @ \o f.rows, !.last = f.last]
  /\ broken' = (broken \/ ~IsSame(f) \/ f.from # End(shown))
  /\ UNCHANGED <<asking, startedOver>>

Older(f) ==
  /\ asking' = FALSE
  /\ IF (IsSame(f) /\ End(f) = shown.from) \/ ~Has("olderFits")
     THEN shown' = [shown EXCEPT !.from = f.from, !.rows = f.rows \o @]
     ELSE UNCHANGED shown
  /\ UNCHANGED Harm

Delivers(w) ==
  /\ frames[w] # <<>>
  /\ LET f == Head(frames[w]) IN
       IF viewed = 0 \/ (w # watch /\ Has("ownChannel"))
       THEN UNCHANGED <<shown, Harm, asking>>
       ELSE CASE f.kind = "opened" -> Opened(f)
              [] f.kind = "added" -> Added(f)
              [] f.kind = "older" -> Older(f)
  /\ frames' = [frames EXCEPT ![w] = Tail(@)]
  /\ UNCHANGED <<File, viewed, watch, started, had, gate, turn, asks, asked>>

Next ==
  \/ \E c \in Conversations : StartsRow(c) \/ EndsRow(c) \/ Cuts(c)
  \/ WholeTurn \/ RestOfATurn
  \/ /\ turn = NotReading
     /\ \/ BeginsConversation \/ \E c \in Conversations : Resumes(c)
        \/ \E w \in Watches : Delivers(w)
        \/ \E t \in {0} \cup Tabs : View(t)
        \/ Disconnect \/ Reconnect \/ AsksForOlder

Spec == Init /\ [][Next]_vars

(* Properties *)

\* Harm: a message is missing between two others, or shown twice, or in the wrong place.
OnceAndInOrder == ~broken /\ \A i \in DOMAIN shown.rows : shown.rows[i][1] = shown.from + i

\* Harm: a message of another tab's conversation shows in this chat.
OnlyTheTabOnScreen == shown.conversation # 0 => viewed # 0 /\ owner[shown.conversation] = viewed

\* Harm: half a message shows, or a row is misread.
OnlyWholeRows == \A i \in DOMAIN shown.rows : shown.rows[i][2] # HalfWritten

\* The gate has nothing left to do until a file changes or the tab moves to another conversation.
AtRest == watch # 0 /\ frames[watch] = <<>> /\ turn = NotReading /\ IsCaughtUp

\* Harm: a message Claude has taken back stays in the chat.
NoCutRowStays == AtRest => \A i \in DOMAIN shown.rows : IsInFile(current[viewed], shown.rows[i])

\* Harm: the chat stays behind, stays in the conversation before /clear, or can never load older messages again.
CatchesUp ==
  AtRest => /\ shown.conversation = current[viewed] /\ End(shown) = Len(rows[shown.conversation]) /\ ~asking

\* Harm: the chat jumps and loads again what it already showed, though nothing was cut and the new page reaches it.
KeepsWhatItHas == ~startedOver

\* Harm: the gate reads on and on and the chat stands still. Onwards lists all a turn can still do, so it ends by itself.
\* Only a cut puts a turn into the variable, so one is thrown away and read again at most once for each cut.
EveryTurnEnds ==
  turn # NotReading => \A t \in Onwards({turn}) : CanEnd(t) \/ (t.step \in {"check", "rows"} /\ AfterOneStep(t) # {})

RECURSIVE Total(_)
Total(files) == IF files = {} THEN 0 ELSE LET c == CHOOSE c \in files : TRUE IN Len(rows[c]) + Total(files \ {c})

\* A third channel shows that the app still names the right last row after a page joined the rows it had. One tab, one
\* conversation and a frame on the way are enough for that.
IsSmallWithThreeChannels ==
  /\ viewed <= 1 /\ \A c \in Conversations \ {1} : rows[c] = <<>>
  /\ Cardinality(Unused) = MaxConversations - Cardinality(Tabs)
  /\ \A w \in Watches : Len(frames[w]) <= 1

\* Bounds that only make the search finish: one row at a time is being written, few frames are on the way, a
\* file is as long as it may get only while the others are empty, and a file is cut twice, or cut once and another
\* conversation begun.
Small ==
  /\ started <= 2 \/ IsSmallWithThreeChannels
  /\ (\A c \in Conversations : Len(rows[c]) < MaxRows) \/ Total(Conversations) <= MaxRows
  /\ Cardinality(half) <= 1 /\ \A w \in Watches : Len(frames[w]) <= MaxOnTheWay
  /\ cuts + MaxConversations - Cardinality(Tabs) - Cardinality(Unused) <= MaxCuts

=============================================================================
