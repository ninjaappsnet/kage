-------------------------- MODULE SessionWatch --------------------------
(* The Mac's gate watching a zmx session for a phone (docs/plans/kage-ios.md,
   slice 3). zmx sends every output and the answers to the gate's requests in
   order over one socket; it doesn't announce a new size, so the gate reads the
   terminal's size itself. A screen is asked for in two parts: the history first,
   the visible screen last. When a new screen is needed the gate first waits until the
   size has stood still for a moment, so dragging a window doesn't send one screen after
   another; what arrives meanwhile is dropped, because the new screen has it. The gate tracks where each output ends, also inside an
   escape sequence. A telling output is one after which an earlier screen can't be
   followed any more: it shows that the gate had guessed wrong where the viewer
   joined, or the program left the alternate screen. A size never returns to an
   earlier one here; the contract lists that case as not verified. Time isn't in the
   model: without the wait in Settle the properties still hold, and how often a
   screen may be sent is checked by a test. *)
EXTENDS Integers, Sequences

CONSTANTS MaxOutput, MaxSize, MaxTelling

VARIABLES
  pos,       \* outputs the session has written
  size,      \* the session's size, a new number for every resize
  told,      \* telling outputs so far
  asks,      \* the gate's requests zmx hasn't answered
  wire,      \* what zmx sent and the gate hasn't read
  mode,      \* "asking" | "following" | "settling"
  wanted,    \* the size the gate read last, while asking or settling
  past,      \* the history part: [state, at, size], state "none" | "whole" | "torn"
  requests,  \* screens asked for
  shown,     \* the phone's screen: [size, drawn, at]; size 0 for none
  pastFits,  \* every history sent ended where its visible screen began
  broken     \* an output was skipped, applied twice, or applied to a screen it doesn't fit, or a screen went back

vars == <<pos, size, told, asks, wire, mode, wanted, past, requests, shown, pastFits, broken>>

NoPast == [state |-> "none", at |-> 0, size |-> 0]
NoScreen == [size |-> 0, drawn |-> 0, at |-> 0]
Parts == <<"past", "now">>

Init ==
  /\ pos = 0 /\ size = 1 /\ told = 0
  /\ asks = Parts /\ wire = <<>> /\ mode = "asking" /\ wanted = 1 /\ past = NoPast /\ requests = 1
  /\ shown = NoScreen /\ pastFits = TRUE /\ broken = FALSE

SessionWrites(telling) ==
  /\ pos < MaxOutput /\ (telling => told < MaxTelling)
  /\ pos' = pos + 1
  /\ told' = told + (IF telling THEN 1 ELSE 0)
  /\ wire' = Append(wire, [kind |-> "output", at |-> pos + 1, size |-> size, telling |-> telling])
  /\ UNCHANGED <<size, asks, mode, wanted, past, requests, shown, pastFits, broken>>

Resize ==
  /\ size < MaxSize
  /\ size' = size + 1
  /\ UNCHANGED <<pos, told, asks, wire, mode, wanted, past, requests, shown, pastFits, broken>>

Answer ==
  /\ asks # <<>>
  /\ asks' = Tail(asks)
  /\ wire' = Append(wire, [kind |-> Head(asks), at |-> pos, size |-> size, telling |-> FALSE])
  /\ UNCHANGED <<pos, size, told, mode, wanted, past, requests, shown, pastFits, broken>>

NeedScreen ==
  /\ mode' = "settling" /\ wanted' = size /\ past' = NoPast
  /\ UNCHANGED <<asks, requests>>

\* The size read now is the one read a moment ago, or the wait starts over.
Settle ==
  /\ mode = "settling"
  /\ IF size = wanted
     THEN mode' = "asking" /\ asks' = asks \o Parts /\ requests' = requests + 1 /\ UNCHANGED wanted
     ELSE wanted' = size /\ UNCHANGED <<mode, asks, requests>>
  /\ UNCHANGED <<pos, size, told, wire, past, shown, pastFits, broken>>

ReadWhileSettling(m) ==
  UNCHANGED <<asks, mode, wanted, past, requests, shown, pastFits, broken>>

\* What arrives before the visible screen is already on it. The history that came
\* before such an output no longer fits the visible screen.
ReadWhileAsking(m) ==
  /\ m.kind = "output"
  /\ past' = (IF past.state = "whole" THEN [past EXCEPT !.state = "torn"] ELSE past)
  /\ UNCHANGED <<asks, mode, wanted, requests, shown, pastFits, broken>>

ReadPast(m) ==
  /\ m.kind = "past"
  /\ past' = [state |-> "whole", at |-> m.at, size |-> m.size]
  /\ UNCHANGED <<asks, mode, wanted, requests, shown, pastFits, broken>>

ReadNow(m) ==
  /\ m.kind = "now"
  /\ IF size # wanted
     THEN NeedScreen /\ UNCHANGED <<shown, pastFits, broken>>
     ELSE /\ mode' = "following"
          /\ shown' = [size |-> wanted, drawn |-> m.size, at |-> m.at]
          /\ pastFits' = (pastFits /\ (past.state = "whole" => past.at = m.at /\ past.size = m.size))
          /\ broken' = (broken \/ m.at < shown.at)
          /\ past' = NoPast
          /\ UNCHANGED <<asks, wanted, requests>>

\* The output that shows a new screen is needed isn't passed on: the new screen has it.
ReadWhileFollowing(m) ==
  IF size # shown.size \/ m.telling
  THEN NeedScreen /\ UNCHANGED <<shown, pastFits, broken>>
  ELSE /\ shown' = [shown EXCEPT !.at = m.at]
       /\ broken' = (broken \/ m.at # shown.at + 1 \/ m.size # shown.drawn \/ m.telling)
       /\ UNCHANGED <<asks, mode, wanted, past, requests, pastFits>>

Read ==
  /\ wire # <<>>
  /\ wire' = Tail(wire)
  /\ LET m == Head(wire) IN
       CASE mode = "asking" -> ReadWhileAsking(m) \/ ReadPast(m) \/ ReadNow(m)
         [] mode = "settling" -> ReadWhileSettling(m)
         [] mode = "following" -> ReadWhileFollowing(m)
  /\ UNCHANGED <<pos, size, told>>

\* Once a second, also when nothing arrives.
Tick ==
  /\ mode = "following" /\ size # shown.size
  /\ NeedScreen
  /\ UNCHANGED <<pos, size, told, wire, shown, pastFits, broken>>

Next == Resize \/ Answer \/ Read \/ Tick \/ Settle \/ \E telling \in BOOLEAN : SessionWrites(telling)

Spec == Init /\ [][Next]_vars /\ WF_vars(Answer) /\ WF_vars(Read) /\ WF_vars(Tick) /\ WF_vars(Settle)

\* Harm: a screen drawn for one size is shown at another, so every line wraps wrong.
OneSize == shown.drawn = shown.size

\* Harm: the history ends where the visible screen doesn't begin.
HistoryFits == pastFits

\* Harm: an output is missing from the phone's screen, is on it twice, or lands on a screen it doesn't fit.
OutputFollows == ~broken

\* Harm: the phone shows an old screen while nothing more is coming.
NothingMissed == (mode = "following" /\ wire = <<>>) => shown.at = pos

\* Harm: a busy session makes the Mac send the whole screen over and over.
NoNeedlessScreens == requests <= size + told

\* Harm: the gate takes the answer to an earlier request for the newest one.
NoStaleAnswers == mode # "asking" => (asks = <<>> /\ \A i \in DOMAIN wire : wire[i].kind = "output")

\* Harm: the gate waits for an answer nobody will send.
SomeoneAnswers == mode = "asking" => (asks # <<>> \/ \E i \in DOMAIN wire : wire[i].kind = "now")

\* Harm: the phone never catches up with a session that has gone quiet.
CatchesUp == <>[](mode = "following" /\ shown.size = size /\ shown.at = pos)
=============================================================================
