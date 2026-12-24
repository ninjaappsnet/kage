---- MODULE Subagents ----
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS Ids, MaxSessions, MaxStarts, MaxTurns, MaxTrouble, MaxPipe, Guards

None == [is |-> "none"]
CantTell == {None}

VARIABLES
  session,   \* the Claude in the terminal, counted; 0 before the first
  alive,     \* it runs
  main,      \* what it last said about itself: "quiet" is idle or done, "error" that its turn ended in one
  running,   \* its subagents that run
  promptDue, \* it is gone and its shell hasn't said that its prompt is back
  pipe,      \* reports on their way to Kage
  up,        \* Kage runs
  open,      \* the tab is there
  record,    \* Kage's record of the main session: "none", "quiet", "busy" or "error"
  list,      \* the subagents Kage lists, or that it can't tell
  kept,      \* the record the layout on disk holds, as Kage reads it back: "none", "quiet" or "error"
  starts, turns, trouble,
  origin,    \* the session whose report last named this id
  told,      \* what Kage was last told about it, since it last knew that none runs
  endedSeen, \* the newest session Kage was told has ended
  missed,    \* a report got lost and no "quiet" has come since
  silent,    \* a main session died, Kage wasn't told, and no "quiet" of a later one has come since
  quietSeen, \* "quiet" came since the session started, since Kage did and since the way last changed
  late,      \* reports still on the old way: from the watcher of a sleeping tab that has just been woken
  gap,       \* the tab went from its terminal to the watcher or back, and the new way isn't connected yet
  numbers,   \* the sessions whose process number Kage's record has
  hooked     \* Kage's hooks tell it the process numbers

claude == <<session, alive, main, running, promptDue, starts, turns>>
kage == <<record, list, origin, told, endedSeen, quietSeen, numbers>>
way == <<late, gap>>
vars == <<claude, pipe, up, open, kage, kept, trouble, missed, silent, way, hooked>>

On(guard) == guard \in Guards

Report(kind) == [is |-> kind, id |-> None, from |-> session]
About(kind, id) == [is |-> kind, id |-> id, from |-> session]
Child(report) == report.is \in {"subagent works", "subagent clear"}

Init ==
  /\ session = 0 /\ alive = FALSE /\ main = "quiet" /\ running = {} /\ promptDue = FALSE
  /\ pipe = <<>> /\ up = TRUE /\ open = TRUE
  /\ record = "none" /\ list = CantTell /\ kept = "none"
  /\ starts = 0 /\ turns = 0 /\ trouble = 0
  /\ origin = [id \in Ids |-> 0] /\ told = [id \in Ids |-> "nothing"]
  /\ endedSeen = 0 /\ missed = FALSE /\ silent = FALSE /\ quietSeen = FALSE
  /\ late = <<>> /\ gap = FALSE
  /\ numbers = {} /\ hooked \in BOOLEAN

Hearing == up /\ open /\ ~gap

\* zmx keeps no report for a Kage that isn't there, nor for one that isn't connected yet.
Say(reports) ==
  IF Hearing
  THEN /\ Len(pipe) + Len(reports) <= MaxPipe
       /\ pipe' = pipe \o reports
  ELSE UNCHANGED pipe

\* ---- Claude Code and its shell

Start(first) ==
  /\ open /\ ~alive /\ session < MaxSessions
  /\ session' = session + 1 /\ alive' = TRUE /\ main' = first /\ running' = {} /\ promptDue' = FALSE
  /\ Say(<<[is |-> first, id |-> None, from |-> session + 1]>>)
  /\ UNCHANGED <<starts, turns, up, open, kage, kept, trouble, missed, silent, way>>

TurnStarts ==
  /\ alive /\ main # "busy" /\ turns < MaxTurns
  /\ main' = "busy" /\ turns' = turns + 1
  /\ Say(<<Report("busy")>>)
  /\ UNCHANGED <<session, alive, running, promptDue, starts, up, open, kage, kept, trouble, missed, silent, way>>

TurnEnds ==
  /\ alive /\ main = "busy" /\ running = {}
  /\ main' = "quiet"
  /\ Say(<<Report("quiet")>>)
  /\ UNCHANGED <<session, alive, running, promptDue, starts, turns, up, open, kage, kept, trouble, missed, silent, way>>

\* Measured: a turn can end in an error while a subagent is still listed.
TurnFails ==
  /\ alive /\ main = "busy" /\ trouble < MaxTrouble
  /\ main' = "error" /\ trouble' = trouble + 1
  /\ Say(<<Report("error")>>)
  /\ UNCHANGED <<session, alive, running, promptDue, starts, turns, up, open, kage, kept, missed, silent, way>>

SubagentStarts(id) ==
  /\ alive /\ main # "quiet" /\ id \notin running /\ starts < MaxStarts
  /\ running' = running \union {id} /\ starts' = starts + 1
  /\ Say(<<About("subagent works", id)>>)
  /\ UNCHANGED <<session, alive, main, promptDue, turns, up, open, kage, kept, trouble, missed, silent, way>>

SubagentEnds(id) ==
  /\ alive /\ id \in running
  /\ running' = running \ {id}
  /\ Say(<<About("subagent clear", id)>>)
  /\ UNCHANGED <<session, alive, main, promptDue, starts, turns, up, open, kage, kept, trouble, missed, silent, way>>

\* Measured: a nested one ends, "done" comes first, and the one that started it is woken in the same instant.
NestedEndWakes(id, woken) ==
  /\ alive /\ main = "busy" /\ running = {id} /\ woken # id /\ starts < MaxStarts
  /\ running' = {woken} /\ starts' = starts + 1
  /\ Say(<<Report("quiet"), About("subagent clear", id), Report("busy"), About("subagent works", woken)>>)
  /\ UNCHANGED <<session, alive, main, promptDue, turns, up, open, kage, kept, trouble, missed, silent, way>>

\* Measured: Esc cuts the main session's answer off, ends no subagent, and the main session says "working" once more.
Escapes ==
  /\ alive /\ main = "busy" /\ running # {} /\ pipe = <<>>
  /\ Say(<<Report("busy")>>)
  /\ UNCHANGED <<claude, up, open, kage, kept, trouble, missed, silent, way>>

Exits ==
  /\ alive
  /\ alive' = FALSE /\ main' = "quiet" /\ running' = {} /\ promptDue' = TRUE
  /\ Say(<<Report("clear")>>)
  /\ silent' = ~Hearing
  /\ UNCHANGED <<session, starts, turns, up, open, kage, kept, trouble, missed, way>>

IsKilled ==
  /\ alive
  /\ alive' = FALSE /\ main' = "quiet" /\ running' = {} /\ promptDue' = TRUE
  /\ silent' = TRUE
  /\ UNCHANGED <<session, starts, turns, pipe, up, open, kage, kept, trouble, missed, way>>

PromptReturns ==
  /\ ~alive /\ promptDue /\ open
  /\ promptDue' = FALSE
  /\ Say(<<Report("prompt")>>)
  /\ silent' = (silent /\ ~Hearing)
  /\ UNCHANGED <<session, alive, main, running, starts, turns, up, open, kage, kept, trouble, missed, way>>

\* ---- What gets lost on the way

IsLost ==
  /\ up /\ open /\ pipe # <<>> /\ trouble < MaxTrouble
  /\ pipe' = Tail(pipe) /\ trouble' = trouble + 1 /\ missed' = TRUE
  /\ silent' = (silent \/ (Head(pipe).is \in {"clear", "prompt"} /\ Head(pipe).from = session /\ ~alive))
  /\ UNCHANGED <<claude, up, open, kage, kept, way>>

\* A subagent's report arrives after the end of its own session, never after another one has begun.
IsOvertaken ==
  /\ up /\ open /\ Len(pipe) >= 2 /\ trouble < MaxTrouble
  /\ Child(pipe[1]) /\ pipe[2].is \in {"clear", "prompt"} /\ pipe[1].from = pipe[2].from
  /\ pipe' = <<pipe[2], pipe[1]>> \o SubSeq(pipe, 3, Len(pipe))
  /\ trouble' = trouble + 1
  /\ UNCHANGED <<claude, up, open, kage, kept, missed, silent, way>>

\* ---- Kage

ToldNothing == told' = [id \in Ids |-> "nothing"] /\ origin' = [id \in Ids |-> 0]

Forget ==
  /\ record' = "none" /\ numbers' = {} /\ list' = CantTell /\ quietSeen' = FALSE /\ ToldNothing

\* A session's hook comes right before the first it says.
Numbers(report) == IF hooked THEN numbers \union {report.from} ELSE {}

Hears(report) ==
  CASE report.is = "quiet" ->
         /\ record' = "quiet" /\ numbers' = Numbers(report)
         /\ list' = IF On("quietMeansNone") \/ list = CantTell THEN {} ELSE list
         /\ quietSeen' = TRUE /\ ToldNothing
         /\ endedSeen' = IF report.from - 1 > endedSeen THEN report.from - 1 ELSE endedSeen
         /\ missed' = FALSE
    [] report.is \in {"busy", "error"} ->
         /\ record' = report.is /\ numbers' = Numbers(report)
         /\ list' = IF record = "none" /\ ~On("newRecordCantTell") THEN {} ELSE list
         /\ UNCHANGED <<quietSeen, told, endedSeen, origin, missed>>
    [] report.is = "clear" ->
         /\ record' = "none" /\ numbers' = {} /\ quietSeen' = FALSE /\ ToldNothing
         /\ list' = IF On("clearEndsAll") THEN CantTell ELSE list
         /\ endedSeen' = report.from
         /\ UNCHANGED missed
    [] report.is = "prompt" ->
         /\ record' = IF record # "busy" THEN record ELSE IF numbers = {} THEN "none" ELSE "quiet"
         /\ quietSeen' = FALSE /\ ToldNothing
         /\ list' = IF \/ record = "busy" /\ On("promptEndsAll")
                       \/ record = "error" /\ On("promptEndsAllAfterAnError")
                    THEN CantTell ELSE list
         /\ endedSeen' = report.from
         /\ UNCHANGED <<missed, numbers>>
    [] report.is = "subagent works" ->
         /\ list' = IF list = CantTell
                    THEN IF On("onlyWhenKnown") THEN CantTell ELSE {report.id}
                    ELSE IF record \in {"busy", "error"} \/ ~On("onlyWhileItWorks") THEN list \union {report.id} ELSE list
         /\ origin' = [origin EXCEPT ![report.id] = report.from]
         /\ told' = [told EXCEPT ![report.id] = "works"]
         /\ UNCHANGED <<record, quietSeen, endedSeen, missed, numbers>>
    [] report.is = "subagent clear" ->
         /\ list' = IF list # CantTell /\ On("clearEndsOne") THEN list \ {report.id} ELSE list
         /\ told' = [told EXCEPT ![report.id] = "nothing"]
         /\ origin' = [origin EXCEPT ![report.id] = 0]
         /\ UNCHANGED <<record, quietSeen, endedSeen, missed, numbers>>

Reads ==
  /\ up /\ open /\ pipe # <<>>
  /\ pipe' = Tail(pipe)
  /\ Hears(Head(pipe))
  /\ silent' = (silent /\ ~(alive /\ Head(pipe).is = "quiet" /\ Head(pipe).from = session))
  /\ UNCHANGED <<claude, up, open, kept, trouble, way>>

\* The tab falls asleep: its terminal is gone with all it hadn't handed on, and the watcher connects.
FallsAsleep ==
  /\ up /\ open /\ trouble < MaxTrouble
  /\ trouble' = trouble + 1 /\ gap' = TRUE /\ pipe' = <<>> /\ late' = <<>>
  /\ list' = IF On("changeCantTell") THEN CantTell ELSE list
  /\ quietSeen' = FALSE
  /\ silent' = (silent \/ ~alive)
  /\ UNCHANGED <<claude, up, open, kept, missed, record, origin, told, endedSeen, numbers>>

\* It is woken: what the watcher had read still arrives, in its own order, beside what the terminal says.
IsWoken ==
  /\ up /\ open /\ trouble < MaxTrouble
  /\ trouble' = trouble + 1 /\ gap' = TRUE /\ pipe' = <<>> /\ late' = pipe
  /\ list' = IF On("changeCantTell") THEN CantTell ELSE list
  /\ quietSeen' = FALSE
  /\ silent' = (silent \/ ~alive)
  /\ UNCHANGED <<claude, up, open, kept, missed, record, origin, told, endedSeen, numbers>>

Connects ==
  /\ gap /\ gap' = FALSE
  /\ UNCHANGED <<claude, pipe, up, open, kage, kept, trouble, missed, silent, late>>

ReadsLate ==
  /\ up /\ open /\ late # <<>>
  /\ late' = Tail(late)
  /\ LET report == Head(late) IN
     IF On("lateCantTell") /\ report.is # "prompt"
     THEN /\ record' = CASE report.is \in {"quiet", "busy", "error"} -> report.is
                         [] report.is = "clear" -> "none"
                         [] OTHER -> record
          /\ numbers' = CASE report.is \in {"quiet", "busy", "error"} -> Numbers(report)
                          [] report.is = "clear" -> {}
                          [] OTHER -> numbers
          /\ list' = CantTell /\ quietSeen' = FALSE /\ ToldNothing
          /\ UNCHANGED <<endedSeen, missed>>
     ELSE Hears(report)
  /\ UNCHANGED <<claude, pipe, up, open, kept, trouble, silent, gap>>

\* Kage looks every two seconds whether each process still runs. The number of another session can stay in the record.
\* What the gone one said before its end has been read by then.
SeesItGone(gone) ==
  /\ up /\ open /\ gone \in numbers /\ (gone # session \/ ~alive)
  /\ \A i \in 1..Len(pipe) : pipe[i].from # gone
  /\ \A i \in 1..Len(late) : late[i].from # gone
  /\ numbers' = numbers \ {gone}
  /\ record' = IF numbers = {gone} THEN "none" ELSE record
  /\ quietSeen' = FALSE
  /\ IF numbers = {gone} THEN ToldNothing ELSE UNCHANGED <<told, origin>>
  /\ list' = IF On(IF numbers = {gone} THEN "goneEndsAll" ELSE "goneBesideAnotherEndsAll") THEN CantTell ELSE list
  /\ endedSeen' = IF gone > endedSeen THEN gone ELSE endedSeen
  /\ silent' = (silent /\ ~alive /\ gone # session)
  /\ UNCHANGED <<claude, pipe, up, open, kept, trouble, missed, way>>

TabCloses ==
  /\ up /\ open
  /\ open' = FALSE /\ pipe' = <<>> /\ alive' = FALSE /\ main' = "quiet" /\ running' = {} /\ promptDue' = FALSE
  /\ record' = "none" /\ numbers' = {} /\ quietSeen' = FALSE /\ ToldNothing
  /\ list' = IF On("closingEndsAll") THEN CantTell ELSE list
  /\ endedSeen' = session /\ silent' = FALSE /\ late' = <<>> /\ gap' = FALSE
  /\ UNCHANGED <<session, starts, turns, up, kept, trouble, missed>>

KageQuits ==
  /\ up /\ trouble < MaxTrouble
  /\ up' = FALSE /\ trouble' = trouble + 1 /\ pipe' = <<>>
  /\ kept' = (IF record = "busy" THEN "quiet" ELSE record) /\ late' = <<>> /\ gap' = FALSE
  /\ Forget
  /\ UNCHANGED <<claude, open, missed, silent, endedSeen>>

KageStarts ==
  /\ ~up
  /\ up' = TRUE
  /\ record' = IF open THEN kept ELSE "none"
  /\ numbers' = IF hooked /\ open /\ kept # "none" /\ alive THEN {session} ELSE {}
  /\ list' = IF kept # "none" /\ open /\ ~On("restoredCantTell") THEN {} ELSE CantTell
  /\ UNCHANGED <<claude, pipe, open, kept, trouble, missed, silent, origin, told, endedSeen, quietSeen, way>>

Next ==
  \/ \E first \in {"quiet", "busy"} : Start(first)
  \/ TurnStarts \/ TurnEnds \/ TurnFails
  \/ \E id \in Ids : SubagentStarts(id) \/ SubagentEnds(id)
  \/ \E id, woken \in Ids : NestedEndWakes(id, woken)
  \/ Escapes \/ Exits \/ IsKilled \/ PromptReturns
  \/ IsLost \/ IsOvertaken
  \/ (\E gone \in numbers : SeesItGone(gone))
  \/ Reads \/ ReadsLate \/ FallsAsleep \/ IsWoken \/ Connects \/ TabCloses \/ KageQuits \/ KageStarts

Spec == Init /\ [][Next /\ UNCHANGED hooked]_vars

\* ---- What has to hold

Listed == IF list = CantTell THEN {} ELSE list

OnlyWhatWasLastSaidToWork == \A id \in Listed : told[id] = "works"

NoneOfAnEndedSession == \A id \in Listed : origin[id] > endedSeen

\* With everything read, a number is the number, and none means none.
ANumberIsRight ==
  (up /\ open /\ pipe = <<>> /\ late = <<>> /\ ~missed /\ ~silent /\ list # CantTell) => list = running

NothingIsListedForAClosedTab == ~open => list = CantTell

ItTellsOnceItCan == (up /\ open /\ quietSeen) => list # CantTell

Symmetric == Permutations(Ids)
====
