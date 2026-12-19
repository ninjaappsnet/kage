---- MODULE AddRepository ----
(* This Mac asks a remote host's Kage to add a folder, clone a repository or
   add its home folder (kage host repo add|clone|home --op <id>). The request
   returns at once; the host reports each operation in its snapshot.
   One target folder, operations aimed at it. Names map to code:
     vState      RemoteKageFeature.State.repositoryOperations (persisted here)
     hOps        HostRepositoryJournal (persisted on the host, pruned after 24 h)
     Deliver     HostRepositoryRuntime.respond + HostRepositoryJournal.receive
                 (one main-actor step; the entry is journaled before the reply,
                 which carries it, and is on disk before its job starts; a
                 refusal is an answer with phase "refused")
     Finish      HostRepositoryOperationsFeature clone effect + cloneFinished
                 (clone into a temp folder, rename; an add or home skips it)
     Register    HostRepositoryRegistration.register + registered (a failure
                 leaves the saved roots as they were; its read is counted in
                 RepositoryLoads, so no read beside it drops the new project,
                 see formal/worktree-refresh)
     Answer      RemoteKageRepositoryOperations.answered
     Poll        RemoteKageRepositoryOperations.applySnapshot, a snapshot fetched
                 after the answer it settles *)
EXTENDS Naturals, FiniteSets

CONSTANTS Ops, Invalid, HomeOps, MaxLoss, MaxRestarts

VARIABLES
  vState,     \* this Mac: what it shows per operation
  inflight,   \* requests on their way to the host
  resp,       \* answers on their way back: [op, kind]
  hOps,       \* host journal: none | running | registering | done | failed
  expired,    \* the operation is older than the journal's retention
  hRuns,      \* times the host started each operation (ghost)
  completed,  \* the host finished this operation's job (ghost, survives pruning)
  registered, \* the target is a project on the host
  losses, hRestarts, vRestarts

vars == <<vState, inflight, resp, hOps, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>
host == <<hOps, hRuns, completed, registered>>

Init ==
  /\ vState = [o \in Ops |-> "idle"]
  /\ inflight = {} /\ resp = {}
  /\ hOps = [o \in Ops |-> "none"]
  /\ expired = [o \in Ops |-> FALSE]
  /\ hRuns = [o \in Ops |-> 0]
  /\ completed = [o \in Ops |-> FALSE]
  /\ registered = FALSE
  /\ losses = 0 /\ hRestarts = 0 /\ vRestarts = 0

Send(o) ==
  /\ vState[o] = "idle"
  /\ vState' = [vState EXCEPT ![o] = "sending"]
  /\ inflight' = inflight \cup {o}
  /\ UNCHANGED <<resp, hOps, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>

Busy == \E p \in Ops : hOps[p] \in {"running", "registering"}

\* The reply carries the entry's phase as journaled in this step.
Ack(o, ph) == [op |-> o, kind |-> "ack", ph |-> ph]

\* One main-actor step on the host.
Deliver(o) ==
  /\ o \in inflight
  /\ inflight' = inflight \ {o}
  /\ CASE o \in Invalid ->
            \* Refused before anything is written; every copy is refused alike.
            /\ resp' = resp \cup {[op |-> o, kind |-> "refused", ph |-> "none"]}
            /\ UNCHANGED host
       [] hOps[o] # "none" ->
            /\ resp' = resp \cup {Ack(o, hOps[o])}
            /\ UNCHANGED host
       [] expired[o] ->
            /\ resp' = resp \cup {[op |-> o, kind |-> "expired", ph |-> "none"]}
            /\ UNCHANGED host
       [] Busy ->
            /\ resp' = resp \cup {Ack(o, "failed")}
            /\ hOps' = [hOps EXCEPT ![o] = "failed"]
            /\ UNCHANGED <<hRuns, completed, registered>>
       [] registered ->
            \* Home is done; adding or cloning a folder already there is refused.
            LET ph == IF o \in HomeOps THEN "done" ELSE "failed" IN
            /\ resp' = resp \cup {Ack(o, ph)}
            /\ hOps' = [hOps EXCEPT ![o] = ph]
            /\ UNCHANGED <<hRuns, completed, registered>>
       [] OTHER ->
            \* Starts, unless the disk says no (no folder to add, the clone's
            \* folder exists already, no parent folder).
            \/ /\ resp' = resp \cup {Ack(o, "running")}
               /\ hOps' = [hOps EXCEPT ![o] = "running"]
               /\ hRuns' = [hRuns EXCEPT ![o] = @ + 1]
               /\ UNCHANGED <<completed, registered>>
            \/ /\ resp' = resp \cup {Ack(o, "failed")}
               /\ hOps' = [hOps EXCEPT ![o] = "failed"]
               /\ UNCHANGED <<hRuns, completed, registered>>
  /\ UNCHANGED <<vState, expired, losses, hRestarts, vRestarts>>

\* The clone (into a temp folder) ends: renamed into place, or failed and removed.
Finish(o) ==
  /\ hOps[o] = "running"
  /\ \/ hOps' = [hOps EXCEPT ![o] = "registering"]
     \/ hOps' = [hOps EXCEPT ![o] = "failed"]
  /\ UNCHANGED <<vState, inflight, resp, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>

\* The folder becomes a project, or Kage can't read it (git blocked) and the
\* saved roots are put back as they were.
Register(o) ==
  /\ hOps[o] = "registering"
  /\ \/ /\ hOps' = [hOps EXCEPT ![o] = "done"]
        /\ completed' = [completed EXCEPT ![o] = TRUE]
        /\ registered' = TRUE
     \/ /\ hOps' = [hOps EXCEPT ![o] = "failed"]
        /\ UNCHANGED <<completed, registered>>
  /\ UNCHANGED <<vState, inflight, resp, expired, hRuns, losses, hRestarts, vRestarts>>

\* The host's Kage quits. At the next launch the journal marks a running job
\* failed (its temp folder deleted); a registration stays and is run again.
HostRestart ==
  /\ hRestarts < MaxRestarts
  /\ hRestarts' = hRestarts + 1
  /\ hOps' = [o \in Ops |-> IF hOps[o] = "running" THEN "failed" ELSE hOps[o]]
  /\ resp' = {}
  /\ UNCHANGED <<vState, inflight, expired, hRuns, completed, registered, losses, vRestarts>>

\* This Mac's Kage quits: its saved operations come back as "unknown" and are retried.
ViewerRestart ==
  /\ vRestarts < MaxRestarts
  /\ vRestarts' = vRestarts + 1
  /\ vState' = [o \in Ops |-> IF vState[o] \in {"sending", "waiting"} THEN "unknown" ELSE vState[o]]
  /\ resp' = {}
  /\ UNCHANGED <<inflight, hOps, expired, hRuns, completed, registered, losses, hRestarts>>

\* Time passes beyond the journal's retention; then the entry may be pruned.
Expire(o) ==
  /\ ~expired[o]
  /\ expired' = [expired EXCEPT ![o] = TRUE]
  /\ UNCHANGED <<vState, inflight, resp, hOps, hRuns, completed, registered, losses, hRestarts, vRestarts>>

Prune(o) ==
  /\ expired[o] /\ hOps[o] \in {"done", "failed"}
  /\ hOps' = [hOps EXCEPT ![o] = "none"]
  /\ UNCHANGED <<vState, inflight, resp, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>

LoseRequest(o) ==
  /\ o \in inflight /\ losses < MaxLoss
  /\ inflight' = inflight \ {o}
  /\ losses' = losses + 1
  /\ UNCHANGED <<vState, resp, hOps, expired, hRuns, completed, registered, hRestarts, vRestarts>>

LoseResponse(r) ==
  /\ r \in resp /\ losses < MaxLoss
  /\ resp' = resp \ {r}
  /\ losses' = losses + 1
  /\ UNCHANGED <<vState, inflight, hOps, expired, hRuns, completed, registered, hRestarts, vRestarts>>

Pending == {"sending", "unknown", "waiting", "resolving"}

\* An answer arrives. A refusal or a finished entry settles it; "expired" is
\* settled by the next snapshot.
Answer(r) ==
  /\ r \in resp
  /\ resp' = resp \ {r}
  /\ vState' = IF vState[r.op] \notin Pending THEN vState
               ELSE CASE r.kind = "refused" -> [vState EXCEPT ![r.op] = "failed"]
                      [] r.kind = "expired" -> [vState EXCEPT ![r.op] = "resolving"]
                      [] r.ph = "done" -> [vState EXCEPT ![r.op] = "added"]
                      [] r.ph = "failed" -> [vState EXCEPT ![r.op] = "failed"]
                      [] OTHER -> IF vState[r.op] \in {"sending", "unknown"}
                                  THEN [vState EXCEPT ![r.op] = "waiting"] ELSE vState
  /\ UNCHANGED <<inflight, hOps, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>

\* No answer (timeout, ssh failure, Kage not running): unknown, retried.
Timeout(o) ==
  /\ vState[o] = "sending"
  /\ vState' = [vState EXCEPT ![o] = "unknown"]
  /\ UNCHANGED <<inflight, resp, hOps, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>

\* Resent automatically with the same operation id.
Retry(o) ==
  /\ vState[o] = "unknown"
  /\ vState' = [vState EXCEPT ![o] = "sending"]
  /\ inflight' = inflight \cup {o}
  /\ UNCHANGED <<resp, hOps, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>

\* A snapshot: the journal's phase decides; an expired, pruned entry is settled
\* by whether the target is a project.
Poll ==
  /\ vState' = [o \in Ops |->
        IF vState[o] \notin Pending THEN vState[o]
        ELSE CASE hOps[o] = "done" -> "added"
               [] hOps[o] = "failed" -> "failed"
               \* An acknowledged operation missing from the journal was pruned.
               [] hOps[o] = "none" /\ vState[o] \in {"resolving", "waiting"} ->
                    IF registered THEN "added" ELSE "failed"
               [] OTHER -> vState[o]]
  /\ UNCHANGED <<inflight, resp, hOps, expired, hRuns, completed, registered, losses, hRestarts, vRestarts>>

Next ==
  \/ \E o \in Ops : Send(o) \/ Deliver(o) \/ Finish(o) \/ Register(o) \/ LoseRequest(o)
                    \/ Timeout(o) \/ Retry(o) \/ Expire(o) \/ Prune(o)
  \/ \E r \in resp : Answer(r) \/ LoseResponse(r)
  \/ HostRestart \/ ViewerRestart \/ Poll

Fairness ==
  /\ \A o \in Ops : WF_vars(Deliver(o)) /\ WF_vars(Finish(o)) /\ WF_vars(Register(o))
                   /\ WF_vars(Retry(o)) /\ WF_vars(Timeout(o))
  /\ WF_vars(\E r \in resp : Answer(r))
  /\ WF_vars(Poll)

Spec == Init /\ [][Next]_vars /\ Fairness

\* A request never runs twice on the host.
NoDoubleRun == \A o \in Ops : hRuns[o] <= 1
\* "Added" only for a project the host has.
NoFalseAdded == \A o \in Ops : vState[o] = "added" => registered
\* "Failed" only when this request's job never completed and never will.
NoFalseFailure == \A o \in Ops : vState[o] = "failed" =>
  /\ ~completed[o]
  /\ (o \in Invalid \/ hOps[o] = "failed" \/ (expired[o] /\ hOps[o] = "none"))
Safety == NoDoubleRun /\ NoFalseAdded /\ NoFalseFailure

OutcomesFinal == [][\A o \in Ops : vState[o] \in {"added", "failed"} => vState'[o] = vState[o]]_vars
EveryRequestEnds == \A o \in Ops : vState[o] = "sending" ~> vState[o] \in {"added", "failed"}
====
