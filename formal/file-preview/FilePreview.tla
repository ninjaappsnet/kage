---------------------------- MODULE FilePreview ----------------------------
EXTENDS Naturals

CONSTANTS Worktrees, Files, None, MaxEvents

VARIABLES
  current,    \* the worktree on screen
  pane,       \* FilePreview per worktree: url, content, the viewer's load generation
  rest,       \* FilePreview.rest: the file the selection rests on and its timer, per worktree
  timers,     \* started timers; a cancelled one may already have woken
  reads,      \* reads on their way, each with the generation it was started under
  nextTimer,
  selection,  \* ghost: counts every change of what the user wants in a worktree
  wanted,     \* ghost: the file clicked or rested on last, None once closed
  events

vars == <<current, pane, rest, timers, reads, nextTimer, selection, wanted, events>>

Loading == "loading"
Failed == "failed"
Content == Files \cup {Loading, Failed, None}

Init ==
  /\ current \in Worktrees
  /\ pane = [w \in Worktrees |-> [file |-> None, content |-> None, generation |-> 0]]
  /\ rest = [w \in Worktrees |-> [file |-> None, timer |-> 0]]
  /\ timers = {}
  /\ reads = {}
  /\ nextTimer = 1
  /\ selection = [w \in Worktrees |-> 0]
  /\ wanted = [w \in Worktrees |-> None]
  /\ events = 0

NoRest == [file |-> None, timer |-> 0]

\* FilePreview.show: the same file again keeps what is on screen unless its read failed.
Show(w, f) ==
  IF pane[w].file = f /\ pane[w].content # Failed
    THEN UNCHANGED <<pane, reads>>
    ELSE /\ pane' = [pane EXCEPT ![w] =
              [file |-> f, content |-> Loading, generation |-> pane[w].generation + 1]]
         /\ reads' = reads \cup {[worktree |-> w, file |-> f, generation |-> pane[w].generation + 1]}

UserEvent == events < MaxEvents /\ events' = events + 1

\* FilePreview.show from a click: at once, whatever the keys were resting on.
Click(f) ==
  /\ UserEvent
  /\ Show(current, f)
  /\ rest' = [rest EXCEPT ![current] = NoRest]
  /\ selection' = [selection EXCEPT ![current] = @ + 1]
  /\ wanted' = [wanted EXCEPT ![current] = f]
  /\ UNCHANGED <<current, timers, nextTimer>>

\* FilePreview.reach: a key moved the selection onto a file.
ReachFile(f) ==
  /\ UserEvent
  /\ rest' = [rest EXCEPT ![current] = [file |-> f, timer |-> nextTimer]]
  /\ timers' = timers \cup
       {[id |-> nextTimer, worktree |-> current, file |-> f, selection |-> selection[current] + 1]}
  /\ nextTimer' = nextTimer + 1
  /\ selection' = [selection EXCEPT ![current] = @ + 1]
  /\ UNCHANGED <<current, pane, reads, wanted>>

\* FilePreview.stopResting: a key moved the selection onto a folder.
ReachFolder ==
  /\ UserEvent
  /\ rest' = [rest EXCEPT ![current] = NoRest]
  /\ selection' = [selection EXCEPT ![current] = @ + 1]
  /\ UNCHANGED <<current, pane, timers, reads, nextTimer, wanted>>

\* FilePreview.close: the button, Esc, or the file opening in a tab.
Close ==
  /\ UserEvent
  /\ pane' = [pane EXCEPT ![current] =
       [file |-> None, content |-> None, generation |-> pane[current].generation + 1]]
  /\ rest' = [rest EXCEPT ![current] = NoRest]
  /\ selection' = [selection EXCEPT ![current] = @ + 1]
  /\ wanted' = [wanted EXCEPT ![current] = None]
  /\ UNCHANGED <<current, timers, reads, nextTimer>>

\* The explorer of the worktree left goes away: FilePreview.stopResting.
SwitchWorktree(w) ==
  /\ UserEvent
  /\ w # current
  /\ current' = w
  /\ rest' = [rest EXCEPT ![current] = NoRest]
  /\ selection' = [selection EXCEPT ![current] = @ + 1]
  /\ UNCHANGED <<pane, timers, reads, nextTimer, wanted>>

\* A timer's 150 ms are over and its task runs on the main actor. Cancelling
\* cannot take back a timer that already woke, so every started timer may run.
TimerRuns(t) ==
  /\ t \in timers
  /\ timers' = timers \ {t}
  /\ IF rest[t.worktree].timer = t.id
       THEN /\ Show(t.worktree, t.file)
            /\ rest' = [rest EXCEPT ![t.worktree] = NoRest]
       ELSE UNCHANGED <<pane, reads, rest>>
  /\ wanted' = IF t.selection = selection[t.worktree]
                 THEN [wanted EXCEPT ![t.worktree] = t.file]
                 ELSE wanted
  /\ UNCHANGED <<current, nextTimer, selection, events>>

\* A read ends, in any order, with the file or with a reason.
ReadEnds(r, outcome) ==
  /\ r \in reads
  /\ reads' = reads \ {r}
  /\ IF r.generation = pane[r.worktree].generation
       THEN pane' = [pane EXCEPT ![r.worktree].content = outcome]
       ELSE UNCHANGED pane
  /\ UNCHANGED <<current, rest, timers, nextTimer, selection, wanted, events>>

AnyReadEnds == \E r \in reads : ReadEnds(r, r.file) \/ ReadEnds(r, Failed)
AnyTimerRuns == \E t \in timers : TimerRuns(t)

Next ==
  \/ \E f \in Files : Click(f) \/ ReachFile(f)
  \/ ReachFolder
  \/ Close
  \/ \E w \in Worktrees : SwitchWorktree(w)
  \/ AnyTimerRuns
  \/ AnyReadEnds

Spec == Init /\ [][Next]_vars /\ WF_vars(AnyReadEnds) /\ WF_vars(AnyTimerRuns)

-----------------------------------------------------------------------------

\* The pane shows the file clicked or rested on last, or nothing once closed.
ShowsTheWantedFile == \A w \in Worktrees : pane[w].file = wanted[w]

\* What is rendered belongs to the file the pane names: no late answer.
NoLateAnswer ==
  \A w \in Worktrees :
    IF pane[w].file = None
      THEN pane[w].content = None
      ELSE pane[w].content \in {pane[w].file, Loading, Failed}

Safety == ShowsTheWantedFile /\ NoLateAnswer

\* The spinner ends: with the file, a reason, another file, or the pane closed.
LoadingEnds ==
  \A w \in Worktrees : (pane[w].content = Loading) ~> (pane[w].content # Loading)

\* Resting on a file shows it, unless the user moves on.
RestEnds == \A w \in Worktrees : (rest[w].file # None) ~> (rest[w].file = None)
=============================================================================
