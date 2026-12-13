-------------------------- MODULE SessionWatch --------------------------
(* The Mac's gate watching a zmx session for a phone (docs/plans/kage-ios.md,
   slice 3). zmx sends every output and the answers to the gate's requests in
   order over one socket; it doesn't announce a new size, so the gate reads the
   terminal's size itself. A screen is asked for in three parts: the visible screen
   as plain text (to count its lines), the history, and the visible screen last. An
   older zmx ignores these and answers only the Info sent after them; it is then asked
   for its whole history, which is one part. When a new screen is needed the gate first
   waits until the size has stood still for a moment, so dragging a window doesn't send
   one screen after another; what arrives meanwhile is dropped, because the new screen
   has it. The gate tracks where each output ends, also inside an escape sequence. A
   telling output is one after which an earlier screen can't be followed any more: it
   shows that the gate had guessed wrong where the viewer joined, or the program left
   the alternate screen. A size never returns to an earlier one here; the contract lists
   that case as not verified. Time isn't in the model: without the wait in Settle the
   properties still hold, and how often a screen may be sent is checked by a test.
   A session can end at any moment. What zmx had sent by then is still read, then the
   end; a request zmx hadn't answered gets no answer. Output that was dropped for a
   screen that never comes is passed on at the end, onto the screen the phone has, also
   when the size changed meanwhile. The gate can still read the last size of a session
   that has just ended here; the code keeps the size it read last. *)
EXTENDS Integers, Sequences

CONSTANTS MaxOutput, MaxSize, MaxTelling

VARIABLES
  alive,     \* the session runs
  captures,  \* whether this zmx answers screen captures
  pos,       \* outputs the session has written
  size,      \* the session's size, a new number for every resize
  told,      \* telling outputs so far
  asks,      \* the gate's requests zmx hasn't read
  wire,      \* what zmx sent and the gate hasn't read
  mode,      \* "starting" | "asking" | "following" | "settling" | "over"
  known,     \* what the gate knows about captures: "unknown" | "yes" | "no"
  wanted,    \* the size the gate read last, while asking or settling
  parts,     \* the parts of the asked-for screen read so far: [kind, at, size]
  torn,      \* an output arrived after the first of these parts
  dropped,   \* outputs read since the phone's screen and not passed on
  requests,  \* screens asked for
  shown,     \* the phone's screen: [size, drawn, at]; size 0 for none
  pastFits,  \* every history sent, and the line count it was cut with, belongs to its visible screen
  broken     \* an output was skipped, applied twice, or applied to a screen it doesn't fit, or a screen went back

session == <<alive, captures, pos, size, told>>
phone == <<shown, pastFits, broken>>
vars == <<session, asks, wire, mode, known, wanted, parts, torn, dropped, requests, phone>>

NoScreen == [size |-> 0, drawn |-> 0, at |-> 0]
Captures == <<"plain", "history", "visible">>
CaptureKinds == {"plain", "history", "visible"}
LastParts == {"visible", "whole"}
Request ==
  CASE known = "unknown" -> Append(Captures, "info")
    [] known = "yes" -> Captures
    [] known = "no" -> <<"whole">>

Init ==
  /\ alive = TRUE /\ captures \in BOOLEAN
  /\ pos = 0 /\ size = 1 /\ told = 0
  /\ asks = <<"info">> /\ wire = <<>> /\ mode = "starting" /\ known = "unknown" /\ wanted = 0
  /\ parts = <<>> /\ torn = FALSE /\ dropped = <<>> /\ requests = 0
  /\ shown = NoScreen /\ pastFits = TRUE /\ broken = FALSE

SessionWrites(telling) ==
  /\ alive /\ pos < MaxOutput /\ (telling => told < MaxTelling)
  /\ pos' = pos + 1
  /\ told' = told + (IF telling THEN 1 ELSE 0)
  /\ wire' = Append(wire, [kind |-> "output", at |-> pos + 1, size |-> size, telling |-> telling])
  /\ UNCHANGED <<alive, captures, size, asks, mode, known, wanted, parts, torn, dropped, requests, phone>>

Resize ==
  /\ alive /\ size < MaxSize
  /\ size' = size + 1
  /\ UNCHANGED <<alive, captures, pos, told, asks, wire, mode, known, wanted, parts, torn, dropped, requests, phone>>

SessionEnds ==
  /\ alive /\ alive' = FALSE
  /\ wire' = Append(wire, [kind |-> "end", at |-> pos, size |-> size, telling |-> FALSE])
  /\ UNCHANGED <<captures, pos, size, told, asks, mode, known, wanted, parts, torn, dropped, requests, phone>>

Answer ==
  /\ alive /\ asks # <<>>
  /\ asks' = Tail(asks)
  /\ wire' = IF Head(asks) \in CaptureKinds /\ ~captures
             THEN wire
             ELSE Append(wire, [kind |-> Head(asks), at |-> pos, size |-> size, telling |-> FALSE])
  /\ UNCHANGED <<session, mode, known, wanted, parts, torn, dropped, requests, phone>>

Ask ==
  /\ mode' = "asking" /\ wanted' = size
  /\ asks' = asks \o Request /\ requests' = requests + 1
  /\ parts' = <<>> /\ torn' = FALSE

NeedScreen ==
  /\ mode' = "settling" /\ wanted' = size
  /\ UNCHANGED <<asks, known, parts, torn, requests>>

\* The size read now is the one read a moment ago, or the wait starts over.
Settle ==
  /\ mode = "settling"
  /\ IF size = wanted
     THEN Ask
     ELSE wanted' = size /\ UNCHANGED <<mode, asks, parts, torn, requests>>
  /\ UNCHANGED <<session, wire, known, dropped, phone>>

\* The first Info names the session's shell, whose terminal has the size.
ReadWhileStarting(m) ==
  IF m.kind = "info"
  THEN Ask /\ UNCHANGED <<known, dropped, phone>>
  ELSE UNCHANGED <<asks, mode, known, wanted, parts, torn, dropped, requests, phone>>

\* An Info read before any capture means there won't be one.
ReadInfo ==
  /\ IF mode = "asking" /\ known = "unknown"
     THEN known' = "no" /\ asks' = asks \o <<"whole">>
     ELSE UNCHANGED <<known, asks>>
  /\ UNCHANGED <<mode, wanted, parts, torn, dropped, requests, phone>>

\* Kept for a session that ends before the next screen. Without a screen it has no place.
Drop(m) == dropped' = IF m.kind = "output" /\ shown # NoScreen THEN Append(dropped, m.at) ELSE dropped

\* What arrives before the visible screen is already on it. The parts that came
\* before such an output no longer fit the visible screen.
ReadOutputWhileAsking(m) ==
  /\ torn' = (torn \/ parts # <<>>)
  /\ Drop(m)
  /\ UNCHANGED <<asks, mode, known, wanted, parts, requests, phone>>

ReadEarlierPart(m) ==
  /\ parts' = Append(parts, m)
  /\ known' = "yes"
  /\ UNCHANGED <<asks, mode, wanted, torn, dropped, requests, phone>>

ReadLastPart(m) ==
  /\ known' = IF m.kind = "visible" THEN "yes" ELSE known
  /\ IF size # wanted
     THEN mode' = "settling" /\ wanted' = size /\ UNCHANGED <<asks, parts, torn, dropped, requests, phone>>
     ELSE /\ mode' = "following" /\ dropped' = <<>>
          /\ shown' = [size |-> wanted, drawn |-> m.size, at |-> m.at]
          /\ pastFits' = (pastFits /\ (~torn => \A i \in DOMAIN parts : parts[i].at = m.at /\ parts[i].size = m.size))
          /\ broken' = (broken \/ m.at < shown.at)
          /\ UNCHANGED <<asks, wanted, parts, torn, requests>>

ReadWhileAsking(m) ==
  CASE m.kind = "output" -> ReadOutputWhileAsking(m)
    [] m.kind \in LastParts -> ReadLastPart(m)
    [] OTHER -> ReadEarlierPart(m)

\* The output that shows a new screen is needed isn't passed on: the new screen has it.
ReadWhileFollowing(m) ==
  IF size # shown.size \/ m.telling
  THEN NeedScreen /\ Drop(m) /\ UNCHANGED phone
  ELSE /\ shown' = [shown EXCEPT !.at = m.at]
       /\ broken' = (broken \/ m.at # shown.at + 1 \/ m.size # shown.drawn \/ m.telling)
       /\ UNCHANGED <<asks, mode, known, wanted, parts, torn, dropped, requests, pastFits>>

\* What was dropped follows the screen the phone has, one output after the other.
ReadEnd ==
  /\ mode' = "over" /\ asks' = <<>> /\ dropped' = <<>>
  /\ shown' = IF dropped = <<>> THEN shown ELSE [shown EXCEPT !.at = dropped[Len(dropped)]]
  /\ broken' = (broken \/ \E i \in DOMAIN dropped : dropped[i] # shown.at + i)
  /\ UNCHANGED <<known, wanted, parts, torn, requests, pastFits>>

ReadMessage(m) ==
  CASE mode = "starting" -> ReadWhileStarting(m)
    [] mode # "starting" /\ m.kind = "info" -> ReadInfo
    [] mode = "asking" /\ m.kind # "info" -> ReadWhileAsking(m)
    [] mode = "settling" /\ m.kind # "info" ->
         Drop(m) /\ UNCHANGED <<asks, mode, known, wanted, parts, torn, requests, phone>>
    [] mode = "following" /\ m.kind # "info" -> ReadWhileFollowing(m)

Read ==
  /\ wire # <<>>
  /\ wire' = Tail(wire)
  /\ IF Head(wire).kind = "end" THEN ReadEnd ELSE ReadMessage(Head(wire))
  /\ UNCHANGED session

\* Once a second, also when nothing arrives.
Tick ==
  /\ mode = "following" /\ size # shown.size
  /\ NeedScreen
  /\ UNCHANGED <<session, wire, dropped, phone>>

Next == Resize \/ SessionEnds \/ Answer \/ Read \/ Tick \/ Settle \/ \E telling \in BOOLEAN : SessionWrites(telling)

Spec == Init /\ [][Next]_vars /\ WF_vars(Answer) /\ WF_vars(Read) /\ WF_vars(Tick) /\ WF_vars(Settle)

Asked(kind) == \E i \in DOMAIN asks : asks[i] = kind
Sent(kind) == \E i \in DOMAIN wire : wire[i].kind = kind
Coming(kind) == Asked(kind) \/ Sent(kind)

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
NoStaleAnswers == mode # "asking" => \A kind \in CaptureKinds \cup LastParts : ~Coming(kind)

\* Harm: the gate waits for an answer nobody will send.
SomeoneAnswers ==
  mode = "asking" =>
    \/ Coming("whole") \/ Sent("visible") \/ (captures /\ Asked("visible"))
    \/ (known = "unknown" /\ Coming("info"))
    \/ Sent("end")

\* Harm: the last words of a session that ends never reach the phone.
NothingLostAtTheEnd == (mode = "over" /\ shown # NoScreen) => shown.at = pos

\* Harm: the phone never catches up with a session that has gone quiet, or never hears that it ended.
CatchesUp == <>[](IF alive THEN mode = "following" /\ shown.size = size /\ shown.at = pos ELSE mode = "over")
=============================================================================
