---- MODULE RemoteTabStart ----
(* This Mac shows a remote host's tab whose zmx session doesn't exist yet (the
   host restored the tab but never opened it). Showing it, or pressing Attach,
   asks the host to start it (kage host tab start), in the background. The
   answer returns at once; the snapshot then reports the session running.
   One tab. Names map to code:
     phase/answeredAt/intent  RemoteKageFeature.State.tabStarts (RemoteKageTabStart)
     attached                 RemoteKageFeature.State.attachedTabs
     gen                      RemoteKageFeature.State.fetchGenerations (fetchSnapshot
                              bumps it in the reducer; only the newest fetch's reply
                              is applied, snapshotResponse)
     vRunning/vExists         the applied snapshot's Tab.isSessionRunning / the tab
     Show                     refreshScreen of a shown tab reported not running
     AttachPress              attachTab
     Retry                    startTab from the preview's Retry
     HostProcess              HostTabRuntime.handle, awaited by respond (start: wakeTab,
                              answered ok only once the session's socket exists, awaitSession)
     Answer                   tabStartAnswered
     Deliver                  snapshotResponse + resolveTabStarts *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxGen, MaxStarts, MaxHostEvents

VARIABLES
  hRunning, hExists, hEvents,
  phase, answeredAt, intent, attached, badAttach,
  gen, fetches, applied, vRunning, vExists,
  reqs, replies, sent

vars == <<hRunning, hExists, hEvents, phase, answeredAt, intent, attached, badAttach,
          gen, fetches, applied, vRunning, vExists, reqs, replies, sent>>

Init ==
  /\ hRunning = FALSE /\ hExists = TRUE /\ hEvents = 0
  /\ phase = "none" /\ answeredAt = 0 /\ intent = FALSE /\ attached = FALSE /\ badAttach = FALSE
  /\ gen = 1 /\ fetches = {} /\ applied = 1 /\ vRunning = FALSE /\ vExists = TRUE
  /\ reqs = {} /\ replies = {} /\ sent = 0

viewer == <<phase, answeredAt, intent, attached>>
snap == <<gen, fetches, applied, vRunning, vExists>>
hostv == <<hRunning, hExists, hEvents>>

SendStart ==
  /\ phase \in {"none", "failed"}
  /\ sent < MaxStarts
  /\ phase' = "sending"
  /\ sent' = sent + 1
  /\ reqs' = reqs \cup {sent + 1}

Show ==
  /\ vExists /\ ~vRunning /\ phase = "none"
  /\ SendStart
  /\ UNCHANGED <<answeredAt, intent, attached, snap, hostv, replies>>

Retry ==
  /\ vExists /\ ~vRunning /\ phase = "failed"
  /\ SendStart
  /\ UNCHANGED <<answeredAt, intent, attached, snap, hostv, replies>>

AttachPress ==
  /\ vExists /\ ~attached
  /\ IF vRunning
       THEN /\ attached' = TRUE /\ intent' = FALSE
            /\ UNCHANGED <<phase, answeredAt, sent, reqs>>
       ELSE /\ intent' = TRUE
            /\ IF phase \in {"none", "failed"} THEN SendStart ELSE UNCHANGED <<phase, sent, reqs>>
            /\ UNCHANGED <<answeredAt, attached>>
  /\ UNCHANGED <<snap, hostv, replies>>

Detach ==
  /\ attached \/ intent
  /\ attached' = FALSE /\ intent' = FALSE
  /\ UNCHANGED <<phase, answeredAt, snap, hostv, reqs, replies, sent>>

\* The host's Kage answers a start: started (or already running), refused
\* (tab gone), or the ssh call failed before or after the host acted.
HostProcess(r) ==
  /\ r \in reqs
  /\ reqs' = reqs \ {r}
  /\ \/ /\ hRunning' = hExists
        /\ replies' = replies \cup {[id |-> r, ok |-> hExists]}
     \/ /\ hRunning' = (hRunning \/ hExists)
        /\ replies' = replies \cup {[id |-> r, ok |-> FALSE]}
     \/ /\ UNCHANGED hRunning
        /\ replies' = replies \cup {[id |-> r, ok |-> FALSE]}
  /\ UNCHANGED <<hExists, hEvents, viewer, snap, sent>>

StartFetch(g) == fetches' = fetches \cup {[g |-> g, s |-> "pending", r |-> FALSE, e |-> FALSE]}

Answer(m) ==
  /\ m \in replies
  /\ replies' = replies \ {m}
  /\ IF m.ok
       THEN /\ phase' = "answered" /\ answeredAt' = gen
            /\ gen' = gen + 1 /\ StartFetch(gen + 1)
            /\ UNCHANGED intent
       ELSE /\ phase' = "failed" /\ intent' = FALSE
            /\ UNCHANGED <<answeredAt, gen, fetches>>
  /\ UNCHANGED <<attached, applied, vRunning, vExists, hostv, reqs, sent>>

PollFetch ==
  /\ gen < MaxGen
  /\ gen' = gen + 1 /\ StartFetch(gen + 1)
  /\ UNCHANGED <<viewer, applied, vRunning, vExists, hostv, reqs, replies, sent>>

Sample(f) ==
  /\ f \in fetches /\ f.s = "pending"
  /\ fetches' = (fetches \ {f}) \cup {[f EXCEPT !.s = "sampled", !.r = hRunning, !.e = hExists]}
  /\ UNCHANGED <<viewer, gen, applied, vRunning, vExists, hostv, reqs, replies, sent>>

Deliver(f) ==
  /\ f \in fetches /\ f.s = "sampled"
  /\ fetches' = fetches \ {f}
  /\ IF f.g # gen
       THEN UNCHANGED <<viewer, applied, vRunning, vExists>>
       ELSE
         /\ applied' = f.g /\ vRunning' = f.r /\ vExists' = f.e
         /\ IF ~f.e
              THEN /\ phase' = "none" /\ intent' = FALSE /\ attached' = FALSE
                   /\ UNCHANGED answeredAt
            ELSE IF phase = "answered" /\ f.g > answeredAt
              THEN IF f.r
                     THEN /\ phase' = "none" /\ intent' = FALSE
                          /\ attached' = (attached \/ intent)
                          /\ UNCHANGED answeredAt
                     ELSE /\ phase' = "failed" /\ intent' = FALSE
                          /\ UNCHANGED <<answeredAt, attached>>
            ELSE IF phase = "failed" /\ f.r
              THEN /\ phase' = "none" /\ UNCHANGED <<answeredAt, intent, attached>>
            ELSE UNCHANGED viewer
  /\ UNCHANGED <<gen, hostv, reqs, replies, sent>>

\* The host's own user opens the tab, closes it, or its shell exits.
HostEvent ==
  /\ hEvents < MaxHostEvents
  /\ hEvents' = hEvents + 1
  /\ \/ /\ hExists /\ ~hRunning /\ hRunning' = TRUE /\ UNCHANGED hExists
     \/ /\ hExists /\ hExists' = FALSE /\ hRunning' = FALSE
     \/ /\ hRunning /\ hRunning' = FALSE /\ UNCHANGED hExists
  /\ UNCHANGED <<viewer, snap, reqs, replies, sent>>

\* Ghost: an attach that happened while the applied snapshot said not running.
AttachCheck == badAttach' = (badAttach \/ (attached' /\ ~attached /\ ~vRunning'))

Next ==
  /\ \/ Show \/ Retry \/ AttachPress \/ Detach \/ PollFetch \/ HostEvent
     \/ \E r \in reqs : HostProcess(r)
     \/ \E m \in replies : Answer(m)
     \/ \E f \in fetches : Sample(f) \/ Deliver(f)
  /\ AttachCheck

Spec ==
  /\ Init /\ [][Next]_vars
  /\ WF_vars((\E r \in reqs : HostProcess(r)) /\ AttachCheck)
  /\ WF_vars((\E m \in replies : Answer(m)) /\ AttachCheck)
  /\ WF_vars((\E f \in fetches : Sample(f)) /\ AttachCheck)
  /\ WF_vars((\E f \in fetches : Deliver(f)) /\ AttachCheck)

\* At most one start per tab is on its way (request or answer).
AtMostOneStart == Cardinality(reqs) + Cardinality(replies) <= 1

\* Attach never happens while the applied snapshot says the session isn't running.
AttachOnlyRunning == ~badAttach

\* A start the host answered is settled by the first snapshot fetched after it.
NotStuck == phase = "answered" => applied <= answeredAt

Safety == AtMostOneStart /\ AttachOnlyRunning /\ NotStuck

\* A failed start keeps its reason (and Retry) until Retry or Attach sends a new
\* start, a snapshot reports the session running, or the tab goes away.
FailedStays == [][phase = "failed" /\ phase' = "none" => (vRunning' \/ ~vExists')]_vars

StartSettles == (phase = "answered") ~> (phase # "answered")
SendingEnds == (phase = "sending") ~> (phase # "sending")
====
