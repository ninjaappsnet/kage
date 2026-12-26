------------------------------ MODULE Servers ------------------------------
(* Two personal MCP servers in the .claude.json of several Claude accounts, and Kage's sync of them.
   Two, because they affect each other: adding one brings back the mcpServers key the other is judged by.
   0 is "not there". 1 and 2 are settings a person wrote; Claude Code saves what `mcp add-json` gets a little
   differently, so 3 and 4 are its saved forms of 1 and 2. U is "Kage has no record".
   Design "own" never removes a server by itself. "guess" is 5ec63e88: a server gone from an account that had it is
   removed from all. "today" is Kage 2.7.0: every account against one common set. *)
EXTENDS Integers, FiniteSets

CONSTANTS Design, Start, MaxEvents, MaxStops
(* Start "fresh": everything synced, or the first launch. "later": orders too long to be reached from there within
   the bounds; every state of it was left behind by an earlier sync. *)

Accounts == {"main", "a", "b"}
Order == <<"main", "a", "b">>
Later == "b"
Servers == {"x", "z"}
Values(s) == IF s = "x" THEN {1, 2} ELSE {1}
U == 9
Saved(v) == IF v \in {1, 2} THEN v + 2 ELSE v
Pairs == Servers \X Accounts

VARIABLES
  disk, keyed, listed, added,                 \* the accounts
  away,                                       \* accounts whose config folder is missing altogether, as on a drive that isn't there
  agreed, lastRead, given, writing, known,    \* Kage's own file
  before,                                     \* there too: the settings a replacement under way took out
  refused,                                    \* there too: the settings this account can't be given
  adding,                                     \* there too: an add began, and Kage hasn't seen yet what stands there after it
  aim,                                        \* there too: the settings an unfinished write in an account that was away was for
  bad,                                        \* settings the trial refuses, whichever account they are for
  pc, acc, obs, seenKey, todo, cur, read,     \* the sync that runs
  skip,                                       \* the accounts it passes over, because they are away
  again,                                      \* a trial refused something: the sync passes over the accounts once more
  passes,                                     \* how often the running sync passed over them again
  late,                                       \* a claude command that outlived its Kage
  events, stops,
  missed, lateGone,                           \* where a late remove landed: before Kage looked again, and after
  passed,                                     \* a late remove is still running and Kage is done with its account
  seenFresh,                                  \* edits the running sync has read
  seenEmptied,                                \* those of them the running sync has read
  due, sure,                                  \* those the sync that began after has to bring back; sure: Kage had seen it there
  emptied,                                    \* servers of a folder made anew, until somebody but Kage brings the key back
  stray,                                      \* where such a command added a server: Kage can't tell it from a person's edit
  taken, wish, fresh, touched, clean, calm, wrong,
  seen                                        \* servers Kage had read in that account, until a person removes them

world == <<disk, keyed, listed, added, away>>
record == <<agreed, lastRead, given, writing, known, aim, before, refused, adding>>
sync == <<pc, acc, skip, obs, seenKey, todo, cur, read>>
lates == <<missed, lateGone, stray>>
ghosts == <<taken, wish, fresh, touched, clean, calm>>
vars == <<world, record, sync, again, passes, passed, emptied, seenEmptied, due, sure, late, events, stops, lates, seenFresh, bad, ghosts, wrong, seen>>

None == <<"none", "none">>
NoLate == <<"none", None, 0>>
Every(v) == [p \in Pairs |-> v]
At(p) == p[2]
FirstOf(S) == Order[CHOOSE i \in 1..3 : Order[i] \in S /\ \A j \in 1..(i - 1) : Order[j] \notin S]
FirstPair(S) ==
  LET a == FirstOf({At(p) : p \in S}) IN IF <<"x", a>> \in S THEN <<"x", a>> ELSE <<"z", a>>

AtRest == /\ pc = "idle" /\ acc = {} /\ skip = {} /\ obs = Every(0) /\ seenKey = [a \in Accounts |-> FALSE]
          /\ todo = {} /\ cur = None /\ read = {} /\ again = FALSE
Rest == /\ pc' = "idle" /\ acc' = {} /\ skip' = {} /\ obs' = Every(0) /\ seenKey' = [a \in Accounts |-> FALSE]
        /\ todo' = {} /\ cur' = None /\ read' = {} /\ again' = FALSE

OfFolder(a) == {p \in Pairs : At(p) = a}

(* x stands in one account alone; a person removed it in the other, and Kage noted that. *)
Later1 ==
  \E holder \in {"main", "a"} :
    LET gone == IF holder = "main" THEN "a" ELSE "main" IN
    /\ listed = {"main", "a"} /\ added = FALSE /\ away = {} /\ taken = {} /\ wish = {<<"x", gone>>}
    /\ writing = {} /\ adding = {} /\ before = Every(0) /\ known = listed
    /\ disk = [Every(0) EXCEPT ![<<"x", holder>>] = 3] /\ keyed = [a \in Accounts |-> a # Later]
    /\ agreed = [s \in Servers |-> IF s = "x" THEN 1 ELSE 0]
    /\ lastRead = [Every(U) EXCEPT ![<<"x", holder>>] = 3, ![<<"x", gone>>] = 0]
    /\ given = [Every(0) EXCEPT ![<<"x", holder>>] = 1]
(* A person edited x in main. Kage took it out of a and is owing it there, or was stopped in the add. Then a's folder went. *)
Later2 ==
  \E was \in {1, 3}, began \in BOOLEAN, landed \in BOOLEAN :
    /\ landed => began
    /\ listed = {"main", "a"} /\ added = FALSE /\ away = {"a"} /\ wish = {} /\ known = listed
    /\ writing = {<<"x", "a">>} /\ adding = IF began THEN {<<"x", "a">>} ELSE {}
    /\ before = [Every(0) EXCEPT ![<<"x", "a">>] = was]
    /\ taken = IF landed THEN {} ELSE {<<"x", "a">>}
    /\ disk = [Every(0) EXCEPT ![<<"x", "main">>] = 2, ![<<"x", "a">>] = IF landed THEN 4 ELSE 0]
    /\ keyed = [a \in Accounts |-> a # Later]
    /\ agreed = [s \in Servers |-> IF s = "x" THEN 2 ELSE 0]
    /\ \E last \in {U, was} : lastRead = [Every(U) EXCEPT ![<<"x", "main">>] = 2, ![<<"x", "a">>] = last]
    /\ given = [Every(0) EXCEPT ![<<"x", "main">>] = 2]
(* x is noted gone in a. Kage was stopped in its add to the new account, whose folder then went. *)
Later3 ==
  \E landed \in BOOLEAN :
    /\ listed = Accounts /\ added = TRUE /\ away = {Later} /\ taken = {} /\ wish = {<<"x", "a">>} /\ known = listed
    /\ writing = {<<"x", Later>>} /\ adding = writing /\ before = Every(0)
    /\ disk = [Every(0) EXCEPT ![<<"x", "main">>] = 1, ![<<"x", Later>>] = IF landed THEN 3 ELSE 0]
    /\ keyed = [a \in Accounts |-> a # Later \/ landed]
    /\ agreed = [s \in Servers |-> IF s = "x" THEN 1 ELSE 0]
    /\ lastRead = [Every(U) EXCEPT ![<<"x", "main">>] = 1, ![<<"x", "a">>] = 0]
    /\ given = [Every(0) EXCEPT ![<<"x", "main">>] = 1]

Init ==
  /\ AtRest /\ events = 0 /\ stops = 0 /\ late = NoLate /\ stray = {} /\ missed = {} /\ lateGone = {} /\ passed = FALSE
  /\ emptied = {} /\ seenEmptied = {} /\ due = {} /\ sure = {} /\ passes = 0 /\ seenFresh = {} /\ bad \in {{}, {2}}
  /\ refused = Every(0) /\ aim = Every(0) /\ fresh = {} /\ touched = {} /\ clean = FALSE /\ calm = 0 /\ wrong = {} /\ seen = {}
  /\ IF Start = "later" THEN Later1 \/ Later2 \/ Later3
     ELSE /\ listed = {"main", "a"} /\ added = FALSE /\ away = {} /\ taken = {} /\ wish = {}
          /\ writing = {} /\ adding = {} /\ before = Every(0)
          /\ \/ (* everything synced: main wrote x, a has Claude Code's copy *)
                /\ disk = [p \in Pairs |-> IF p = <<"x", "main">> THEN 1 ELSE IF p = <<"x", "a">> THEN 3 ELSE 0]
                /\ keyed = [a \in Accounts |-> a # Later]
                /\ agreed = [s \in Servers |-> IF s = "x" THEN 1 ELSE 0]
                /\ lastRead = [p \in Pairs |-> IF disk[p] = 0 THEN U ELSE disk[p]]
                /\ given = [p \in Pairs |-> IF disk[p] = 0 THEN 0 ELSE 1]
                /\ known = {"main", "a"}
             \/ (* the first launch *)
                /\ \E m \in {0, 1, 3}, w \in {0, 1, 2, 3} :
                     disk = [p \in Pairs |-> IF p = <<"x", "main">> THEN m ELSE IF p = <<"x", "a">> THEN w ELSE 0]
                /\ keyed = [a \in Accounts |-> disk[<<"x", a>>] # 0]
                /\ agreed = [s \in Servers |-> IF Design = "today" THEN U ELSE 0]
                /\ lastRead = Every(U) /\ given = Every(0) /\ known = {}

-----------------------------------------------------------------------------
(* What a person does, at any moment. *)

Event == /\ events < MaxEvents /\ events' = events + 1 /\ clean' = FALSE /\ calm' = 0
         /\ UNCHANGED <<record, sync, again, late, stops, seenFresh, bad, wrong>>

(* What the running sync has read counts for it, whatever a person does there afterwards. *)
Unread(S, P) == S \ {p \in P : At(p) \notin read}
Forget(P) == missed' = missed \ P /\ lateGone' = lateGone \ P /\ stray' = Unread(stray, P)

SetServer(p, v) ==
  /\ Event /\ At(p) \in listed \ away /\ disk[p] # v
  /\ disk' = [disk EXCEPT ![p] = v] /\ keyed' = [keyed EXCEPT ![At(p)] = TRUE]
  /\ stray' = Unread(stray, {p}) /\ missed' = missed \ {p} /\ lateGone' = Unread(lateGone, {p})
  /\ fresh' = fresh \cup {p} /\ wish' = wish \ {p} /\ taken' = taken \ {p}
  /\ UNCHANGED <<listed, added, away, touched>>

AddBegan(a) == adding \cap OfFolder(a) # {}

(* The wish that it stays gone counts when Kage had seen the server there and isn't writing. *)
RemoveServer(p) ==
  /\ Event /\ At(p) \in listed \ away /\ disk[p] # 0
  /\ disk' = [disk EXCEPT ![p] = 0]
  /\ wish' = IF pc = "idle" /\ p \notin writing /\ ~AddBegan(At(p)) /\ At(p) \in known /\ lastRead[p] \in 1..4 /\ late = NoLate
             THEN wish \cup {p} ELSE wish
  /\ Forget({p}) /\ fresh' = fresh \ {p} /\ touched' = touched \cup {p}
  /\ UNCHANGED <<keyed, listed, added, away, taken>>

FolderAnew(a) ==
  /\ Event /\ a \in listed \ away /\ keyed[a]
  /\ disk' = [p \in Pairs |-> IF At(p) = a THEN 0 ELSE disk[p]] /\ keyed' = [keyed EXCEPT ![a] = FALSE]
  /\ fresh' = fresh \ OfFolder(a) /\ wish' = wish \ OfFolder(a) /\ touched' = touched \cup OfFolder(a)
  /\ taken' = taken \ OfFolder(a) /\ Forget(OfFolder(a))
  /\ UNCHANGED <<listed, added, away>>

AddAccount(v) ==
  /\ Event /\ ~added /\ added' = TRUE /\ listed' = listed \cup {Later}
  /\ disk' = [disk EXCEPT ![<<"x", Later>>] = v] /\ keyed' = [keyed EXCEPT ![Later] = v # 0]
  /\ UNCHANGED <<away, fresh, wish, touched, taken, lates>>

RemoveAccount(a) ==
  /\ Event /\ a \in listed \ {"main"} /\ listed' = listed \ {a} /\ away' = away \ {a}
  /\ UNCHANGED <<disk, keyed, added, fresh, wish, touched, taken, lates>>

(* Between two syncs: Kage looks at every folder right before it reads. *)
FolderAway(a) ==
  /\ Event /\ Design = "own" /\ pc = "idle" /\ away = {} /\ a \in listed \ {"main"} /\ away' = {a}
  /\ UNCHANGED <<disk, keyed, listed, added, fresh, wish, touched, taken, lates>>
FolderBack(a) ==
  /\ Event /\ a \in away /\ away' = away \ {a}
  /\ UNCHANGED <<disk, keyed, listed, added, fresh, wish, touched, taken, lates>>

Person == \/ \E p \in Pairs : \E v \in Values(p[1]) : SetServer(p, v)
          \/ \E p \in Pairs : p[1] = "x" /\ RemoveServer(p)
          \/ \E a \in Accounts : FolderAnew(a) \/ RemoveAccount(a) \/ FolderAway(a) \/ FolderBack(a)
          \/ \E v \in 0..1 : AddAccount(v)

-----------------------------------------------------------------------------
(* Kage's sync, one step at a time. *)

Kage == UNCHANGED <<events, listed, added, away, bad>>
NoStop == UNCHANGED stops

Begin ==
  /\ UNCHANGED again
  /\ Kage /\ NoStop /\ pc = "idle" /\ calm < 2
  /\ pc' = "read" /\ acc' = listed \ away /\ skip' = listed \cap away /\ clean' = (late = NoLate) /\ seenFresh' = {}
  /\ UNCHANGED <<lates, disk, keyed, record, obs, seenKey, todo, cur, read, late, taken, wish, fresh, touched, calm, wrong>>

Read ==
  /\ UNCHANGED again
  /\ Kage /\ NoStop /\ pc = "read" /\ read # acc
  /\ LET a == FirstOf(acc \ read) IN
       /\ obs' = [p \in Pairs |-> IF At(p) = a THEN disk[p] ELSE obs[p]]
       /\ seenKey' = [seenKey EXCEPT ![a] = keyed[a]] /\ read' = read \cup {a}
       /\ seenFresh' = seenFresh \cup {p \in fresh : At(p) = a}
  /\ UNCHANGED <<lates, disk, keyed, record, pc, acc, skip, todo, cur, late, ghosts, wrong>>

(* lastRead 11 to 14: 1 to 4 was there when Kage looked last, right before or after a write of its own, or was missing
   then after it had been read. The next read decides: there, it is an edit; missing, it is owed. *)
WasRead(v) == v \in 1..4 \/ v \in 11..14
(* The settings a write began for. Those agreed can change while the account is away. *)
Aim(p) == IF aim[p] # 0 THEN aim[p] ELSE agreed[p[1]]
IsKnown(a) == a \in known /\ seenKey[a]
IsOwn(p) == p \in writing /\ (obs[p] \in {Aim(p), Saved(Aim(p))} \/ (p \in adding /\ before[p] # 0 /\ obs[p] = Saved(before[p])))
Edited(p) == IsKnown(At(p)) /\ obs[p] # 0 /\ obs[p] # lastRead[p] /\ ~IsOwn(p)
(* For AnEditIsKept alone: it must not depend on what the design takes for an edit. *)
FoundAtALook(p) == IsKnown(At(p)) /\ obs[p] # 0 /\ lastRead[p] \in 11..14 /\ ~IsOwn(p)
(* Kage was stopped in an add there: its own add may have brought the key back in a folder made anew. *)
Unsure(p) == lastRead[p] \in 11..14 \/ (AddBegan(At(p)) /\ lastRead[p] \in 1..4)
Gone(p) == IsKnown(At(p)) /\ obs[p] = 0 /\ lastRead[p] # U /\ p \notin writing /\ ~Unsure(p)
Owed(p) == obs[p] = 0 /\ (p \in writing \/ Unsure(p) \/ (At(p) \in known /\ ~seenKey[At(p)] /\ WasRead(lastRead[p])))

Of(s, Is(_)) == {a \in acc : Is(<<s, a>>)}
Holds(p) == obs[p] # 0
Valued(s, S) == obs[<<s, FirstOf(S)>>]

(* Settings that every account still having the server refuses are nobody's: the first of them gives its own. *)
Kept(s) ==
  IF agreed[s] \in 1..4 /\ (Of(s, Holds) = {} \/ \E a \in Of(s, Holds) : refused[<<s, a>>] # agreed[s])
  THEN agreed[s] ELSE IF Of(s, Holds) = {} THEN 0 ELSE Valued(s, Of(s, Holds))
(* What Kage's own file says of an account that is away: read there, or being written there. *)
RecordedAway(s) == \E a \in skip : WasRead(lastRead[<<s, a>>]) \/ <<s, a>> \in writing
(* An account that is away still has what Kage last read there. *)
HeldAway(s) == RecordedAway(s)
OwnGoal(s) ==
  IF Of(s, Edited) # {} THEN Valued(s, Of(s, Edited))
  ELSE IF Of(s, Holds) \cup Of(s, Owed) # {} \/ HeldAway(s) THEN Kept(s) ELSE 0
GuessedGoal(s) == IF Of(s, Edited) = {} /\ Of(s, Gone) # {} THEN 0 ELSE OwnGoal(s)
TodaysGoal(s) ==
  LET changed == {a \in acc : obs[<<s, a>>] # agreed[s]} IN
  IF agreed[s] = U THEN IF Of(s, Holds) # {} THEN Valued(s, Of(s, Holds)) ELSE 0
  ELSE IF changed # {} THEN Valued(s, changed) ELSE agreed[s]
Goal(s) == CASE Design = "own" -> OwnGoal(s) [] Design = "guess" -> GuessedGoal(s) [] OTHER -> TodaysGoal(s)

Fits(p, goal) ==
  \/ obs[p] = goal
  \/ Design # "today" /\ obs[p] # 0
     /\ ((IsKnown(At(p)) /\ obs[p] = lastRead[p] /\ given[p] = goal) \/ (IsOwn(p) /\ agreed[p[1]] = goal))
IsRefused(p, goal) == refused[p] = goal /\ goal # 0 /\ ~Edited(p)
Needs(p, goal) ==
  /\ At(p) \in acc /\ ~(Design = "own" /\ Gone(p) /\ goal # 0)
  /\ \/ Design = "own" /\ p \in writing /\ goal # 0
     \/ ~Fits(p, goal) /\ ~IsRefused(p, goal)

(* One save of Kage's own file, before anything is written to an account. *)
Plan ==
  /\ UNCHANGED again
  /\ Kage /\ NoStop /\ pc = "read" /\ read = acc /\ pc' = "next"
  /\ LET goal == [s \in Servers |-> Goal(s)]
         need == {p \in Pairs : Needs(p, goal[p[1]])}
         isAway(p) == At(p) \in skip
         isUp(p) == At(p) \in acc /\ goal[p[1]] # 0
     IN
     /\ todo' = need
     /\ agreed' = goal
     /\ IF Design = "today" THEN UNCHANGED <<lastRead, given, writing, known, aim, before, refused, adding>>
        ELSE /\ known' = acc \cup (known \cap skip) /\ writing' = need \cup {p \in writing : isAway(p)}
             /\ adding' = {p \in adding : isAway(p)}
             /\ aim' = [p \in Pairs |-> IF isAway(p) /\ p \in writing THEN Aim(p) ELSE 0]
             /\ lastRead' = [p \in Pairs |->
                  IF isAway(p) THEN lastRead[p] ELSE IF ~isUp(p) THEN U ELSE IF obs[p] # 0 THEN obs[p] ELSE IF Gone(p) THEN 0 ELSE U]
             /\ given' = [p \in Pairs |-> IF isAway(p) THEN given[p] ELSE IF isUp(p) /\ obs[p] # 0 /\ p \notin need THEN goal[p[1]] ELSE 0]
             /\ before' = [p \in Pairs |-> IF p \in need \/ isAway(p) THEN before[p] ELSE 0]
             /\ refused' = [p \in Pairs |-> IF isAway(p) \/ (At(p) \in acc /\ IsRefused(p, goal[p[1]])) THEN refused[p] ELSE 0]
     /\ fresh' = {p \in fresh : At(p) \notin acc \/ obs[p] # disk[p]}
     (* contract.md, R2: in no account as far as Kage knows, x is forgotten with every note; added again, it is new. *)
     /\ wish' = {p \in wish : goal[p[1]] # 0 \/ RecordedAway(p[1])}
     /\ touched' = {p \in touched : At(p) \notin acc \/ obs[p] = 0 \/ disk[p] = 0}
     /\ lateGone' = {p \in lateGone : At(p) \notin acc \/ obs[p] = 0 \/ disk[p] = 0}
     /\ wrong' = wrong
          \cup (IF \E p \in fresh : (Edited(p) \/ FoundAtALook(p)) /\ obs[p] = disk[p] /\ ~\E q \in seenFresh \cup stray : q[1] = p[1] /\ goal[p[1]] = obs[q]
                THEN {"an edit lost"} ELSE {})
          \cup (IF \E p \in need \ writing : IsKnown(At(p)) /\ obs[p] \in {1, 2} /\ obs[p] = lastRead[p]
                                          /\ (Design = "today" \/ given[p] = obs[p])
                                          /\ goal[p[1]] = Saved(obs[p])
                                          /\ ~\E q \in stray : q[1] = p[1] /\ goal[p[1]] = obs[q]
                THEN {"replaced by its own copy"} ELSE {})
          \cup (IF \E p \in Pairs : At(p) \in acc \cap known /\ WasRead(lastRead[p]) /\ obs[p] = 0
                                 /\ p \notin need \cup touched \cup lateGone
                THEN {"left out without a person"} ELSE {})
          \cup (IF \E p \in Pairs : /\ At(p) \in acc /\ ~seenKey[At(p)] /\ p \notin need /\ ~IsRefused(p, goal[p[1]])
                                 /\ \E q \in Pairs : q[1] = p[1] /\ At(q) \in acc /\ obs[q] # 0
                THEN {"a folder left without"} ELSE {})
          \cup (IF \E p \in seenEmptied : At(p) \in acc /\ Gone(p) /\ lastRead[p] # 0 /\ goal[p[1]] # 0
                THEN {"a folder left without"} ELSE {})
          \cup (IF clean /\ calm >= 1 /\ need # {} THEN {"written again"} ELSE {})
  /\ UNCHANGED <<disk, keyed, acc, skip, obs, seenKey, cur, read, late, missed, stray, seenFresh, taken, clean, calm>>

Next1 ==
  /\ UNCHANGED again
  /\ Kage /\ NoStop /\ pc = "next" /\ todo # {}
  /\ cur' = FirstPair(todo) /\ todo' = todo \ {FirstPair(todo)} /\ pc' = "try"
  /\ UNCHANGED <<disk, keyed, record, acc, skip, obs, seenKey, read, late, lates, seenFresh, ghosts, wrong>>

Target == agreed[cur[1]]
(* What the running sync read there and is missing now went in these seconds: not taken for gone. *)
Missing(p) == Design = "own" /\ At(p) = At(cur) /\ p # cur /\ disk[p] = 0 /\ lastRead[p] \in 1..4
(* What was noted gone there and stands there again: the note ends. *)
Back(p) == Design = "own" /\ At(p) = At(cur) /\ p # cur /\ disk[p] # 0 /\ lastRead[p] = 0
(* What the look found, for the next read. A write under way there, or settings refused there, decide by themselves. *)
Undecided(p, v) == IF p \in writing \/ refused[p] # 0 THEN U ELSE v + 10
SeenNow == [p \in Pairs |-> IF Missing(p) THEN Undecided(p, lastRead[p]) ELSE IF Back(p) THEN Undecided(p, disk[p]) ELSE lastRead[p]]
PutBack ==
  /\ disk' = [disk EXCEPT ![cur] = Saved(before[cur])] /\ keyed' = [keyed EXCEPT ![At(cur)] = TRUE]
  /\ taken' = taken \ {cur} /\ missed' = missed \ {cur}
  /\ lastRead' = [SeenNow EXCEPT ![cur] = Saved(before[cur])]
Settle(v) ==
  IF Design = "today" THEN UNCHANGED record
  ELSE /\ lastRead' = [SeenNow EXCEPT ![cur] = v] /\ given' = [given EXCEPT ![cur] = IF v \in 1..4 THEN Target ELSE 0]
       /\ writing' = writing \ {cur} /\ before' = [before EXCEPT ![cur] = 0] /\ adding' = adding \ {cur} /\ UNCHANGED <<agreed, known, aim, refused>>

(* Settings the account doesn't have yet are tried in an empty folder first. What the trial refuses is never written; a server a stopped
   replacement took out gets its settings before back. *)
Try ==
  /\ Kage /\ NoStop /\ pc = "try"
  /\ IF Design # "own" \/ Target \notin bad \/ obs[cur] \in {Target, Saved(Target)} THEN pc' = "look" /\ UNCHANGED <<disk, keyed, taken, record, missed, again>>
     ELSE /\ pc' = "next" /\ adding' = adding \ {cur} /\ UNCHANGED <<agreed, known, aim, given>>
          /\ refused' = [refused EXCEPT ![cur] = Target] /\ again' = TRUE
          /\ writing' = writing \ {cur} /\ before' = [before EXCEPT ![cur] = 0]
          /\ IF disk[cur] = 0 /\ before[cur] # 0
             THEN PutBack ELSE lastRead' = SeenNow /\ UNCHANGED <<disk, keyed, taken, missed>>
  /\ UNCHANGED <<acc, skip, obs, seenKey, todo, cur, read, late, lateGone, stray, seenFresh, wish, fresh, touched, clean, calm, wrong>>

(* Written down before the add, in the save that is there anyway. *)
Begun == adding' = IF Design = "own" THEN adding \cup {cur} ELSE adding
(* The account is read again. What was there is kept before it is taken out. *)
LookAgain ==
  /\ UNCHANGED again
  /\ Kage /\ NoStop /\ pc = "look"
  /\ LET d == disk[cur] IN
     IF Design = "today"
     THEN pc' = (IF obs[cur] = 0 THEN "add" ELSE "remove") /\ UNCHANGED record
     ELSE IF Target # 0 /\ d \in {Target, Saved(Target)} THEN pc' = "next" /\ Settle(d)
     ELSE IF d = 0
     THEN pc' = "add" /\ Begun /\ lastRead' = SeenNow /\ UNCHANGED <<agreed, given, writing, known, aim, before, refused>>
     ELSE IF d = obs[cur]
     THEN /\ pc' = "remove" /\ Begun /\ before' = [before EXCEPT ![cur] = d]
          /\ lastRead' = SeenNow /\ UNCHANGED <<agreed, given, writing, known, aim, refused>>
     ELSE /\ pc' = "next" /\ writing' = writing \ {cur} /\ before' = [before EXCEPT ![cur] = 0]
          /\ lastRead' = [SeenNow EXCEPT ![cur] = IF Design = "own" THEN d + 10 ELSE @]
          /\ UNCHANGED <<agreed, given, known, aim, refused, adding>>
  /\ wrong' = wrong
       \cup (IF pc' = "remove" /\ disk[cur] # obs[cur] THEN {"a change written over"} ELSE {})
       \cup (IF \E p \in Pairs : Back(p) /\ lastRead'[p] = 0 THEN {"read and still noted gone"} ELSE {})
  /\ UNCHANGED <<disk, keyed, acc, skip, obs, seenKey, todo, cur, read, late, lates, seenFresh, ghosts>>

Remove ==
  /\ UNCHANGED again
  /\ Kage /\ NoStop /\ pc = "remove" /\ pc' = "add"
  /\ disk' = [disk EXCEPT ![cur] = 0]
  /\ taken' = IF disk[cur] # 0 THEN taken \cup {cur} ELSE taken
  /\ UNCHANGED <<keyed, record, acc, skip, obs, seenKey, todo, cur, read, late, lates, seenFresh, wish, fresh, touched, clean, calm, wrong>>

(* add-json refuses a name that is there: the sync ends with an error. *)
Add ==
  /\ Kage /\ NoStop /\ pc = "add"
  /\ IF Target = 0
     THEN /\ pc' = "next" /\ Settle(U)
          /\ UNCHANGED <<disk, keyed, taken, missed, wrong, acc, skip, obs, seenKey, todo, cur, read, again, clean, calm, seenFresh>>
     ELSE IF disk[cur] # 0
     THEN Rest /\ seenFresh' = {} /\ clean' = FALSE /\ calm' = 0 /\ UNCHANGED <<disk, keyed, taken, missed, wrong, record>>
     ELSE /\ pc' = "confirm" /\ UNCHANGED <<record, acc, skip, obs, seenKey, todo, cur, read, again, clean, calm, seenFresh>>
          /\ disk' = [disk EXCEPT ![cur] = Saved(Target)] /\ keyed' = [keyed EXCEPT ![At(cur)] = TRUE]
          /\ taken' = taken \ {cur} /\ missed' = missed \ {cur}
          /\ wrong' = IF cur \in wish THEN wrong \cup {"came back"} ELSE wrong
  /\ UNCHANGED <<late, lateGone, stray, wish, fresh, touched>>

(* The account refuses what the trial took. The settings before go back; when it refuses those too, or there are
   none, the server stays owed. The servers after it are still written. *)
Refuse ==
  /\ UNCHANGED again
  /\ Kage /\ pc = "add" /\ Target # 0 /\ disk[cur] = 0 /\ stops < MaxStops /\ stops' = stops + 1
  /\ pc' = "next" /\ clean' = FALSE /\ calm' = 0
  /\ \/ /\ before[cur] # 0 /\ PutBack /\ refused' = [refused EXCEPT ![cur] = Target]
        /\ writing' = writing \ {cur} /\ before' = [before EXCEPT ![cur] = 0] /\ adding' = adding \ {cur} /\ UNCHANGED <<agreed, given, known, aim>>
        /\ wrong' = IF disk'[cur] = 0 THEN wrong \cup {"refused and left without"} ELSE wrong
     \/ adding' = adding \ {cur} /\ lastRead' = SeenNow
        /\ UNCHANGED <<disk, keyed, taken, missed, agreed, given, writing, known, aim, before, refused, wrong>>
  /\ UNCHANGED <<acc, skip, obs, seenKey, todo, cur, read, late, lateGone, stray, seenFresh, wish, fresh, touched>>

(* Kage writes down what stands there after its own add. *)
Confirm ==
  /\ UNCHANGED again
  /\ Kage /\ NoStop /\ pc = "confirm" /\ pc' = "next"
  /\ IF disk[cur] = 0 THEN lastRead' = SeenNow /\ adding' = adding \ {cur} /\ UNCHANGED <<agreed, given, writing, known, aim, before, refused>>
     ELSE IF disk[cur] = Saved(Target) THEN Settle(disk[cur]) ELSE Settle(IF Design = "own" THEN disk[cur] + 10 ELSE U)
  /\ UNCHANGED <<disk, keyed, acc, skip, obs, seenKey, todo, cur, read, late, lates, seenFresh, ghosts, wrong>>

Done ==
  /\ Kage /\ NoStop /\ pc = "next" /\ todo = {} /\ Rest /\ seenFresh' = {}
  /\ calm' = IF clean THEN calm + 1 ELSE calm
  /\ ~again
  /\ wrong' = IF /\ clean /\ Design = "own"
                 /\ \E p \in Pairs :
                      LET goal == agreed[p[1]] IN
                      /\ At(p) \in acc /\ goal # 0 /\ lastRead[p] # 0
                      /\ \/ disk[p] = 0 /\ refused[p] # goal
                         \/ disk[p] # 0 /\ (disk[p] # lastRead[p] \/ goal \notin {given[p], refused[p]})
              THEN wrong \cup {"accounts differ"} ELSE wrong
  /\ stray' = {p \in stray : At(p) \notin acc \/ lastRead[p] # disk[p]}
  /\ UNCHANGED <<disk, keyed, record, late, missed, lateGone, taken, wish, fresh, touched, clean>>

PassAgain ==
  /\ Kage /\ NoStop /\ pc = "next" /\ todo = {} /\ again /\ again' = FALSE
  /\ pc' = "read" /\ read' = {} /\ cur' = None /\ obs' = Every(0) /\ seenKey' = [a \in Accounts |-> FALSE]
  /\ acc' = (acc \cup skip) \ away /\ skip' = (acc \cup skip) \cap away
  /\ UNCHANGED <<disk, keyed, record, todo, late, lates, seenFresh, ghosts, wrong>>

(* Kage quits, crashes or fails at any point; only its files and the accounts remain, and perhaps a command of
   its own that is still running. *)
Stop ==
  /\ pc # "idle" /\ stops < MaxStops /\ stops' = stops + 1
  /\ Rest /\ seenFresh' = {} /\ calm' = 0 /\ clean' = FALSE
  /\ \/ UNCHANGED late
     \/ late = NoLate /\ pc = "remove" /\ late' = <<"remove", cur, 0>>
     \/ late = NoLate /\ pc = "add" /\ Target # 0 /\ late' = <<"add", cur, Saved(Target)>>
  /\ UNCHANGED <<world, record, events, lates, bad, taken, wish, fresh, touched, wrong>>

(* The same, right after the settings before were put back and before that is written down. *)
StopInPutBack ==
  /\ Design = "own" /\ pc \in {"try", "add"} /\ stops < MaxStops /\ stops' = stops + 1 /\ disk[cur] = 0 /\ before[cur] # 0
  /\ IF pc = "try" THEN Target \in bad /\ obs[cur] \notin {Target, Saved(Target)} ELSE Target # 0
  /\ disk' = [disk EXCEPT ![cur] = Saved(before[cur])] /\ keyed' = [keyed EXCEPT ![At(cur)] = TRUE]
  /\ taken' = taken \ {cur} /\ missed' = missed \ {cur} /\ adding' = adding \cup {cur}
  /\ Rest /\ seenFresh' = {} /\ calm' = 0 /\ clean' = FALSE
  /\ UNCHANGED <<listed, added, away, agreed, lastRead, given, writing, known, aim, before, refused, late, events, lateGone, stray,
                 bad, wish, fresh, touched, wrong>>

(* contract.md, R1: a mcp remove that ends after the next Kage has looked at that account again to write to it
   leaves the server gone there (lateGone). Before that look it has to come back (missed).
   contract.md, Not verified: a mcp add-json that ends after the next sync has read counts as an edit (stray). *)
Lands ==
  /\ UNCHANGED again
  /\ late # NoLate /\ late' = NoLate /\ clean' = FALSE /\ calm' = 0
  /\ LET p == late[2] IN
     IF At(p) \in away THEN UNCHANGED <<disk, keyed, taken, missed, lateGone, stray>>
     ELSE IF late[1] = "remove"
     THEN /\ disk' = [disk EXCEPT ![p] = 0]
          /\ missed' = IF disk[p] # 0 /\ ~passed THEN missed \cup {p} ELSE missed
          /\ lateGone' = IF disk[p] # 0 /\ passed THEN lateGone \cup {p} ELSE lateGone
          /\ UNCHANGED <<keyed, taken, stray>>
     ELSE /\ disk' = IF disk[p] = 0 THEN [disk EXCEPT ![p] = late[3]] ELSE disk
          /\ keyed' = IF disk[p] = 0 THEN [keyed EXCEPT ![At(p)] = TRUE] ELSE keyed
          /\ taken' = taken \ {p} /\ UNCHANGED <<missed, lateGone>>
          /\ stray' = IF disk[p] = 0 THEN stray \cup {p} ELSE stray
  /\ UNCHANGED <<listed, added, away, record, sync, events, stops, seenFresh, bad, wish, fresh, touched, wrong>>

Step == \/ Person \/ Begin \/ Read \/ Plan \/ Next1 \/ Try \/ LookAgain \/ Remove \/ Add \/ Refuse \/ Confirm \/ Done \/ PassAgain
        \/ Stop \/ StopInPutBack \/ Lands
IsDone == pc = "next" /\ pc' = "idle" /\ stops' = stops
(* When the sync begins, Kage's note says the server is gone there. Kage hasn't read it there since, or the note
   would be another, and it can't see that the folder was made anew, because the key is there. *)
StaysGone(p) == Design = "own" /\ lastRead[p] = 0 /\ keyed[At(p)]
(* hopeless: Kage forgets a server nobody has any more, and this account refused its last settings (R2, R4). *)
(* contract.md, Not verified: a server added in a folder made anew before Kage's next sync brings the key back.
   A late command of Kage, or its own add right before a stop, is such an addition too. *)
Emptied ==
  LET anew == {p \in Pairs : keyed[At(p)] /\ ~keyed'[At(p)] /\ disk[p] # 0}
      others == {p \in Pairs : ~keyed[At(p)] /\ keyed'[At(p)] /\ (events' # events \/ late' # late)}
      hopeless == {p \in due : pc = "read" /\ pc' = "next" /\ agreed'[p[1]] = 0 /\ agreed[p[1]] # 0
                                 /\ refused[p] = agreed[p[1]]}
      landed == {p \in Pairs : late' # late /\ disk'[p] # disk[p]}
  IN
  /\ seenEmptied' = IF (pc' # "read") \/ (read' = {}) THEN {}
                    ELSE seenEmptied \cup {p \in emptied : At(p) \in read' \ read}
  /\ LET person == {p \in Pairs : events' # events /\ disk'[p] # disk[p]}
         from == IF pc = "idle" /\ pc' = "read" THEN due \cup {p \in emptied : agreed[p[1]] # 0 /\ ~StaysGone(p)} ELSE due IN
     /\ due' = IF IsDone THEN {} ELSE from \ (person \cup others \cup landed \cup hopeless)
     /\ sure' = {p \in due' : p \in sure \/ (pc = "idle" /\ (WasRead(lastRead[p]) \/ p \in seen))}
  /\ emptied' = {p \in (emptied \cup anew) \ others : disk'[p] = 0}
  /\ seen' = {p \in Pairs : (p \in seen \/ WasRead(lastRead'[p])) /\ (disk'[p] # 0 \/ p \in emptied')}
Next ==
  /\ Step /\ Emptied
  /\ passes' = IF pc' = "idle" THEN 0 ELSE IF again /\ ~again' THEN passes + 1 ELSE passes
  /\ passed' = (late' # NoLate /\ (passed \/ (late[1] = "remove" /\ late[2] \in writing /\ late[2] \notin writing')))
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* The first five are about the commands Kage runs; a server it took out is back or written down as owed. *)
OnlyReplacements ==
  \A p \in taken : At(p) \notin listed \/ (Design # "today" /\ agreed[p[1]] # 0 /\ p \in writing /\ before[p] # 0)
LateRemoveIsMended == Design = "own" => \A p \in missed : At(p) \notin listed \/ p \in writing \/ disk[p] # 0
GoneStaysGone == "came back" \notin wrong
NoOwnCopy == "replaced by its own copy" \notin wrong
AnEditIsKept == "an edit lost" \notin wrong
LeftOutOnlyByAPerson == "left out without a person" \notin wrong
FoldersAreFilled == "a folder left without" \notin wrong
ReadEndsTheNote == "read and still noted gone" \notin wrong
NoChangeWrittenOver == "a change written over" \notin wrong
(* In Kage's file 11..14 is a mark in lastRead without one in given, and with neither a write under way nor a refusal.
   So no other step may leave that pair, and a look none that is told apart by the other two. *)
OnlyALookLeavesItOpen ==
  Design = "own" => \A p \in Pairs :
    /\ lastRead[p] \in 1..4 => given[p] # 0 \/ p \in writing \/ refused[p] # 0
    /\ lastRead[p] \in 11..14 => p \notin writing /\ refused[p] = 0
(* The next sync that ends brings back what a folder made anew had, also when the sync before had read the folder first. *)
NextSyncFills ==
  [][IsDone => \A p \in due : \/ disk[p] # 0 \/ At(p) \notin acc \/ p \in writing
                               \/ IF agreed[p[1]] = 0 THEN p \notin sure ELSE refused[p] = agreed[p[1]]]_vars
(* Every further pass comes from a new refusal: at most one for each account, and one more. *)
EverySyncEnds == passes <= 4
RefusedPutsBack == "refused and left without" \notin wrong
AllHaveThem == "accounts differ" \notin wrong
ThenQuiet == "written again" \notin wrong
=============================================================================
