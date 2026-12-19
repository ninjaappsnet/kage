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
   Each gate action is one turn of its loop; each app action is one main-actor step.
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
  frames,    \* per channel: frames on the way to the app, in order
  asks,      \* requests for older rows on the way to the gate, in order
  asked,     \* requests made so far
  asking,    \* the app waits for older rows
  shown,     \* the rows on screen
  broken,    \* new rows came that don't follow the shown ones
  startedOver \* rows that could have stayed on screen were dropped

vars == <<rows, cuts, half, owner, current, viewed, watch, started, had, gate, frames, asks, asked, asking, shown, broken, startedOver>>

Conversations == 1..MaxConversations
Watches == 1..MaxWatch
Nothing == [conversation |-> 0, version |-> 0, from |-> 0, rows |-> <<>>]
NotStarted == [conversation |-> 0, version |-> 0, to |-> 0, last |-> 0]
Unused == {c \in Conversations : owner[c] = 0}
Has(guard) == guard \in Guards

HalfWritten == MaxCuts + 1
Written(c, place) == IF place = 0 THEN 0 ELSE IF place <= Len(rows[c]) THEN rows[c][place] ELSE HalfWritten
RowsOf(c, from, to) == [i \in 1..(to - from) |-> <<from + i, Written(c, from + i)>>]
IsInFile(c, row) == row[1] <= Len(rows[c]) /\ rows[c][row[1]] = row[2]
End(page) == IF page.rows = <<>> THEN page.from ELSE page.rows[Len(page.rows)][1]

Init ==
  /\ rows = [c \in Conversations |-> <<>>] /\ cuts = 0 /\ half = {}
  /\ owner = [c \in Conversations |-> IF c \in Tabs THEN c ELSE 0]
  /\ current = [t \in Tabs |-> t]
  /\ viewed = 0 /\ watch = 0 /\ started = 0
  /\ had = NotStarted /\ gate = NotStarted
  /\ frames = [w \in Watches |-> <<>>] /\ asks = <<>>
  /\ asked = 0 /\ asking = FALSE /\ shown = Nothing /\ broken = FALSE /\ startedOver = FALSE

File == <<rows, cuts, half, owner, current>>
Harm == <<broken, startedOver>>
Gate == <<had, gate, frames, asks>>
App == <<viewed, watch, started, asked, asking, shown, Harm>>

(* Claude *)

StartsRow(c) ==
  /\ owner[c] # 0 /\ current[owner[c]] = c /\ c \notin half /\ Len(rows[c]) < MaxRows
  /\ half' = half \cup {c}
  /\ UNCHANGED <<rows, cuts, owner, current, App, Gate>>

EndsRow(c) ==
  /\ c \in half
  /\ half' = half \ {c} /\ rows' = [rows EXCEPT ![c] = Append(@, cuts)]
  /\ UNCHANGED <<cuts, owner, current, App, Gate>>

\* A rewind.
Cuts(c) ==
  /\ owner[c] # 0 /\ current[owner[c]] = c /\ cuts < MaxCuts /\ rows[c] # <<>>
  /\ \E left \in 0..(Len(rows[c]) - 1) : rows' = [rows EXCEPT ![c] = SubSeq(@, 1, left)]
  /\ cuts' = cuts + 1 /\ half' = half \ {c}
  /\ UNCHANGED <<owner, current, App, Gate>>

\* /clear, or a file that was replaced.
NewConversation(t) ==
  /\ Unused # {}
  /\ LET c == CHOOSE c \in Unused : \A d \in Unused : c <= d IN
       /\ owner' = [owner EXCEPT ![c] = t] /\ current' = [current EXCEPT ![t] = c]
  /\ UNCHANGED <<rows, cuts, half, App, Gate>>

\* /resume
Resume(t, c) ==
  /\ owner[c] = t /\ current[t] # c
  /\ current' = [current EXCEPT ![t] = c]
  /\ UNCHANGED <<rows, cuts, half, owner, App, Gate>>

(* The gate *)

Send(frame) == frames' = [frames EXCEPT ![watch] = Append(@, frame)]

\* Without the guard the gate reads a row before its end was written.
Readable(c) == Len(rows[c]) + (IF ~Has("wholeRows") /\ c \in half THEN 1 ELSE 0)

\* The last row the gate has sent is gone, or another one is in its place.
SeesCut == Has("seesCuts") /\ gate # NotStarted /\ Written(gate.conversation, gate.to) # gate.last

MustOpen == watch # 0 /\ (gate.conversation # current[viewed] \/ SeesCut)
MayAdd == watch # 0 /\ ~MustOpen /\ Readable(gate.conversation) > gate.to

Stands(row, c) == row.conversation = c /\ (Written(c, row.to) = row.last \/ ~Has("lastRowStands"))

GateOpens ==
  LET c == current[viewed]
      goesOn == Stands(had, c) /\ Has("goesOn")
      version == IF goesOn THEN had.version ELSE watch * (MaxCuts + 1) + cuts IN
  /\ MustOpen
  /\ \E from \in 0..Readable(c) :
       /\ (Readable(c) > 0) => from < Readable(c)
       /\ Send([kind |-> "opened", conversation |-> c, version |-> version, from |-> from,
                rows |-> RowsOf(c, from, Readable(c))])
  /\ gate' = [conversation |-> c, version |-> version, to |-> Readable(c), last |-> Written(c, Readable(c))]
  /\ had' = NotStarted
  /\ UNCHANGED <<File, App, asks>>

GateAdds ==
  LET c == gate.conversation IN
  /\ MayAdd
  /\ Send([kind |-> "added", conversation |-> c, version |-> gate.version, from |-> gate.to,
           rows |-> RowsOf(c, gate.to, Readable(c))])
  /\ gate' = [gate EXCEPT !.to = Readable(c), !.last = Written(c, Readable(c))]
  /\ UNCHANGED <<File, App, had, asks>>

\* A request about another conversation or version than the gate's gets no answer: an "opened" is already on its way.
\* Rows the gate can't read are answered with an empty page, where from is before.
GateAnswers ==
  /\ watch # 0 /\ ~MustOpen /\ asks # <<>>
  /\ LET ask == Head(asks) IN
       IF ask.conversation = gate.conversation /\ ask.version = gate.version
       THEN \E from \in IF ask.before <= gate.to THEN 0..ask.before ELSE {ask.before} :
              Send([kind |-> "older", conversation |-> ask.conversation, version |-> ask.version, from |-> from,
                    rows |-> RowsOf(ask.conversation, from, ask.before)])
       ELSE UNCHANGED frames
  /\ asks' = Tail(asks)
  /\ UNCHANGED <<File, App, had, gate>>

(* The app *)

LastRow == [conversation |-> shown.conversation, version |-> shown.version, to |-> End(shown),
            last |-> shown.rows[Len(shown.rows)][2]]

EndsChannel ==
  /\ gate' = NotStarted /\ asks' = <<>>
  /\ frames' = IF Has("ownChannel") THEN [w \in Watches |-> <<>>] ELSE frames

Opens(row) ==
  /\ started < MaxWatch
  /\ watch' = started + 1 /\ started' = started + 1 /\ had' = row /\ EndsChannel

Leaves == watch' = 0 /\ had' = NotStarted /\ EndsChannel /\ UNCHANGED started

View(t) ==
  /\ t # viewed
  /\ viewed' = t /\ shown' = Nothing /\ asking' = FALSE
  /\ IF t = 0 THEN Leaves ELSE Opens(NotStarted) \/ Leaves
  /\ UNCHANGED <<File, asked, Harm>>

\* The connection drops or the app leaves the screen; what is shown stays.
Disconnect ==
  /\ watch # 0 /\ Leaves /\ asking' = FALSE
  /\ UNCHANGED <<File, viewed, asked, shown, Harm>>

Reconnect ==
  /\ viewed # 0 /\ watch = 0 /\ Opens(IF shown.rows = <<>> THEN NotStarted ELSE LastRow)
  /\ UNCHANGED <<File, viewed, asked, asking, shown, Harm>>

AsksForOlder ==
  /\ watch # 0 /\ ~asking /\ asked < MaxAsks /\ shown.from > 0
  /\ asks' = Append(asks, [conversation |-> shown.conversation, version |-> shown.version, before |-> shown.from])
  /\ asking' = TRUE /\ asked' = asked + 1
  /\ UNCHANGED <<File, viewed, watch, started, had, gate, frames, shown, Harm>>

IsSame(f) == f.conversation = shown.conversation /\ f.version = shown.version

\* Rows the app has from before are kept when the new ones reach them.
Opened(f) ==
  LET keeps == IsSame(f) /\ shown.from <= f.from /\ (f.from <= End(shown) \/ ~Has("reach"))
      before == SelectSeq(shown.rows, LAMBDA row : row[1] <= f.from)
      couldStay == /\ f.conversation = shown.conversation /\ shown.rows # <<>>
                   /\ shown.from <= f.from /\ f.from <= End(shown)
                   /\ \A i \in DOMAIN shown.rows : IsInFile(shown.conversation, shown.rows[i]) IN
  /\ shown' = [conversation |-> f.conversation, version |-> f.version,
               from |-> IF keeps THEN shown.from ELSE f.from, rows |-> IF keeps THEN before \o f.rows ELSE f.rows]
  /\ startedOver' = (startedOver \/ (couldStay /\ ~keeps /\ shown.from < f.from))
  /\ asking' = (asking /\ ~Has("openedEndsAsking"))
  /\ UNCHANGED broken

Added(f) ==
  /\ shown' = [shown EXCEPT !.rows = @ \o f.rows]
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
  /\ UNCHANGED <<File, viewed, watch, started, had, gate, asks, asked>>

Next ==
  \/ \E c \in Conversations : StartsRow(c) \/ EndsRow(c) \/ Cuts(c)
  \/ \E t \in Tabs : NewConversation(t) \/ View(t) \/ \E c \in Conversations : Resume(t, c)
  \/ GateOpens \/ GateAdds \/ GateAnswers \/ \E w \in Watches : Delivers(w)
  \/ View(0) \/ Disconnect \/ Reconnect \/ AsksForOlder

Spec == Init /\ [][Next]_vars

(* Properties *)

\* Harm: a message is missing between two others, or shown twice, or in the wrong place.
OnceAndInOrder == ~broken /\ \A i \in DOMAIN shown.rows : shown.rows[i][1] = shown.from + i

\* Harm: a message of another tab's conversation shows in this chat.
OnlyTheTabOnScreen == shown.conversation # 0 => viewed # 0 /\ owner[shown.conversation] = viewed

\* Harm: half a message shows, or a row is misread.
OnlyWholeRows == \A i \in DOMAIN shown.rows : shown.rows[i][2] # HalfWritten

AtRest == watch # 0 /\ frames[watch] = <<>> /\ asks = <<>> /\ ~MustOpen /\ ~MayAdd

\* Harm: a message Claude has taken back stays in the chat.
NoCutRowStays == AtRest => \A i \in DOMAIN shown.rows : IsInFile(current[viewed], shown.rows[i])

\* Harm: the chat stays behind, stays in the conversation before /clear, or can never load older messages again.
CatchesUp ==
  AtRest => /\ shown.conversation = current[viewed] /\ End(shown) = Len(rows[shown.conversation]) /\ ~asking

\* Harm: the chat jumps and loads again what it already showed, though nothing was cut.
KeepsWhatItHas == ~startedOver

RECURSIVE Total(_)
Total(files) == IF files = {} THEN 0 ELSE LET c == CHOOSE c \in files : TRUE IN Len(rows[c]) + Total(files \ {c})

\* Bounds that only make the search finish: one row at a time is being written, few frames are on the way, a
\* file is as long as it may get only while the others are empty, and a file is cut twice, or cut once and another
\* conversation begun.
Small ==
  /\ (\A c \in Conversations : Len(rows[c]) < MaxRows) \/ Total(Conversations) <= MaxRows
  /\ Cardinality(half) <= 1 /\ \A w \in Watches : Len(frames[w]) <= MaxOnTheWay
  /\ cuts + MaxConversations - Cardinality(Tabs) - Cardinality(Unused) <= MaxCuts

=============================================================================
