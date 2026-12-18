--------------------------- MODULE Connection ---------------------------
(* The iOS app's view connection to one paired Mac (docs/plans/kage-ios.md,
   slice 3). One SSH connection carries a channel per watch. Each connection
   has a generation and each watch a number; the gate answers kage1 watch with
   the screen at some output position, then each later output in order, and may
   send a whole new screen at any moment instead of an output (SessionWatch.tla).
   Closing a connection or a channel is a request that takes effect
   later, so frames of an abandoned watch or connection can still arrive. The
   app may connect only while it is on screen and allowed to (the app lock of
   slice 4). Each step is one main-actor step in MacConnectionFeature.
   Connection.cfg has two watches with three frames each. Three watches with two
   frames each were also checked once, on 2026-12-13: 20,048,052 states, no error. *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxGen, MaxWatch, MaxOutput, MaxFrames, Tabs

VARIABLES
  scene,       \* "active" | "background"
  allowed,     \* the app lock lets the app connect
  phase,       \* "idle" | "connecting" | "connected" | "waiting" | "stopped" | "keyStopped"
  gen,         \* generation of the current connection
  live,        \* generations whose SSH connection is still open
  viewed,      \* tab whose terminal is on screen, 0 for none: the list, or a tab that shows its chat (formal/ios-chat)
  watch,       \* current watch, 0 for none
  watches,     \* every watch started: <<gen, watch, tab>>
  macOut,      \* outputs each tab's session has produced so far
  sent,        \* frames on the wire: <<gen, watch, tab, "screen"|"output", position, number in the channel>>
  frames,      \* per watch: frames the gate has sent, 0 before its first screen
  shown,       \* [watch, tab, upTo] of the screen shown; watch 0 for none
  broken,      \* output was shown twice, skipped, or on another tab's screen
  pulse        \* what the app knows about its snapshot in flight, and how long the Mac has been silent

vars == <<scene, allowed, phase, gen, live, viewed, watch, watches, macOut, sent, frames, shown, broken, pulse>>

NoScreen == [watch |-> 0, tab |-> 0, upTo |-> 0]
Stops == {"stopped", "keyStopped"}
\* asking: a snapshot is in flight. quiet: beats in a row without a sign of life, as the app counts them.
\* heard: something arrived since the last beat. silence: beats since the last arrival, or since the ask with
\* the beat that asked; the app doesn't have it, the properties do.
NoPulse == [asking |-> FALSE, quiet |-> 0, heard |-> FALSE, silence |-> 0]
JustAsked == [NoPulse EXCEPT !.asking = TRUE, !.silence = 1]
WithArrival == IF pulse.asking THEN [pulse EXCEPT !.quiet = 0, !.heard = TRUE, !.silence = 0] ELSE pulse
MayConnect == scene = "active" /\ allowed
Started == Cardinality(watches)

Init ==
  /\ scene = "active" /\ allowed = TRUE /\ phase = "idle" /\ gen = 0 /\ live = {}
  /\ viewed = 0 /\ watch = 0 /\ watches = {} /\ macOut = [t \in Tabs |-> 0]
  /\ sent = {} /\ frames = [w \in 1..MaxWatch |-> 0] /\ shown = NoScreen /\ broken = FALSE
  /\ pulse = NoPulse

Connect ==
  /\ MayConnect /\ phase \in {"idle", "waiting"} /\ gen < MaxGen
  /\ live = {}
  /\ phase' = "connecting"
  /\ gen' = gen + 1
  /\ live' = live \cup {gen + 1}
  /\ UNCHANGED <<scene, allowed, viewed, watch, watches, macOut, sent, frames, shown, broken, pulse>>

StartWatch(t) ==
  /\ t # 0 /\ Started < MaxWatch
  /\ watch' = Started + 1
  /\ watches' = watches \cup {<<gen, Started + 1, t>>}

\* A tab whose session isn't running, or the list, is shown without a watch.
Follow(t) == StartWatch(t) \/ (watch' = 0 /\ UNCHANGED watches)

Opened ==
  /\ phase = "connecting" /\ gen \in live
  /\ phase' = "connected"
  /\ Follow(viewed)
  /\ pulse' = JustAsked
  /\ UNCHANGED <<scene, allowed, gen, live, viewed, macOut, sent, frames, shown, broken>>

\* The user opens a tab, switches to another, goes back to the list, or switches a tab between its terminal and its
\* chat. The first snapshot that lists a tab decides which of the two it opens with.
View(t) ==
  /\ t # viewed
  /\ viewed' = t
  /\ shown' = NoScreen
  /\ IF phase = "connected"
     THEN Follow(t)
     ELSE watch' = 0 /\ UNCHANGED watches
  /\ UNCHANGED <<scene, allowed, phase, gen, live, macOut, sent, frames, broken, pulse>>

\* The session ends or its channel fails while the connection lives on; the screen stays.
WatchOver ==
  /\ phase = "connected" /\ watch # 0
  /\ watch' = 0
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, watches, macOut, sent, frames, shown, broken, pulse>>

\* A snapshot says the tab's session runs (again).
WatchAgain ==
  /\ phase = "connected" /\ watch = 0
  /\ StartWatch(viewed)
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, macOut, sent, frames, shown, broken, pulse>>

Answered == {w \in watches : frames[w[2]] > 0 /\ w[1] \in live}

GateSendsScreen(w) ==
  /\ w \in watches /\ w[1] \in live /\ frames[w[2]] < MaxFrames
  /\ frames' = [frames EXCEPT ![w[2]] = @ + 1]
  /\ sent' = sent \cup {<<w[1], w[2], w[3], "screen", macOut[w[3]], frames[w[2]] + 1>>}
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, watch, watches, macOut, shown, broken, pulse>>

\* Every answered watch of the tab gets the output, or a new screen that has it.
SessionWrites(t, redrawn) ==
  LET following == {w \in Answered : w[3] = t} IN
  /\ macOut[t] < MaxOutput /\ redrawn \subseteq following
  /\ \A w \in following : frames[w[2]] < MaxFrames
  /\ macOut' = [macOut EXCEPT ![t] = @ + 1]
  /\ frames' = [n \in 1..MaxWatch |-> frames[n] + (IF \E w \in following : w[2] = n THEN 1 ELSE 0)]
  /\ sent' = sent \cup
       {<<w[1], w[2], t, (IF w \in redrawn THEN "screen" ELSE "output"), macOut[t] + 1, frames[w[2]] + 1>>
          : w \in following}
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, watch, watches, shown, broken, pulse>>

\* One SSH channel delivers its frames in the order they were sent.
Before(a, b) == a[2] = b[2] /\ a[6] < b[6]

Deliver(f) ==
  /\ f \in sent
  /\ \A e \in sent : ~Before(e, f)
  /\ sent' = sent \ {f}
  /\ IF phase # "connected" \/ f[2] # watch
     THEN UNCHANGED <<shown, broken>>
     ELSE IF f[4] = "screen"
          THEN /\ broken' = (broken \/ (shown.watch = f[2] /\ f[5] < shown.upTo))
               /\ shown' = [watch |-> f[2], tab |-> f[3], upTo |-> f[5]]
          ELSE /\ broken' = (broken \/ shown.watch # f[2] \/ f[5] # shown.upTo + 1)
               /\ shown' = [shown EXCEPT !.upTo = f[5]]
  /\ pulse' = (IF phase = "connected" /\ f[1] = gen THEN WithArrival ELSE pulse)
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, watch, watches, macOut, frames>>

\* A piece of a file, or of the snapshot itself, arrives, or what was still on the way for a channel the app has
\* closed, such as the output of a busy tab it left. A reply to LinkHeartbeat is not an arrival.
Arrives ==
  /\ phase = "connected" /\ gen \in live /\ pulse.asking
  /\ pulse' = WithArrival
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, watch, watches, macOut, sent, frames, shown, broken>>

SnapshotAnswered ==
  /\ phase = "connected" /\ gen \in live /\ pulse.asking
  /\ pulse' = NoPulse
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, watch, watches, macOut, sent, frames, shown, broken>>

\* The connection fails; the app asks it to close.
Drop ==
  /\ phase \in {"connecting", "connected"}
  /\ phase' = "waiting" /\ watch' = 0 /\ pulse' = NoPulse
  /\ UNCHANGED <<scene, allowed, gen, live, viewed, watches, macOut, sent, frames, shown, broken>>

QuietBeats == IF pulse.heard THEN 0 ELSE pulse.quiet + 1

\* Every 5 seconds. Off the project list the app asks only every other beat, so a beat may ask nothing.
Beat ==
  /\ phase = "connected"
  /\ IF pulse.asking
     THEN /\ QuietBeats < 2
          /\ pulse' = [pulse EXCEPT !.quiet = QuietBeats, !.heard = FALSE, !.silence = @ + 1]
     ELSE pulse' = JustAsked
  /\ UNCHANGED <<scene, allowed, phase, gen, live, viewed, watch, watches, macOut, sent, frames, shown, broken>>

\* The second beat in a row without an answer and without a sign of life.
GiveUp ==
  /\ phase = "connected" /\ pulse.asking /\ QuietBeats = 2
  /\ phase' = "waiting" /\ watch' = 0 /\ pulse' = NoPulse
  /\ UNCHANGED <<scene, allowed, gen, live, viewed, watches, macOut, sent, frames, shown, broken>>

\* A changed host key or a key the Mac refuses is "stopped". A key this device can't
\* use is "keyStopped": the key may only have lost the Face ID it was given, which
\* goes when the app is locked, even before the app hears that it left the screen.
Refused(stop) ==
  /\ phase = "connecting"
  /\ phase' = stop /\ watch' = 0
  /\ UNCHANGED <<scene, allowed, gen, live, viewed, watches, macOut, sent, frames, shown, broken, pulse>>

\* The user asks to try again, or pairs the same Mac again.
AskAgain ==
  /\ phase \in Stops /\ phase' = "idle"
  /\ UNCHANGED <<scene, allowed, gen, live, viewed, watch, watches, macOut, sent, frames, shown, broken, pulse>>

Closed(g) ==
  /\ g \in live /\ phase \notin {"connecting", "connected"}
  /\ live' = live \ {g}
  /\ UNCHANGED <<scene, allowed, phase, gen, viewed, watch, watches, macOut, sent, frames, shown, broken, pulse>>

Quiet(stays) ==
  phase' = (IF phase \in stays THEN phase ELSE "idle") /\ watch' = 0 /\ pulse' = NoPulse

LeaveScreen ==
  /\ scene = "active" /\ scene' = "background" /\ Quiet(Stops)
  /\ UNCHANGED <<allowed, gen, live, viewed, watches, macOut, sent, frames, shown, broken>>

ComeBack ==
  /\ scene = "background" /\ scene' = "active"
  /\ UNCHANGED <<allowed, phase, gen, live, viewed, watch, watches, macOut, sent, frames, shown, broken, pulse>>

\* The lock takes the Face ID away, so a key that failed with it is tried again with the next one.
Forbid ==
  /\ allowed /\ allowed' = FALSE /\ Quiet({"stopped"})
  /\ UNCHANGED <<scene, gen, live, viewed, watches, macOut, sent, frames, shown, broken>>

Allow ==
  /\ ~allowed /\ allowed' = TRUE
  /\ UNCHANGED <<scene, phase, gen, live, viewed, watch, watches, macOut, sent, frames, shown, broken, pulse>>

Next ==
  \/ Connect \/ Opened \/ \E t \in Tabs \cup {0} : View(t)
  \/ \E w \in watches : GateSendsScreen(w) \/ \E t \in Tabs, redrawn \in SUBSET watches : SessionWrites(t, redrawn)
  \/ \E f \in sent : Deliver(f)
  \/ WatchOver \/ WatchAgain
  \/ Arrives \/ SnapshotAnswered \/ Beat \/ GiveUp
  \/ Drop \/ (\E stop \in Stops : Refused(stop)) \/ AskAgain \/ \E g \in live : Closed(g)
  \/ LeaveScreen \/ ComeBack \/ Forbid \/ Allow

Spec == Init /\ [][Next]_vars /\ WF_vars(\E g \in live : Closed(g))

\* Harm: two connections watch at once and the Mac does the work twice.
AtMostOneConnection == Cardinality(live) <= 1

\* Harm: the phone keeps using the Mac from a pocket or behind the lock.
OnlyWhileAllowed == ~MayConnect => phase \in Stops \cup {"idle"}

\* Harm: a Mac that stays stopped and blames the key, when only its Face ID went with the lock.
KeyBlamedOnlyWithItsFaceID == phase = "keyStopped" => allowed

\* Harm: output shown twice, skipped, or one tab's output on another's screen.
ScreenInOrder == ~broken /\ (shown.watch # 0 => shown.tab = viewed)

\* Harm: a Mac that hangs while its sshd lives is waited for without end.
GivenUpInTime == pulse.silence <= 2

Safety == AtMostOneConnection /\ OnlyWhileAllowed /\ KeyBlamedOnlyWithItsFaceID /\ ScreenInOrder /\ GivenUpInTime

\* Harm: a slow connection is dropped while it works, and a large file starts over and never shows.
GivesUpOnlyInSilence == [][GiveUp => pulse.silence >= 2]_vars

\* Harm: a Mac whose key changed, or that removed this device, is asked again though the user didn't ask.
NeverAfterStop ==
  [][/\ phase = "stopped" => (gen' = gen /\ (phase' = "stopped" \/ AskAgain))
     /\ phase = "keyStopped" => (gen' = gen /\ (phase' = "keyStopped" \/ AskAgain \/ Forbid))]_vars

\* Harm: a connection left open after the app leaves the screen.
ClosesAfterLeaving == (~MayConnect) ~> (live = {} \/ MayConnect)
=============================================================================
