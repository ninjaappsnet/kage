------------------------------ MODULE Servers ------------------------------
(* One personal MCP server in the .claude.json of several Claude accounts, and Kage's sync of it.
   0 is "not there", 1 and 2 are two different settings, U is "Kage has no record".
   Design "today" is Kage 2.7.0: one common set. Design "own" keeps a record per account. *)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS Design, MaxEvents, MaxStops, OpenLossCounts

Main == "main"
Order == <<"main", "a", "b">>
All == {"main", "a", "b"}
Later == "b"
U == 3
Values == {1, 2}

VARIABLES
  disk, keyed, listed, added,
  agreed, last, had, mark,
  pc, acc, obs, seenKey, target, todo, cur,
  events, stops,
  truly, licence, decided, fresh, anew, open, seenGone, clean, calm, wrong

person == <<disk, keyed, listed, added>>
record == <<agreed, last, had, mark>>
sync == <<pc, acc, obs, seenKey, target, todo, cur>>
ghosts == <<truly, licence, decided, fresh, anew, open, seenGone>>
vars == <<person, record, sync, events, stops, ghosts, clean, calm, wrong>>

First(S) == Order[CHOOSE i \in 1..3 : Order[i] \in S /\ \A j \in 1..(i - 1) : Order[j] \notin S]
Every(v) == [x \in All |-> v]
Idle == /\ pc = "idle" /\ acc = {} /\ obs = Every(0) /\ seenKey = Every(FALSE)
        /\ target = 0 /\ todo = {} /\ cur = Main

Rest == /\ pc' = "idle" /\ acc' = {} /\ obs' = Every(0) /\ seenKey' = Every(FALSE)
        /\ target' = 0 /\ todo' = {} /\ cur' = Main

Init ==
  /\ Idle
  /\ listed = {"main", "a"} /\ added = FALSE
  /\ events = 0 /\ stops = 0 /\ licence = {} /\ decided = FALSE /\ fresh = {}
  /\ anew = {} /\ open = {} /\ seenGone = {}
  /\ clean = FALSE /\ calm = 0 /\ wrong = {}
  /\ mark = Every(U)
  /\ \/ /\ disk = [x \in All |-> IF x = Later THEN 0 ELSE 1]
        /\ keyed = [x \in All |-> x # Later]
        /\ agreed = 1
        /\ last = [x \in All |-> IF x = Later THEN U ELSE 1]
        /\ had = [x \in All |-> x # Later]
        /\ truly = {"main", "a"}
     \/ /\ disk \in [All -> 0..2] /\ disk[Later] = 0
        /\ keyed = [x \in All |-> disk[x] # 0]
        /\ agreed = U /\ last = Every(U) /\ had = Every(FALSE) /\ truly = {}

-----------------------------------------------------------------------------
(* What a person does, at any moment. An account added again is a new one, with an id of its own. *)

Event == /\ events < MaxEvents /\ events' = events + 1 /\ clean' = FALSE /\ calm' = 0
         /\ UNCHANGED <<record, sync, stops, decided, wrong, seenGone>>

SetServer(x, v) ==
  /\ Event /\ UNCHANGED added /\ x \in listed /\ disk[x] # v
  /\ disk' = [disk EXCEPT ![x] = v] /\ keyed' = [keyed EXCEPT ![x] = TRUE]
  /\ fresh' = fresh \cup {x} /\ licence' = licence \ {x}
  /\ anew' = anew \ {x} /\ open' = open \ {x}
  /\ UNCHANGED <<listed, truly>>

RemoveServer(x) ==
  /\ Event /\ UNCHANGED added /\ x \in listed /\ disk[x] # 0
  /\ disk' = [disk EXCEPT ![x] = 0] /\ keyed' = [keyed EXCEPT ![x] = TRUE]
  /\ licence' = licence \cup {x}
  /\ fresh' = fresh \ {x}
  /\ UNCHANGED <<listed, truly, anew, open>>

FolderAnew(x) ==
  /\ Event /\ UNCHANGED added /\ x \in listed /\ keyed[x]
  /\ disk' = [disk EXCEPT ![x] = 0] /\ keyed' = [keyed EXCEPT ![x] = FALSE]
  /\ fresh' = fresh \ {x} /\ licence' = licence \ {x}
  /\ anew' = anew \cup {x}
  /\ open' = open \ {x}
  /\ UNCHANGED <<listed, truly>>

(* Another server is added: the key is there, this server isn't. In a folder made anew since the
   account's last sync that is the one loss the contract leaves open. *)
AddAnother(x) ==
  /\ Event /\ UNCHANGED added /\ x \in listed /\ ~keyed[x]
  /\ keyed' = [keyed EXCEPT ![x] = TRUE]
  /\ open' = IF x \in anew THEN open \cup {x} ELSE open
  /\ UNCHANGED <<disk, listed, truly, fresh, licence, anew>>

AddAccount(v) ==
  /\ Event /\ ~added /\ added' = TRUE /\ listed' = listed \cup {Later}
  /\ disk' = [disk EXCEPT ![Later] = v] /\ keyed' = [keyed EXCEPT ![Later] = v # 0]
  /\ fresh' = fresh \ {Later} /\ licence' = licence \ {Later}
  /\ truly' = truly \ {Later} /\ anew' = anew \ {Later} /\ open' = open \ {Later}

RemoveAccount(x) ==
  /\ Event /\ UNCHANGED added /\ x \in listed \ {Main} /\ listed' = listed \ {x}
  /\ UNCHANGED <<disk, keyed, fresh, licence, truly, anew, open>>

Person == \/ \E x \in All : RemoveServer(x) \/ FolderAnew(x) \/ AddAnother(x) \/ RemoveAccount(x)
          \/ \E x \in All, v \in Values : SetServer(x, v)
          \/ \E v \in 0..2 : AddAccount(v)

-----------------------------------------------------------------------------
(* Kage's sync, one step at a time *)

Kage == UNCHANGED <<events, stops, listed, added>>

Begin ==
  /\ Kage /\ pc = "idle" /\ calm < 2
  /\ pc' = "read" /\ acc' = listed /\ todo' = listed /\ clean' = TRUE
  /\ UNCHANGED <<disk, keyed, record, obs, seenKey, target, cur, ghosts, calm, wrong>>

Read ==
  /\ Kage /\ pc = "read" /\ todo # {}
  /\ LET x == First(todo) IN
       /\ obs' = [obs EXCEPT ![x] = disk[x]] /\ seenKey' = [seenKey EXCEPT ![x] = keyed[x]]
       /\ todo' = todo \ {x}
       /\ seenGone' = IF x \in truly \cap (licence \cup (IF OpenLossCounts THEN {} ELSE open)) /\ disk[x] = 0
                       THEN seenGone \cup {x} ELSE seenGone
       /\ licence' = licence \ {x} /\ open' = open \ {x}
  /\ UNCHANGED <<disk, keyed, record, pc, acc, target, cur, truly, anew, decided, fresh, clean, calm, wrong>>

Known(x) == IF seenKey[x] THEN last[x] ELSE U
Edited(x) == Known(x) # U /\ obs[x] # 0 /\ obs[x] # Known(x) /\ obs[x] # mark[x]
Removed(x) == Known(x) \in Values /\ had[x] /\ obs[x] = 0 /\ mark[x] = U
Holders == {x \in acc : obs[x] # 0}
Changed == {x \in acc : obs[x] # agreed}

OwnTarget ==
  LET edits == {x \in acc : Edited(x)} IN
  IF edits # {} THEN obs[First(edits)]
  ELSE IF \E x \in acc : Removed(x) THEN 0
  ELSE IF agreed \in Values THEN agreed
  ELSE IF \E x \in acc : Known(x) \in Values THEN 0
  ELSE IF Holders # {} THEN obs[First(Holders)] ELSE 0

TodaysTarget ==
  IF agreed = U THEN IF Holders # {} THEN obs[First(Holders)] ELSE 0
  ELSE IF Changed # {} THEN obs[First(Changed)] ELSE agreed

Licensed == decided \/ seenGone # {}

(* One save of Kage's own file, before anything is written to an account *)
Plan ==
  /\ Kage /\ pc = "read" /\ todo = {}
  /\ LET t == IF Design = "today" THEN TodaysTarget ELSE OwnTarget
         off == {x \in acc : obs[x] # t}
         even == acc \ off
     IN
     /\ target' = t /\ todo' = off /\ pc' = "next"
     /\ IF Design = "today" THEN UNCHANGED record
        ELSE /\ agreed' = t
             /\ last' = [x \in All |-> IF x \in acc THEN obs[x] ELSE U]
             /\ had' = [x \in All |-> IF x \in even THEN t # 0
                                      ELSE x \in off /\ seenKey[x] /\ had[x]]
             /\ mark' = Every(U)
     /\ truly' = IF t = 0 THEN truly \ even ELSE truly \cup even
     /\ seenGone' = {} /\ UNCHANGED <<licence, open>>
     /\ anew' = {x \in anew : x \notin acc \/ seenKey[x]}
     /\ fresh' = {x \in fresh : x \notin acc \/ obs[x] # disk[x]}
     /\ decided' = (t = 0 /\ off # {} /\ Licensed)
     /\ wrong' = wrong
          \cup (IF t = 0 /\ (off # {} \/ agreed \in Values) /\ ~Licensed
                THEN {"removed without a person"} ELSE {})
          \cup (IF t = 0 /\ \E x \in fresh \cap acc :
                       obs[x] # 0 /\ obs[x] = disk[x] /\ last[x] # U /\ obs[x] # last[x] /\ obs[x] # mark[x]
                THEN {"an edit lost to a removal"} ELSE {})
          \cup (IF t # 0 /\ (\E x \in seenGone : mark[x] = U /\ seenKey[x] /\ had[x] /\ last[x] \in Values)
                       /\ \A x \in acc : obs[x] \in {0, last[x]}
                THEN {"a removal forgotten"} ELSE {})
          \cup (IF t # 0 /\ decided /\ (\E x \in acc : obs[x] # 0 /\ obs[x] = last[x])
                       /\ \A x \in acc : obs[x] \in {0, last[x]}
                THEN {"a removal forgotten"} ELSE {})
          \cup (IF clean /\ calm >= 1 /\ off # {} THEN {"written again"} ELSE {})
  /\ UNCHANGED <<disk, keyed, acc, obs, seenKey, cur, clean, calm>>

Next1 ==
  /\ Kage /\ pc = "next" /\ todo # {}
  /\ cur' = First(todo) /\ todo' = todo \ {First(todo)}
  /\ pc' = IF Design = "today" THEN "remove" ELSE "look"
  /\ mark' = IF Design = "today" THEN mark ELSE [mark EXCEPT ![First(todo)] = target]
  /\ UNCHANGED <<disk, keyed, agreed, last, had, acc, obs, seenKey, target, ghosts, clean, calm, wrong>>

LookAgain ==
  /\ Kage /\ pc = "look"
  /\ IF disk[cur] = target
     THEN /\ pc' = "next" /\ mark' = [mark EXCEPT ![cur] = U]
          /\ last' = [last EXCEPT ![cur] = target] /\ had' = [had EXCEPT ![cur] = target # 0]
          /\ truly' = IF target = 0 THEN truly \ {cur} ELSE truly \cup {cur}
     ELSE IF disk[cur] = obs[cur]
     THEN pc' = "remove" /\ UNCHANGED <<mark, last, had, truly>>
     ELSE /\ pc' = "next" /\ mark' = [mark EXCEPT ![cur] = U] /\ UNCHANGED <<had, truly>>
          /\ last' = IF target = 0 THEN [last EXCEPT ![cur] = 0] ELSE last
  /\ wrong' = IF pc' = "remove" /\ disk[cur] # obs[cur] THEN wrong \cup {"a change written over"} ELSE wrong
  /\ UNCHANGED <<disk, keyed, agreed, acc, obs, seenKey, target, todo, cur, clean, calm>>
  /\ UNCHANGED <<licence, decided, fresh, anew, open, seenGone>>

Remove ==
  /\ Kage /\ pc = "remove" /\ pc' = "add"
  /\ IF obs[cur] # 0
     THEN disk' = [disk EXCEPT ![cur] = 0] /\ UNCHANGED keyed
     ELSE UNCHANGED <<disk, keyed>>
  /\ UNCHANGED <<record, acc, obs, seenKey, target, todo, cur, ghosts, clean, calm, wrong>>

(* add-json refuses a name that is there: the sync ends with an error *)
Add ==
  /\ Kage /\ pc = "add"
  /\ IF target = 0 THEN pc' = "confirm" /\ UNCHANGED <<disk, keyed, acc, obs, seenKey, target, todo, cur>>
     ELSE IF disk[cur] # 0 THEN Rest /\ UNCHANGED <<disk, keyed>>
     ELSE /\ pc' = "confirm" /\ UNCHANGED <<acc, obs, seenKey, target, todo, cur>>
          /\ disk' = [disk EXCEPT ![cur] = target] /\ keyed' = [keyed EXCEPT ![cur] = TRUE]
  /\ UNCHANGED <<record, ghosts, clean, calm, wrong>>

(* Kage's own command ended well: what stands there now, unless it is nothing, came after it *)
Confirm ==
  /\ Kage /\ pc = "confirm" /\ pc' = "next"
  /\ IF disk[cur] = target \/ disk[cur] # 0
     THEN /\ truly' = IF target = 0 THEN truly \ {cur} ELSE truly \cup {cur}
          /\ IF Design = "today" THEN UNCHANGED record
             ELSE /\ last' = [last EXCEPT ![cur] = target] /\ had' = [had EXCEPT ![cur] = target # 0]
                  /\ mark' = [mark EXCEPT ![cur] = U] /\ UNCHANGED agreed
     ELSE UNCHANGED <<record, truly>>
  /\ UNCHANGED <<disk, keyed, acc, obs, seenKey, target, todo, cur, licence, decided, fresh, anew, open, seenGone, clean, calm, wrong>>

Done ==
  /\ Kage /\ pc = "next" /\ todo = {} /\ Rest
  /\ agreed' = IF Design = "today" THEN target ELSE agreed
  /\ calm' = IF clean THEN calm + 1 ELSE calm
  /\ decided' = (decided /\ \E x \in acc : disk[x] # 0)
  /\ wrong' = IF clean /\ \E x \in acc : disk[x] # target THEN wrong \cup {"accounts differ"} ELSE wrong
  /\ UNCHANGED <<disk, keyed, last, had, mark, truly, licence, fresh, anew, open, seenGone, clean>>

(* Kage quits, crashes or fails at any point; only its file and the accounts remain *)
Stop ==
  /\ pc # "idle" /\ stops < MaxStops /\ stops' = stops + 1
  /\ Rest /\ calm' = 0 /\ clean' = FALSE
  /\ seenGone' = {} /\ licence' = licence \cup {x \in seenGone : disk[x] = 0 /\ keyed[x]}
  /\ UNCHANGED <<person, record, events, truly, decided, fresh, anew, open, wrong>>

Next == Person \/ Begin \/ Read \/ Plan \/ Next1 \/ LookAgain \/ Remove \/ Add \/ Confirm \/ Done \/ Stop
Spec == Init /\ [][Next]_vars

OnlyAPersonRemoves == "removed without a person" \notin wrong
AnEditIsKept == "an edit lost to a removal" \notin wrong
ARemovalArrives == "a removal forgotten" \notin wrong
AllAgree == "accounts differ" \notin wrong
NoChangeWrittenOver == "a change written over" \notin wrong
ThenQuiet == "written again" \notin wrong
=============================================================================
