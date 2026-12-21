---- MODULE Forget ----
(* Forget This Mac on the phone, and the removal it sends to that Mac.
   Made before the code: contract ios-forget-removes-record, R2 (the phone) and
   R1 (the gate's order).
   The phone:
     forget     "none", "asked" (Forget was confirmed), "finished" (the Mac is
                gone from the phone's list)
     awaited    the removal the phone waits for, 0: none
     alert      Forget finished with "may still have access"
     act        each removal as typing holds it: "none", "waiting" (for Face ID
                or the connection), "running" (on the wire), "done" (answered)
     result     the answer typing gave it
     asked      typing has asked for a Face ID of its own for it
     lock       typing's lock: "unlocked", "asking" (Face ID), "locked"
     link       the one typing connection: "none", "dialing", "open"
     on         the removal's channel is on the open connection
     busyElse   typing waits for an action of another Mac
     view       the view connection: "up", "waiting" (to dial again), "stopped"
                (the Mac that proved its pinned host key refused the view key).
                A stopped Mac can't be typed into: typing leaves it
   Facts of this run: reachable (the Mac answers at its address), keyBroken
   (the typing key can't sign).
   The Mac:
     access     the device's two lines in authorized_keys, its notification
                registration and its record; removed together under devices.lock
     gread      the gate of each removal: "unread", "read" (the device was
                found when its channel opened), "refused" (it wasn't)
     gsteps     how many of the gate's three steps (Order) are done
     gexited    the gate exited, so its status goes out on its channel
     other      one more request of the device, on any of its connections:
                recorded, confirmed, served, refused or ended by a removal
     removalDone the device's record is gone and its connections were ended
   Ghosts: sentLate (a removal left the phone after Forget finished),
   lostByGate (the gate ended the connection that carries its own answer),
   servedLate (a request was served after the removal), confirmedEarly (a
   confirmed removal reached the phone before Forget finished), excused (something
   happened that keeps the phone from knowing: a mishap, the Mac out of reach,
   a key that can't sign, Face ID refused, typing busy, a second Forget). *)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS MaxTrouble, Guards

VARIABLES forget, awaited, alert, act, result, asked, lock, link, on, busyElse, view,
          reachable, keyBroken,
          access, gread, gsteps, gexited, other, removalDone,
          trouble, sentLate, lostByGate, servedLate, confirmedEarly, excused

phone == <<forget, awaited, alert>>
typing == <<act, result, asked, lock, link, on, busyElse, view>>
facts == <<reachable, keyBroken>>
mac == <<access, gread, gsteps, gexited, other, removalDone>>
ghosts == <<trouble, sentLate, lostByGate, servedLate, confirmedEarly, excused>>
vars == <<phone, typing, facts, mac, ghosts>>

Has(g) == g \in Guards
Ids == 1..2
Results == {"none", "removed", "refusedKey", "failed", "notReached", "notConfirmed", "interrupted", "busy",
            "unavailable"}
\* The answers after which Forget finishes without an alert.
Silent == {"removed", "refusedKey"}
\* The gate of a removal: the record goes, the answer is written, the device's other connections end.
Order == IF Has("forgetFirst") THEN <<"forget", "write", "end">> ELSE <<"end", "forget", "write">>
Took(n) == {Order[k] : k \in 1..n}

TypeOK ==
  /\ forget \in {"none", "asked", "finished"} /\ awaited \in 0..2 /\ alert \in BOOLEAN
  /\ act \in [Ids -> {"none", "waiting", "running", "done"}] /\ result \in [Ids -> Results]
  /\ asked \in [Ids -> BOOLEAN] /\ lock \in {"unlocked", "asking", "locked"}
  /\ link \in {"none", "dialing", "open"} /\ on \in [Ids -> BOOLEAN] /\ busyElse \in BOOLEAN
  /\ view \in {"up", "waiting", "stopped"}
  /\ access \in BOOLEAN /\ gread \in [Ids -> {"unread", "read", "refused"}] /\ gsteps \in [Ids -> 0..3]
  /\ gexited \in [Ids -> BOOLEAN]
  /\ other \in {"none", "recorded", "confirmedOnly", "confirmed", "served", "refused", "ended"}
  /\ trouble \in 0..MaxTrouble

Init ==
  /\ forget = "none" /\ awaited = 0 /\ alert = FALSE
  /\ act = [i \in Ids |-> "none"] /\ result = [i \in Ids |-> "none"] /\ asked = [i \in Ids |-> FALSE]
  /\ lock \in {"unlocked", "locked"} /\ link \in {"none", "open"} /\ on = [i \in Ids |-> FALSE]
  /\ busyElse \in BOOLEAN /\ view = "up"
  /\ reachable \in BOOLEAN /\ keyBroken \in BOOLEAN
  /\ (link = "open" => reachable /\ ~keyBroken)
  /\ access = TRUE /\ gread = [i \in Ids |-> "unread"] /\ gsteps = [i \in Ids |-> 0]
  /\ gexited = [i \in Ids |-> FALSE] /\ other = "none" /\ removalDone = FALSE
  /\ trouble = 0 /\ sentLate = FALSE /\ lostByGate = FALSE /\ servedLate = FALSE /\ confirmedEarly = FALSE
  /\ excused = FALSE

Troubled == trouble < MaxTrouble /\ trouble' = trouble + 1

Answer(set, ids, r) == [i \in Ids |-> IF i \in ids THEN r ELSE set[i]]
Waiting == {i \in Ids : act[i] = "waiting"}
Running == {i \in Ids : act[i] = "running"}

\* What typing does when the connection closes: the waiting removal is answered "not reached" and the
\* running one "interrupted" (cutOff), unless the design leaves out cutOffAnswers.
Lose(waitingAnswer) ==
  LET cut == IF Has("cutOffAnswers") THEN Running ELSE {}
  IN /\ link' = "none" /\ on' = [i \in Ids |-> FALSE]
     /\ act' = [i \in Ids |-> IF i \in Waiting \cup cut THEN "done" ELSE act[i]]
     /\ result' = Answer(Answer(result, Waiting, waitingAnswer), cut, "interrupted")

\* Typing leaves a Mac that can't be typed into any more, or that was forgotten: what waits for it is answered
\* "unavailable", what runs on its connection is cut off.
Leave == Lose("unavailable")

(* The phone *)

\* TypingLockFeature.run: a Mac that can't be typed into is unavailable; typing is busy when another action waits or
\* Face ID is asked for; else the removal waits, and a locked typing asks for Face ID.
Run(i) ==
  CASE view = "stopped" ->
         /\ act' = [act EXCEPT ![i] = "done"] /\ result' = [result EXCEPT ![i] = "unavailable"]
         /\ UNCHANGED <<asked, lock, excused>>
    [] busyElse \/ lock = "asking" \/ Waiting # {} ->
         /\ act' = [act EXCEPT ![i] = "done"] /\ result' = [result EXCEPT ![i] = "busy"]
         /\ excused' = TRUE /\ UNCHANGED <<asked, lock>>
    [] OTHER ->
         /\ act' = [act EXCEPT ![i] = "waiting"] /\ UNCHANGED <<result, excused>>
         /\ IF lock = "locked" THEN lock' = "asking" /\ asked' = [asked EXCEPT ![i] = TRUE]
            ELSE UNCHANGED <<asked, lock>>

Confirm ==
  /\ forget = "none"
  /\ forget' = "asked" /\ awaited' = 1 /\ Run(1)
  /\ UNCHANGED <<alert, link, on, busyElse, view, facts, mac, trouble, sentLate, lostByGate, servedLate,
                 confirmedEarly>>

\* Forget tapped and confirmed again while the first removal is on its way. The design ignores it (oncePerMac).
ConfirmAgain ==
  /\ ~Has("oncePerMac") /\ forget = "asked" /\ awaited = 1
  /\ awaited' = 2 /\ Run(2)
  /\ UNCHANGED <<forget, alert, link, on, busyElse, view, facts, mac, trouble, sentLate, lostByGate, servedLate,
                 confirmedEarly>>

\* The removal stands, as far as the phone can tell: the Mac confirmed it, or the Mac that proved its pinned host
\* key refused the typing key, or the view key (viewRefusalCounts): the gate ends the view connection before its
\* own answer is out, and a view connection dialled again in between is refused.
Removed == result[awaited] \in Silent \/ (Has("viewRefusalCounts") /\ view = "stopped")

\* The awaited removal was answered: the Mac is forgotten, with an alert unless the removal stands. Typing leaves
\* the forgotten Mac in the same step.
Finish ==
  /\ forget = "asked" /\ act[awaited] = "done"
  /\ forget' = "finished" /\ alert' = ~Removed
  /\ act' = [i \in Ids |-> IF act[i] \in {"waiting", "running"} THEN "done" ELSE act[i]]
  /\ result' = Answer(Answer(result, Waiting, "unavailable"), Running, "interrupted")
  /\ link' = "none" /\ on' = [i \in Ids |-> FALSE]
  /\ UNCHANGED <<awaited, asked, lock, busyElse, view, facts, mac, ghosts>>

\* The design without answerFirst: Forget finishes at once, and the removal goes on in the background.
FinishEarly ==
  /\ ~Has("answerFirst") /\ forget = "asked" /\ act[awaited] \in {"waiting", "running"}
  /\ forget' = "finished" /\ alert' = TRUE /\ excused' = TRUE
  /\ UNCHANGED <<awaited, typing, facts, mac, trouble, sentLate, lostByGate, servedLate, confirmedEarly>>

(* Typing *)

BusyEnds ==
  /\ busyElse /\ busyElse' = FALSE
  /\ UNCHANGED <<phone, act, result, asked, lock, link, on, view, facts, mac, ghosts>>

FaceIDYes ==
  /\ lock = "asking" /\ lock' = "unlocked"
  /\ UNCHANGED <<phone, act, result, asked, link, on, busyElse, view, facts, mac, ghosts>>

FaceIDNo ==
  /\ lock = "asking" /\ lock' = "locked"
  /\ act' = [i \in Ids |-> IF i \in Waiting THEN "done" ELSE act[i]]
  /\ result' = Answer(result, Waiting, "notConfirmed")
  /\ excused' = TRUE
  /\ UNCHANGED <<phone, asked, link, on, busyElse, view, facts, mac, trouble, sentLate, lostByGate, servedLate,
                 confirmedEarly>>

Dial ==
  /\ link = "none" /\ lock = "unlocked" /\ Waiting # {}
  /\ link' = "dialing"
  /\ UNCHANGED <<phone, act, result, asked, lock, on, busyElse, view, facts, mac, ghosts>>

Opened ==
  /\ link = "dialing" /\ reachable /\ ~keyBroken /\ access
  /\ link' = "open"
  /\ UNCHANGED <<phone, act, result, asked, lock, on, busyElse, view, facts, mac, ghosts>>

\* KageSSHError.notAccepted. HostDial gives it only from the address that proved the pinned host key
\* (pinnedOnly), so only a Mac without the device's lines says it.
KeyRefused ==
  /\ link = "dialing" /\ ~keyBroken
  /\ (reachable /\ ~access) \/ ~Has("pinnedOnly")
  /\ link' = "none"
  /\ act' = [i \in Ids |-> IF i \in Waiting THEN "done" ELSE act[i]]
  /\ result' = Answer(result, Waiting, "refusedKey")
  /\ UNCHANGED <<phone, asked, lock, on, busyElse, view, facts, mac, ghosts>>

\* signatureRefused: a removal that hasn't asked for a Face ID of its own asks once (asksOnce); after that
\* typing locks and answers it.
KeyUnusable ==
  /\ link = "dialing" /\ reachable /\ keyBroken
  /\ link' = "none" /\ excused' = TRUE
  /\ IF \E i \in Waiting : ~asked[i] \/ ~Has("asksOnce")
     THEN /\ lock' = "asking" /\ asked' = [i \in Ids |-> asked[i] \/ i \in Waiting]
          /\ UNCHANGED <<act, result>>
     ELSE /\ lock' = "locked" /\ UNCHANGED asked
          /\ act' = [i \in Ids |-> IF i \in Waiting THEN "done" ELSE act[i]]
          /\ result' = Answer(result, Waiting, "notConfirmed")
  /\ UNCHANGED <<phone, on, busyElse, view, facts, mac, trouble, sentLate, lostByGate, servedLate,
                 confirmedEarly>>

Unreached ==
  /\ link = "dialing" /\ ~reachable
  /\ link' = "none" /\ excused' = TRUE
  /\ act' = [i \in Ids |-> IF i \in Waiting THEN "done" ELSE act[i]]
  /\ result' = Answer(result, Waiting, "notReached")
  /\ UNCHANGED <<phone, asked, lock, on, busyElse, view, facts, mac, trouble, sentLate, lostByGate, servedLate,
                 confirmedEarly>>

\* startWaiting: the removal leaves the phone.
Send(i) ==
  /\ link = "open" /\ act[i] = "waiting"
  /\ act' = [act EXCEPT ![i] = "running"] /\ on' = [on EXCEPT ![i] = TRUE]
  /\ sentLate' = (sentLate \/ forget = "finished")
  /\ UNCHANGED <<phone, result, asked, lock, link, busyElse, view, facts, mac, trouble, lostByGate, servedLate,
                 confirmedEarly, excused>>

\* The answer comes back on the removal's own channel: exit 0, or a refusal.
Deliver(i) ==
  /\ act[i] = "running" /\ on[i] /\ (gexited[i] \/ gread[i] = "refused")
  /\ act' = [act EXCEPT ![i] = "done"] /\ on' = [on EXCEPT ![i] = FALSE]
  /\ result' = [result EXCEPT ![i] = IF gexited[i] THEN "removed" ELSE "failed"]
  /\ confirmedEarly' = (confirmedEarly \/ (gexited[i] /\ forget # "finished"))
  /\ UNCHANGED <<phone, asked, lock, link, busyElse, view, facts, mac, trouble, sentLate, lostByGate, servedLate,
                 excused>>

\* The view connection the gate or a removal on the Mac ended is dialled again. Only the Mac that proved its
\* pinned host key can refuse the view key (pinnedOnly). A stopped Mac can't be typed into.
ViewRedials ==
  /\ view = "waiting"
  /\ \/ access /\ view' = "up" /\ UNCHANGED <<act, result, link, on>>
     \/ (~access \/ ~Has("pinnedOnly")) /\ view' = "stopped" /\ Leave
  /\ UNCHANGED <<phone, asked, lock, busyElse, facts, mac, ghosts>>

(* The Mac *)

\* The removal's channel opens: the gate records itself and looks the device up (DeviceRegistry.connect).
MacReads(i) ==
  /\ act[i] = "running" /\ on[i] /\ gread[i] = "unread"
  /\ gread' = [gread EXCEPT ![i] = IF access THEN "read" ELSE "refused"]
  /\ UNCHANGED <<phone, typing, facts, access, gsteps, gexited, other, removalDone, ghosts>>

\* Ends what the device's connections run that was recorded.
EndOthers == IF other \in {"recorded", "confirmed"} THEN "ended" ELSE other
EndView == IF view = "up" THEN "waiting" ELSE view

\* The gate's next step. Its end spares its own process and its connection (sparesOwn), and ends the view
\* connection.
GateStep(i) ==
  /\ gread[i] = "read" /\ gsteps[i] < 3
  /\ LET s == Order[gsteps[i] + 1]
         killsOwn == s = "end" /\ ~Has("sparesOwn") /\ on[i]
     IN /\ gsteps' = [gsteps EXCEPT ![i] = @ + 1]
        /\ access' = (access /\ s # "forget")
        /\ other' = IF s = "end" THEN EndOthers ELSE other
        /\ view' = IF s = "end" THEN EndView ELSE view
        /\ removalDone' = (removalDone \/ {"forget", "end"} \subseteq Took(gsteps[i] + 1))
        /\ IF killsOwn
           THEN /\ Lose("notReached") /\ lostByGate' = (lostByGate \/ act[i] = "running")
           ELSE /\ UNCHANGED <<act, result, link, on, lostByGate>>
  /\ UNCHANGED <<phone, asked, lock, busyElse, facts, gread, gexited, trouble, sentLate, servedLate,
                 confirmedEarly, excused>>

Exit(i) ==
  /\ gsteps[i] = 3 /\ ~gexited[i]
  /\ gexited' = [gexited EXCEPT ![i] = TRUE]
  /\ UNCHANGED <<phone, typing, facts, access, gread, gsteps, other, removalDone, ghosts>>

\* Another request of the device: connect records the gate, then looks the device up (recordFirst).
OtherRecords ==
  /\ \/ other = "none" /\ Has("recordFirst") /\ other' = "recorded"
     \/ other = "confirmedOnly" /\ other' = "confirmed"
  /\ UNCHANGED <<phone, typing, facts, access, gread, gsteps, gexited, removalDone, ghosts>>

OtherConfirms ==
  /\ \/ other = "recorded" /\ other' = IF access THEN "confirmed" ELSE "refused"
     \/ other = "none" /\ ~Has("recordFirst") /\ other' = IF access THEN "confirmedOnly" ELSE "refused"
  /\ UNCHANGED <<phone, typing, facts, access, gread, gsteps, gexited, removalDone, ghosts>>

OtherServed ==
  /\ other = "confirmed" /\ other' = "served"
  /\ servedLate' = (servedLate \/ removalDone)
  /\ UNCHANGED <<phone, typing, facts, access, gread, gsteps, gexited, removalDone, trouble, sentLate,
                 lostByGate, confirmedEarly, excused>>

(* Mishaps *)

ConnectionLost ==
  /\ link # "none" /\ Troubled /\ Lose("notReached")
  /\ UNCHANGED <<phone, asked, lock, busyElse, view, facts, mac, sentLate, lostByGate, servedLate, confirmedEarly,
                 excused>>

\* Typing locks: Lock Typing, five idle minutes, the app's own lock.
Locked ==
  /\ lock # "locked" /\ Troubled
  /\ lock' = "locked"
  /\ Lose("notConfirmed")
  /\ UNCHANGED <<phone, asked, busyElse, view, facts, mac, sentLate, lostByGate, servedLate, confirmedEarly,
                 excused>>

\* Somebody removes the device on the Mac in Settings → iPhone & iPad → Remove….
RemovedThere ==
  /\ access /\ Troubled
  /\ access' = FALSE /\ other' = EndOthers /\ removalDone' = TRUE /\ view' = EndView
  /\ IF link # "none" THEN Lose("notReached") ELSE UNCHANGED <<act, result, link, on>>
  /\ UNCHANGED <<phone, asked, lock, busyElse, facts, gread, gsteps, gexited, sentLate, lostByGate,
                 servedLate, confirmedEarly, excused>>

Progress ==
  \/ Finish \/ BusyEnds \/ FaceIDYes \/ FaceIDNo \/ Dial \/ Opened \/ KeyRefused \/ KeyUnusable \/ Unreached
  \/ ViewRedials
  \/ \E i \in Ids : Send(i) \/ Deliver(i) \/ MacReads(i) \/ GateStep(i) \/ Exit(i)
  \/ OtherRecords \/ OtherConfirms \/ OtherServed

Next ==
  \/ Progress \/ Confirm \/ ConfirmAgain \/ FinishEarly \/ ConnectionLost \/ Locked \/ RemovedThere

Fairness ==
  /\ WF_vars(Finish) /\ WF_vars(BusyEnds) /\ WF_vars(FaceIDYes \/ FaceIDNo) /\ WF_vars(Dial)
  /\ WF_vars(Opened \/ KeyRefused \/ KeyUnusable \/ Unreached) /\ WF_vars(ViewRedials)
  /\ \A i \in Ids : WF_vars(Send(i)) /\ WF_vars(Deliver(i)) /\ WF_vars(MacReads(i)) /\ WF_vars(GateStep(i))
                    /\ WF_vars(Exit(i))

Spec == Init /\ [][Next]_vars /\ Fairness

(* What must hold *)

\* Harm: the removal reaches the Mac after the phone let go of it, and takes away a pairing made again.
NothingIsSentAfterForgetFinished == ~sentLate

\* Harm: the phone says nothing while the Mac still lets it in and sends it notifications.
NoSilentAccess == forget = "finished" /\ ~alert => ~access

\* Harm: the phone says the Mac may still let it in after the Mac confirmed it doesn't.
NoAlertAfterAConfirmedRemoval == forget = "finished" /\ alert => ~confirmedEarly

\* Harm: "may still have access" though nothing went wrong, the common case made to look like a failure.
AnAlertHasAReason == forget = "finished" /\ alert => excused \/ trouble > 0 \/ ~reachable \/ keyBroken

\* Harm: the gate ends the connection that carries its answer, so a removal that happened looks lost.
NoAnswerIsCutOffByTheGate == ~lostByGate

\* Harm: the device still gets a snapshot or a session after its removal.
NothingIsServedAfterTheRemoval == ~servedLate

\* Harm: Forget waits forever and the Mac stays in the list.
ForgetFinishes == forget = "asked" ~> forget = "finished"
====
