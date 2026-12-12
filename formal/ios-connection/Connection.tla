--------------------------- MODULE Connection ---------------------------
(* The iOS app's view connection to one paired Mac while a session is watched
   (docs/plans/kage-ios.md, slice 3). Each connection gets a generation; the
   gate answers kage1 watch with the screen captured at some output position,
   then each later output in order. The connection can drop at any time and
   frames from a dropped connection can still be delivered late. Each step is
   one main-actor step in MacConnectionFeature. *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxGen, MaxOutput

VARIABLES
  scene,       \* "active" | "background"
  state,       \* "idle" | "connecting" | "watching" | "waiting" | "stopped"
  gen,         \* generation of the current connection
  live,        \* generations whose SSH connection is still open
  macOut,      \* outputs the session has produced so far
  sent,        \* frames on the wire: <<gen, "capture"|"output", position>>
  screenGen,   \* generation the shown screen came from
  shownUpTo,   \* output position the shown screen includes
  broken       \* an output was shown twice or skipped

vars == <<scene, state, gen, live, macOut, sent, screenGen, shownUpTo, broken>>

Init ==
  /\ scene = "active" /\ state = "idle" /\ gen = 0 /\ live = {}
  /\ macOut = 0 /\ sent = {} /\ screenGen = 0 /\ shownUpTo = 0 /\ broken = FALSE

Connect ==
  /\ scene = "active" /\ state \in {"idle", "waiting"} /\ gen < MaxGen
  /\ live = {}
  /\ state' = "connecting"
  /\ gen' = gen + 1
  /\ live' = live \cup {gen + 1}
  /\ UNCHANGED <<scene, macOut, sent, screenGen, shownUpTo, broken>>

\* The gate answers the watch: capture at the current position.
GateCaptures ==
  /\ state = "connecting" /\ gen \in live
  /\ \A f \in sent : ~(f[1] = gen /\ f[2] = "capture")
  /\ sent' = sent \cup {<<gen, "capture", macOut>>}
  /\ UNCHANGED <<scene, state, gen, live, macOut, screenGen, shownUpTo, broken>>

SessionWrites ==
  /\ macOut < MaxOutput
  /\ macOut' = macOut + 1
  /\ sent' = sent \cup {<<g, "output", macOut + 1>> : g \in {g2 \in live : \E f \in sent : f[1] = g2 /\ f[2] = "capture"}}
  /\ UNCHANGED <<scene, state, gen, live, screenGen, shownUpTo, broken>>

\* One SSH channel delivers its frames in the order they were sent.
Before(a, b) == a[1] = b[1] /\ ((a[2] = "capture" /\ b[2] = "output") \/ (a[2] = b[2] /\ a[3] < b[3]))

Deliver(f) ==
  /\ f \in sent
  /\ \A e \in sent : ~Before(e, f)
  /\ sent' = sent \ {f}
  /\ IF f[1] # gen \/ state \notin {"connecting", "watching"}
     THEN UNCHANGED <<state, screenGen, shownUpTo, broken>>
     ELSE IF f[2] = "capture"
          THEN /\ state' = "watching" /\ screenGen' = f[1] /\ shownUpTo' = f[3]
               /\ UNCHANGED broken
          ELSE /\ broken' = (broken \/ screenGen # f[1] \/ f[3] # shownUpTo + 1)
               /\ shownUpTo' = f[3]
               /\ UNCHANGED <<state, screenGen>>
  /\ UNCHANGED <<scene, gen, live, macOut>>

\* The watch fails; the app asks its SSH connection to close, which ends later.
Drop ==
  /\ gen \in live /\ state \in {"connecting", "watching"}
  /\ state' = "waiting"
  /\ UNCHANGED <<scene, gen, live, macOut, sent, screenGen, shownUpTo, broken>>

Closed(g) ==
  /\ g \in live /\ (g # gen \/ state = "waiting")
  /\ live' = live \ {g}
  /\ UNCHANGED <<scene, state, gen, macOut, sent, screenGen, shownUpTo, broken>>

HostKeyChanged ==
  /\ state = "connecting"
  /\ live' = {}
  /\ state' = "stopped"
  /\ UNCHANGED <<scene, gen, macOut, sent, screenGen, shownUpTo, broken>>

LeaveScreen ==
  /\ scene = "active"
  /\ scene' = "background"
  /\ live' = {}
  /\ state' = IF state = "stopped" THEN "stopped" ELSE "idle"
  /\ UNCHANGED <<gen, macOut, sent, screenGen, shownUpTo, broken>>

ComeBack ==
  /\ scene = "background"
  /\ scene' = "active"
  /\ UNCHANGED <<state, gen, live, macOut, sent, screenGen, shownUpTo, broken>>

Next ==
  \/ Connect \/ GateCaptures \/ SessionWrites \/ \E f \in sent : Deliver(f)
  \/ Drop \/ \E g \in live : Closed(g) \/ HostKeyChanged \/ LeaveScreen \/ ComeBack

Spec == Init /\ [][Next]_vars

\* Harm: two connections watch at once and the Mac sees twice the load.
AtMostOneConnection == Cardinality(live) <= 1

\* Harm: the phone keeps the Mac busy while in a pocket.
NothingInBackground == scene = "background" => live = {}

\* Harm: a Mac whose key changed (a different machine) gets connected to.
StoppedStaysOut == state = "stopped" => live = {}

\* Harm: the screen shows output twice or misses some after a reconnect.
ScreenInOrder == ~broken

Safety == AtMostOneConnection /\ NothingInBackground /\ StoppedStaysOut /\ ScreenInOrder

NeverAfterStop == [][state = "stopped" => state' = "stopped"]_vars
=============================================================================
