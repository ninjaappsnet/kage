------------------------------ MODULE Chat ------------------------------
(* The iOS app's chat of a tab that runs Claude Code (contract ios-chat).
   Claude appends rows to a conversation file. The gate answers kage1 chat with
   "opened" (the newest rows), then "added" for each later piece, "older" when
   the app asks for rows before the first one it has, and "opened" again when the
   tab moves to another conversation. Every frame names its conversation and the
   rows it holds, from (exclusive) to (inclusive), as file positions do in the code.
   A conversation is a session id and the file that holds it, so a file that is
   replaced counts as another conversation. Closing a channel takes effect later:
   frames of an abandoned channel can still arrive. Each gate action is one turn of
   its loop; each app action is one main-actor step.
   The constants in Guards name the checks the design rests on; Chat.cfg has them
   all, and leaving one out must break a property. *)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS Tabs, MaxRows, MaxConversations, MaxWatch, MaxAsks, MaxOnTheWay, Guards

VARIABLES
  rows,      \* complete rows in each conversation's file
  half,      \* conversations whose file ends in a row that is still being written
  owner,     \* the tab each conversation belongs to, 0 while unused
  current,   \* the conversation each tab is in
  viewed,    \* the tab on screen, 0 for none
  watch,     \* the app's chat channel, 0 for none
  watchTab,  \* the tab each channel was opened for, 0 while unused
  open,      \* channels the gate still serves
  gate,      \* per channel: the conversation and the last row the gate has sent
  frames,    \* per channel: frames on the way to the app, in order
  asks,      \* per channel: requests for older rows on the way to the gate, in order
  asked,     \* requests made so far
  asking,    \* the app waits for older rows
  shown,     \* the rows on screen
  broken     \* a row was skipped or shown twice

vars == <<rows, half, owner, current, viewed, watch, watchTab, open, gate, frames, asks, asked, asking, shown, broken>>

Conversations == 1..MaxConversations
Watches == 1..MaxWatch
Nothing == [conversation |-> 0, from |-> 0, to |-> 0]
NotStarted == [conversation |-> 0, to |-> 0]
Unused == {c \in Conversations : owner[c] = 0}
Started == Cardinality({w \in Watches : watchTab[w] # 0})
Has(guard) == guard \in Guards

Init ==
  /\ rows = [c \in Conversations |-> 0] /\ half = {}
  /\ owner = [c \in Conversations |-> IF c \in Tabs THEN c ELSE 0]
  /\ current = [t \in Tabs |-> t]
  /\ viewed = 0 /\ watch = 0 /\ watchTab = [w \in Watches |-> 0] /\ open = {}
  /\ gate = [w \in Watches |-> NotStarted]
  /\ frames = [w \in Watches |-> <<>>] /\ asks = [w \in Watches |-> <<>>]
  /\ asked = 0 /\ asking = FALSE /\ shown = Nothing /\ broken = FALSE

File == <<rows, half, owner, current>>
App == <<viewed, watch, watchTab, asked, asking, shown, broken>>

(* Claude *)

StartsRow(c) ==
  /\ owner[c] # 0 /\ current[owner[c]] = c /\ c \notin half /\ rows[c] < MaxRows
  /\ half' = half \cup {c}
  /\ UNCHANGED <<rows, owner, current, App, open, gate, frames, asks>>

EndsRow(c) ==
  /\ c \in half
  /\ half' = half \ {c} /\ rows' = [rows EXCEPT ![c] = @ + 1]
  /\ UNCHANGED <<owner, current, App, open, gate, frames, asks>>

\* /clear, or a file that was replaced.
NewConversation(t) ==
  /\ Unused # {}
  /\ LET c == CHOOSE c \in Unused : \A d \in Unused : c <= d IN
       /\ owner' = [owner EXCEPT ![c] = t] /\ current' = [current EXCEPT ![t] = c]
  /\ UNCHANGED <<rows, half, App, open, gate, frames, asks>>

\* /resume
Resume(t, c) ==
  /\ owner[c] = t /\ current[t] # c
  /\ current' = [current EXCEPT ![t] = c]
  /\ UNCHANGED <<rows, half, owner, App, open, gate, frames, asks>>

(* The gate *)

Send(w, frame) == frames' = [frames EXCEPT ![w] = Append(@, frame)]

\* Without the guard the gate reads a row before its end was written.
Readable(c) == rows[c] + (IF ~Has("wholeRows") /\ c \in half THEN 1 ELSE 0)

GateOpens(w) ==
  LET c == current[watchTab[w]] IN
  /\ w \in open /\ gate[w].conversation # c
  /\ \E from \in 0..Readable(c) :
       /\ (Readable(c) > 0) => from < Readable(c)
       /\ Send(w, [kind |-> "opened", conversation |-> c, from |-> from, to |-> Readable(c)])
  /\ gate' = [gate EXCEPT ![w] = [conversation |-> c, to |-> Readable(c)]]
  /\ UNCHANGED <<File, App, open, asks>>

GateAdds(w) ==
  LET c == gate[w].conversation IN
  /\ w \in open /\ c # 0 /\ c = current[watchTab[w]] /\ Readable(c) > gate[w].to
  /\ Send(w, [kind |-> "added", conversation |-> c, from |-> gate[w].to, to |-> Readable(c)])
  /\ gate' = [gate EXCEPT ![w].to = Readable(c)]
  /\ UNCHANGED <<File, App, open, asks>>

\* A request about another conversation than the gate's gets no answer: an "opened" is already on its way.
\* Rows the gate can't read are answered with an empty page, where from is before.
GateAnswers(w) ==
  /\ w \in open /\ asks[w] # <<>>
  /\ LET ask == Head(asks[w]) IN
       IF ask.conversation = gate[w].conversation
       THEN \E from \in 0..ask.before :
              Send(w, [kind |-> "older", conversation |-> ask.conversation, from |-> from, to |-> ask.before])
       ELSE UNCHANGED frames
  /\ asks' = [asks EXCEPT ![w] = Tail(@)]
  /\ UNCHANGED <<File, App, open, gate>>

GateStops(w) ==
  /\ w \in open /\ w # watch
  /\ open' = open \ {w} /\ asks' = [asks EXCEPT ![w] = <<>>]
  /\ UNCHANGED <<File, App, gate, frames>>

(* The app *)

Opens(t) ==
  /\ Started < MaxWatch
  /\ watch' = Started + 1 /\ watchTab' = [watchTab EXCEPT ![Started + 1] = t] /\ open' = open \cup {Started + 1}

Stays == watch' = 0 /\ UNCHANGED <<watchTab, open>>

View(t) ==
  /\ t # viewed
  /\ viewed' = t /\ shown' = Nothing /\ asking' = FALSE
  /\ IF t = 0 THEN Stays ELSE Opens(t) \/ Stays
  /\ UNCHANGED <<File, gate, frames, asks, asked, broken>>

\* The connection drops or the app leaves the screen; what is shown stays.
Disconnect ==
  /\ watch # 0 /\ watch' = 0 /\ asking' = FALSE
  /\ UNCHANGED <<File, viewed, watchTab, open, gate, frames, asks, asked, shown, broken>>

Reconnect ==
  /\ viewed # 0 /\ watch = 0 /\ Opens(viewed)
  /\ UNCHANGED <<File, viewed, gate, frames, asks, asked, asking, shown, broken>>

AsksForOlder ==
  /\ watch # 0 /\ ~asking /\ asked < MaxAsks /\ shown.from > 0
  /\ asks' = [asks EXCEPT ![watch] = Append(@, [conversation |-> shown.conversation, before |-> shown.from])]
  /\ asking' = TRUE /\ asked' = asked + 1
  /\ UNCHANGED <<File, viewed, watch, watchTab, open, gate, frames, shown, broken>>

\* Rows the app has from before are kept when the new ones reach them.
Opened(f) ==
  LET keeps == /\ f.conversation = shown.conversation /\ shown.from <= f.from
               /\ (f.from <= shown.to \/ ~Has("reach")) IN
  /\ shown' = [conversation |-> f.conversation, from |-> IF keeps THEN shown.from ELSE f.from, to |-> f.to]
  /\ broken' = (broken \/ (keeps /\ f.from > shown.to) \/ (f.conversation = shown.conversation /\ f.to < shown.to))
  /\ asking' = (asking /\ ~Has("openedEndsAsking"))

Added(f) ==
  /\ shown' = [shown EXCEPT !.to = f.to]
  /\ broken' = (broken \/ f.conversation # shown.conversation \/ f.from # shown.to)
  /\ UNCHANGED asking

Older(f) ==
  LET fits == f.conversation = shown.conversation /\ f.to = shown.from IN
  /\ asking' = FALSE
  /\ IF fits \/ ~Has("olderFits")
     THEN /\ shown' = [shown EXCEPT !.from = f.from] /\ broken' = (broken \/ ~fits)
     ELSE UNCHANGED <<shown, broken>>

Delivers(w) ==
  /\ frames[w] # <<>>
  /\ LET f == Head(frames[w]) IN
       IF viewed = 0 \/ (w # watch /\ Has("ownChannel"))
       THEN UNCHANGED <<shown, broken, asking>>
       ELSE CASE f.kind = "opened" -> Opened(f)
              [] f.kind = "added" -> Added(f)
              [] f.kind = "older" -> Older(f)
  /\ frames' = [frames EXCEPT ![w] = Tail(@)]
  /\ UNCHANGED <<File, viewed, watch, watchTab, open, gate, asks, asked>>

Next ==
  \/ \E c \in Conversations : StartsRow(c) \/ EndsRow(c)
  \/ \E t \in Tabs : NewConversation(t) \/ View(t) \/ \E c \in Conversations : Resume(t, c)
  \/ \E w \in Watches : GateOpens(w) \/ GateAdds(w) \/ GateAnswers(w) \/ GateStops(w) \/ Delivers(w)
  \/ View(0) \/ Disconnect \/ Reconnect \/ AsksForOlder

Spec == Init /\ [][Next]_vars

(* Properties *)

\* Harm: a message is missing, or shown twice.
OnceAndInOrder == ~broken

\* Harm: a message of another tab's conversation shows in this chat.
OnlyTheTabOnScreen == shown.conversation # 0 => viewed # 0 /\ owner[shown.conversation] = viewed

\* Harm: half a message shows, or a row is misread.
OnlyWholeRows == shown.conversation # 0 => shown.to <= rows[shown.conversation]

AtRest ==
  /\ watch # 0 /\ frames[watch] = <<>> /\ asks[watch] = <<>>
  /\ ~ENABLED GateOpens(watch) /\ ~ENABLED GateAdds(watch)

\* Harm: the chat stays behind, stays in the conversation before /clear, or can never load older messages again.
CatchesUp ==
  AtRest => /\ shown.conversation = current[viewed] /\ shown.to = rows[shown.conversation] /\ ~asking

\* Bounds that only make the search finish: one row at a time is being written, and few frames are on the way.
Small == Cardinality(half) <= 1 /\ \A w \in Watches : Len(frames[w]) <= MaxOnTheWay

=============================================================================
