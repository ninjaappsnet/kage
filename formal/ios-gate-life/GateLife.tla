---- MODULE GateLife ----
(* When a gate that waits for a phone leaves because nothing arrives any more.
   Made before the code: contract ios-gate-life, R4.
   One SSH connection of one phone, with several gates. The Mac's TCP timer of that
   connection changes when anything arrives from the phone's side, also a bare
   acknowledgement. While something the Mac sent stays unacknowledged it also changes with
   nothing arriving (both measured, undocumented; that macOS sends again at those moments is
   a guess). Here that is a step that may happen at any time while ack holds: it can keep a
   gate waiting, and three in a row can arm one, which then leaves only after a whole limit
   of silence. A gate looks at the timer every Look ticks while it
   waits with nothing to read. It trusts the timer after it changed at three looks in a
   row, and never again after it read input while the timer stood still. It leaves when
   the timer stood still for Limit ticks of the Mac's awake time.
   A tick is a fraction of a minute; the real numbers are 15 s and 180 s, twelve looks.
   Here a tick is one look and the limit three of them. Within a tick everything happens in
   any order, so a packet falls before, between and after the looks of the two gates.
   The phone:
     phone      "living": something arrives at least once in the limit; "frozen": the
                app sends nothing, its system still acknowledges; "vanished"; "closed"
     gap        ticks since anything arrived, up to Limit; only the properties read it
     ack        the Mac sent something that nobody has acknowledged; macOS sends it again
                until somebody does, or gives the connection up
   The Mac:
     timer      "true": it changes with every arrival. "rare": a macOS where it changes
                at two looks in a row at most. "stopped": it doesn't change any more.
                "unreadable"
     ended      sshd closed the gates' input: the app closed, or macOS gave up sending
     slept, prints  bounds: how often the Mac slept and a session printed
   Each gate:
     mode       "waiting", "working" (types, saves, hands over an answer), "blocked" in
                a write nobody takes, "left"
     fresh      the timer changed since the gate's last look
     since      ticks since its last look
     streak     looks in a row at which the timer had changed, until it is armed; 0 again
                for a gate that trusts the timer no more
     still      ticks since the look that saw the last change, once it is armed
     pipe       input sshd handed on and the gate hasn't read
     read       input it read since its last look
     fooled     it read input while the timer stood still
   A gate that left keeps nothing.
   Ghosts: run (looks in a row with a change, for "rare"), goneFor (ticks since the phone
   vanished, while everything sent was acknowledged), due (an armed gate that did nothing
   but wait since then), harm.
   Assumed: macOS gives up a connection on which something stays unacknowledged. How long
   that takes over a real network isn't measured, so only "in the end" is claimed of it.
   Left out: a timer that stops changing in the middle of a connection of which only beats
   arrive. Nothing tells that apart from a phone that vanished. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Gates, Look, Limit, MaxPrints, MaxSleeps, Guards

VARIABLES phone, gap, ack, timer, ended, slept, prints,
          mode, fresh, since, streak, still, pipe, read, fooled,
          run, goneFor, due, harm

far == <<phone, gap, ack>>
mac == <<timer, ended, slept, prints>>
gate == <<mode, fresh, since, streak, still, pipe, read, fooled>>
ghosts == <<run, goneFor, due, harm>>
vars == <<far, mac, gate, ghosts>>

Has(guard) == guard \in Guards
ArmedAt == IF Has("threeInARow") THEN 3 ELSE 1
Armed(g) == streak[g] = ArmedAt
Needed == IF Has("wholeLimit") THEN Limit ELSE Look
Longest == Limit + Look
Up(n, most) == IF n < most THEN n + 1 ELSE most
Harms == {"living", "input", "working", "unread", "others", "unknown"}

TypeOK ==
  /\ phone \in {"living", "frozen", "vanished", "closed"} /\ gap \in 0..Limit /\ ack \in BOOLEAN
  /\ timer \in {"true", "rare", "stopped", "unreadable"} /\ ended \in BOOLEAN
  /\ slept \in 0..MaxSleeps /\ prints \in 0..MaxPrints
  /\ mode \in [Gates -> {"waiting", "working", "blocked", "left"}]
  /\ fresh \in [Gates -> BOOLEAN] /\ since \in [Gates -> 0..Look] /\ streak \in [Gates -> 0..3]
  /\ still \in [Gates -> 0..Limit] /\ pipe \in [Gates -> BOOLEAN] /\ read \in [Gates -> BOOLEAN]
  /\ fooled \in [Gates -> BOOLEAN] /\ run \in [Gates -> 0..3] /\ goneFor \in 0..(Longest + 1)
  /\ due \in [Gates -> BOOLEAN] /\ harm \subseteq Harms

Init ==
  /\ phone = "living" /\ gap = 0 /\ ack = FALSE
  /\ timer \in {"true", "rare"} /\ ended = FALSE /\ slept = 0 /\ prints = 0
  /\ mode = [g \in Gates |-> "waiting"] /\ fresh = [g \in Gates |-> FALSE]
  /\ since = [g \in Gates |-> 0] /\ streak = [g \in Gates |-> 0] /\ still = [g \in Gates |-> 0]
  /\ pipe = [g \in Gates |-> FALSE] /\ read = [g \in Gates |-> FALSE] /\ fooled = [g \in Gates |-> FALSE]
  /\ run = [g \in Gates |-> 0] /\ goneFor = 0 /\ due = [g \in Gates |-> FALSE] /\ harm = {}

\* What a gate that left had is gone.
Kept(g, field, none) == [field EXCEPT ![g] = none]
Goes(g) ==
  /\ mode' = Kept(g, mode, "left") /\ fresh' = Kept(g, fresh, FALSE) /\ since' = Kept(g, since, 0)
  /\ streak' = Kept(g, streak, 0) /\ still' = Kept(g, still, 0) /\ pipe' = Kept(g, pipe, FALSE)
  /\ read' = Kept(g, read, FALSE) /\ fooled' = Kept(g, fooled, FALSE)
  /\ run' = Kept(g, run, 0) /\ due' = Kept(g, due, FALSE)

\* Something arrived at the Mac's end of the connection.
TimerMoves ==
  CASE timer = "true" -> fresh' = [g \in Gates |-> mode[g] # "left"]
    [] timer = "rare" -> \/ UNCHANGED fresh
                         \/ (\A g \in Gates : run[g] < 2) /\ fresh' = [g \in Gates |-> mode[g] # "left"]
    [] OTHER -> UNCHANGED fresh

\* A beat, which sshd answers itself, or input for one gate.
Arrives(to) ==
  /\ phone = "living" /\ ~ended
  /\ gap' = 0 /\ TimerMoves
  /\ pipe' = [g \in Gates |-> pipe[g] \/ (g \in to /\ mode[g] # "left")]
  /\ UNCHANGED <<phone, ack, mac, mode, since, streak, still, read, fooled, ghosts>>

Acknowledges ==
  /\ ack /\ phone \in {"living", "frozen"} /\ ~ended
  /\ ack' = FALSE /\ gap' = 0 /\ TimerMoves
  /\ UNCHANGED <<phone, mac, mode, since, streak, still, pipe, read, fooled, ghosts>>

\* What nobody acknowledged is sent again. Nothing arrives, and still the timer moves.
SendsAgain ==
  /\ ack /\ phone # "closed" /\ ~ended
  /\ TimerMoves
  /\ UNCHANGED <<far, mac, mode, since, streak, still, pipe, read, fooled, ghosts>>

Vanishes ==
  /\ phone = "living" /\ phone' = "vanished"
  /\ due' = [g \in Gates |-> mode[g] = "waiting" /\ Armed(g) /\ ~pipe[g] /\ ~read[g] /\ ~fooled[g] /\ timer = "true"]
  /\ UNCHANGED <<gap, ack, mac, gate, run, goneFor, harm>>

Freezes == phone = "living" /\ phone' = "frozen" /\ UNCHANGED <<gap, ack, mac, gate, ghosts>>

Closes ==
  /\ phone \in {"living", "frozen"} /\ phone' = "closed" /\ ended' = TRUE
  /\ UNCHANGED <<gap, ack, timer, slept, prints, gate, ghosts>>

\* macOS sends again only for so long. Then the connection ends, and every gate on it.
MacGivesUp ==
  /\ phone = "vanished" /\ ack /\ ~ended
  /\ ended' = TRUE
  /\ UNCHANGED <<far, timer, slept, prints, gate, ghosts>>

TimerChangesItsWays ==
  /\ timer = "true" /\ timer' \in {"stopped", "unreadable"}
  /\ due' = [g \in Gates |-> FALSE]
  /\ UNCHANGED <<far, ended, slept, prints, gate, run, goneFor, harm>>

Reads(g) ==
  /\ mode[g] = "waiting" /\ pipe[g]
  /\ pipe' = [pipe EXCEPT ![g] = FALSE] /\ read' = [read EXCEPT ![g] = TRUE]
  /\ mode' = [mode EXCEPT ![g] = "working"]
  /\ UNCHANGED <<far, mac, fresh, since, streak, still, fooled, ghosts>>

\* The count needs no rule for work: it begins with input, which either moved the timer, so the
\* next look counts anew, or ends the trust (NeverAfterInputWhileStill).
WorkDone(g) ==
  /\ mode[g] = "working"
  /\ mode' = [mode EXCEPT ![g] = "waiting"] /\ ack' = (phone # "closed")
  /\ UNCHANGED <<phone, gap, mac, fresh, since, streak, still, pipe, read, fooled, ghosts>>

\* A session prints, or a chat grows. When the phone is gone the pipe to sshd fills and the gate hangs in its write.
Prints(g) ==
  /\ mode[g] = "waiting" /\ prints < MaxPrints /\ prints' = prints + 1
  /\ ack' = (phone # "closed")
  /\ IF phone = "vanished"
     THEN mode' = [mode EXCEPT ![g] = "blocked"] /\ due' = [due EXCEPT ![g] = FALSE]
     ELSE UNCHANGED <<mode, due>>
  /\ UNCHANGED <<phone, gap, timer, ended, slept, fresh, since, streak, still, pipe, read, fooled, run, goneFor, harm>>

SeesTheEnd(g) ==
  /\ ended /\ (mode[g] = "blocked" \/ (mode[g] = "waiting" /\ ~pipe[g]))
  /\ Goes(g)
  /\ UNCHANGED <<far, mac, goneFor, harm>>

MayLook(g) ==
  /\ since[g] = Look
  /\ mode[g] = "waiting" \/ (~Has("onlyIdle") /\ mode[g] = "working")
  /\ ~Has("inputFirst") \/ ~pipe[g]

HarmOfLeaving(g) ==
     (IF gap < Limit /\ timer \in {"true", "rare"} THEN {"living"} ELSE {})
  \cup (IF fooled[g] \/ (read[g] /\ ~fresh[g]) THEN {"input"} ELSE {})
  \cup (IF mode[g] = "working" THEN {"working"} ELSE {})
  \cup (IF pipe[g] THEN {"unread"} ELSE {})
  \cup (IF timer = "unreadable" THEN {"unknown"} ELSE {})
  \cup (IF Has("onlyItself") THEN {} ELSE {"others"})

Leaves(g) ==
  /\ Goes(g)
  /\ ack' = (phone # "closed")
  /\ ended' = (ended \/ ~Has("onlyItself"))
  /\ harm' = harm \cup HarmOfLeaving(g)
  /\ UNCHANGED <<phone, gap, timer, slept, prints, goneFor>>

Looked(g) == since' = [since EXCEPT ![g] = 0] /\ read' = [read EXCEPT ![g] = FALSE]

CantTell(g) ==
  /\ Looked(g)
  /\ fresh' = [fresh EXCEPT ![g] = FALSE] /\ streak' = [streak EXCEPT ![g] = 0] /\ still' = [still EXCEPT ![g] = 0]
  /\ run' = [run EXCEPT ![g] = 0]
  /\ UNCHANGED <<far, mac, mode, pipe, fooled, goneFor, due, harm>>

Trusts(g) == ~Has("neverAfterInput") \/ ~fooled[g]

SeesAChange(g) ==
  /\ Looked(g)
  /\ fresh' = [fresh EXCEPT ![g] = FALSE] /\ still' = [still EXCEPT ![g] = 0]
  /\ streak' = [streak EXCEPT ![g] = IF Trusts(g) THEN Up(@, ArmedAt) ELSE 0]
  /\ run' = [run EXCEPT ![g] = IF timer = "rare" THEN Up(@, 3) ELSE 0]
  /\ UNCHANGED <<far, mac, mode, pipe, fooled, goneFor, due, harm>>

SeesNoChange(g) ==
  LET isFooled == fooled[g] \/ read[g]
      trusts == ~Has("neverAfterInput") \/ ~isFooled
      staysArmed == Armed(g) /\ Has("staysArmed") /\ trusts
  IN IF Armed(g) /\ trusts /\ still[g] >= Needed
     THEN Leaves(g)
     ELSE /\ Looked(g)
          /\ fooled' = [fooled EXCEPT ![g] = isFooled] /\ due' = [due EXCEPT ![g] = @ /\ ~isFooled]
          /\ streak' = [streak EXCEPT ![g] = IF staysArmed THEN @ ELSE 0]
          /\ still' = [still EXCEPT ![g] = IF staysArmed THEN @ ELSE 0]
          /\ run' = [run EXCEPT ![g] = 0]
          /\ UNCHANGED <<far, mac, mode, fresh, pipe, goneFor, harm>>

Looks(g) ==
  /\ MayLook(g) /\ ~ended
  /\ IF timer = "unreadable" /\ Has("knows") THEN CantTell(g)
     ELSE IF fresh[g] THEN SeesAChange(g) ELSE SeesNoChange(g)

IsAsked(g) == mode[g] = "waiting" /\ (pipe[g] \/ ended \/ since[g] = Look)

Tick ==
  /\ \A g \in Gates : ~IsAsked(g)
  /\ phone = "living" => gap + 1 < Limit
  /\ gap' = Up(gap, Limit)
  /\ since' = [g \in Gates |-> IF mode[g] = "left" THEN since[g] ELSE Up(since[g], Look)]
  /\ still' = [g \in Gates |-> IF Armed(g) THEN Up(still[g], Limit) ELSE 0]
  /\ goneFor' = (IF ~ack /\ \E g \in Gates : due[g] THEN Up(goneFor, Longest + 1) ELSE 0)
  /\ UNCHANGED <<phone, ack, mac, mode, fresh, streak, pipe, read, fooled, run, due, harm>>

\* Nothing arrives while the Mac sleeps, and no gate looks. The clock a gate reads stands still too.
Sleeps ==
  /\ slept < MaxSleeps /\ slept' = slept + 1
  /\ still' = (IF Has("awakeTime") THEN still ELSE [g \in Gates |-> IF Armed(g) THEN Limit ELSE 0])
  /\ UNCHANGED <<far, timer, ended, prints, mode, fresh, since, streak, pipe, read, fooled, ghosts>>

GateSteps(g) == Reads(g) \/ WorkDone(g) \/ SeesTheEnd(g) \/ Looks(g)

Next ==
  \/ \E to \in {{}} \cup {{g} : g \in Gates} : Arrives(to)
  \/ Acknowledges \/ SendsAgain \/ Vanishes \/ Freezes \/ Closes \/ MacGivesUp \/ TimerChangesItsWays
  \/ \E g \in Gates : GateSteps(g) \/ Prints(g)
  \/ Tick \/ Sleeps

Spec ==
  Init /\ [][Next]_vars /\ WF_vars(Tick) /\ WF_vars(Acknowledges) /\ WF_vars(MacGivesUp)
  /\ \A g \in Gates : WF_vars(GateSteps(g))

\* Harm: a slow or briefly silent phone loses its live screen, its chat or its typing.
LeavesOnlyInSilence == "living" \notin harm
\* Harm: a macOS where the timer means something else cuts a phone that is typing.
NeverAfterInputWhileStill == "input" \notin harm
\* Harm: a message half typed, a photo half saved.
NeverWhileWorking == "working" \notin harm
\* Harm: what the phone sent last is lost.
NothingUnread == "unread" \notin harm
\* Harm: a gate goes because the Mac couldn't read the timer.
UnknownStays == "unknown" \notin harm
\* Harm: one gate's end cuts off another one on the same connection.
OnlyItself == "others" \notin harm
\* Harm: a gate and its sshd stay for hours. The first gate of a phone that vanished leaves within the limit
\* and a look, unless something was on the way to the phone. From then on something is.
FirstLeavesInTime == ~ack => \A g \in Gates : due[g] => goneFor <= Longest

Trusting(g) == Armed(g) /\ ~fooled[g] /\ ~read[g] /\ ~pipe[g] /\ timer = "true" /\ mode[g] = "waiting"

\* The same for every gate that trusts the timer, by the timer or with the connection, and also for a phone
\* whose system still acknowledges.
AllLeave ==
  \A g \in Gates :
    (phone \in {"vanished", "frozen"} /\ Trusting(g)) ~> (mode[g] = "left" \/ timer # "true")

\* Once something stays unacknowledged, every gate goes with the connection, also one that never trusted the timer.
AllGoWithTheConnection == (phone = "vanished" /\ ack) ~> (\A g \in Gates : mode[g] = "left")
====
