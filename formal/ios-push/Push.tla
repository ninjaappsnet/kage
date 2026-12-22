---- MODULE Push ----
(* This Mac sends Claude's news to paired iPhones and iPads through Apple.
   Made before the code: contract ios-push-mac, R1; its design.md has the rest.
   One tab with Claude in it:
     claude     what Claude shows now. "quiet": working, idle, ended or started
                again. An error behaves like "done" here
     standing   the event Kage made of it, 0: none
     heard      the running Kage was told of it. Only then can the same report
                come again: where a tab changes between its live terminal and
                the watcher of a sleeping one. zmx replays no reports, so a
                Kage that starts hears nothing until Claude changes
     seen       the last report Kage judged
     answered   questions and permissions whose answer the running Kage saw. One
                answered while no Kage runs stays unknown and is sent after it starts
   The outbox:
     mem        who still waits for which event, as the running Kage holds it
     disk       the same in the outbox file, written in the same main-actor step
     reading    a finished turn whose text is still looked up, 2 seconds at most
     tried      sent at least once by the running Kage
     ended      registrations Apple ended that devices.json still may hold. Kept
                in the outbox file from the step that reads the answer, because
                devices.lock may be taken then
     reg        a device's registration in ~/.kage/devices.json, which the gate
                and "kage host device remove" write too, under devices.lock;
                0: none. Every registering makes a new one, also with the
                same token
     oneInstall both records are of one install of the app, so they register
                with one token: a device paired again with new keys whose old
                record is still there
     taken      records whose registration another record took over by
                registering with its token
     handed     deliveries handed to Apple, as event and record
     wire       requests Apple has not dealt with yet; they outlive Kage
     back       Apple's answers on their way; they end with the Kage that asked
     shown      notifications on a device by event and collapse id; Apple
                merges equal ids
     old        more than 10 minutes since the event, the Mac awake or asleep
     trouble    what went wrong or changed so far: requests and answers lost,
                late or refused, devices registered, turned off or removed,
                Kage quitting
   The waits after Apple said "try again":
     pausing    deliveries whose next try waits, Kage's pause or Apple's time
     applesTime of those, the ones waiting for a time Apple named
     owed       deliveries Apple asked to try again that no pause, no time of
                Apple's, no wake of the Mac and no network coming back has
                passed for yet
     owedApple  of those, the ones Apple named a time still ahead for. Waking,
                the network and a new key end a pause of Kage's, never Apple's
                time. A Kage that starts holds no pauses: it tries at once
   A request is awaited until its answer is in or 30 seconds are over, and
   heard while the Kage that sent it runs. n tells apart two requests that are
   otherwise the same. *)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS Devices, News, MaxEvents, MaxWaits, MaxRegs, MaxTrouble, MaxQuits, Guards

VARIABLES claude, standing, heard, seen, answered,
          mem, disk, busy, reading, tried, ended, targets, made, old, slept,
          reg, regs, removed, off, oneInstall, taken,
          wire, back, shown, running, quits, trouble, sent,
          forGood, saidGone, wrong, handed,
          pausing, applesTime, owed, owedApple

tab == <<claude, standing, heard, seen, answered>>
outbox == <<mem, disk, busy, reading, tried, ended>>
events == <<targets, made, old, slept>>
registry == <<reg, regs, removed, off, oneInstall, taken>>
apple == <<wire, back, shown>>
run == <<running, quits, trouble, sent>>
restOfRun == <<running, quits, sent>>
ghosts == <<forGood, saidGone, wrong, handed>>
waits == <<pausing, applesTime, owed, owedApple>>
vars == <<tab, outbox, events, registry, apple, run, ghosts, waits>>

Has(g) == g \in Guards
Events == 1..MaxEvents
Pairs == Events \X Devices
Symmetric == Permutations(Devices)
Questions == {"question", "permission"}

Init ==
  /\ claude = "quiet" /\ standing = 0 /\ heard = TRUE /\ seen = "quiet" /\ answered = {}
  /\ mem = {} /\ disk = {} /\ busy = {} /\ reading = {} /\ tried = {} /\ ended = {}
  /\ targets = {} /\ made = 0 /\ old = {} /\ slept = {}
  /\ oneInstall \in BOOLEAN
  /\ reg \in [Devices -> 0..1] /\ (oneInstall => \E d \in Devices : reg[d] = 0)
  /\ regs = reg /\ removed = {} /\ off = {} /\ taken = {}
  /\ wire = {} /\ back = {} /\ shown = {}
  /\ running = TRUE /\ quits = 0 /\ trouble = 0
  /\ sent = [p \in Pairs |-> 0]
  /\ forGood = {} /\ saidGone = {} /\ wrong = {} /\ handed = {}
  /\ pausing = {} /\ applesTime = {} /\ owed = {} /\ owedApple = {}

Troubled == trouble < MaxTrouble /\ trouble' = trouble + 1

(* Reports of the tab become events *)

\* The tab is followed until the last event the search has room for is answered.
Room == made < MaxEvents /\ Cardinality(targets) < MaxWaits

StateOf(report) == IF report \in Questions THEN "blocked" ELSE report
Same(a, b) == IF Has("wholeReport") THEN a = b ELSE StateOf(a) = StateOf(b)

StopAwaiting(gone, q) == IF q.p \in gone THEN [q EXCEPT !.awaited = FALSE] ELSE q

\* The question that stood is answered, and Kage is told.
Answered == IF claude \in Questions /\ standing # 0 THEN {standing} ELSE {}
Ended == IF Has("answerEndsIt") THEN {p \in mem : p[1] \in Answered} ELSE {}
Ends ==
  /\ answered' = answered \cup Answered
  /\ busy' = busy \ Ended
  /\ wire' = {StopAwaiting(Ended, q) : q \in wire}
  /\ back' = {[a EXCEPT !.q = StopAwaiting(Ended, a.q)] : a \in back}

\* One main-actor step: the report is judged, the devices are read, the event
\* gets its id and the file is written.
MakesEvent(report) ==
  LET e == made + 1
      for == {p \in {e} \X Devices : reg[p[2]] # 0}
  IN /\ made < MaxEvents /\ for # {} /\ Cardinality(targets \cup for) <= MaxWaits
     /\ made' = e /\ targets' = targets \cup for /\ standing' = e
     /\ mem' = (mem \ Ended) \cup for
     /\ disk' = (disk \ Ended) \cup (IF Has("storedFirst") \/ report # "done" THEN for ELSE {})
     /\ reading' = IF report = "done" THEN reading \cup {e} ELSE reading

MakesNone ==
  /\ standing' = 0 /\ mem' = mem \ Ended /\ disk' = disk \ Ended
  /\ UNCHANGED <<targets, made, reading>>

NobodyListens(report) ==
  /\ ~running /\ Room
  /\ claude' = report /\ standing' = 0 /\ heard' = FALSE
  /\ UNCHANGED <<seen, answered, outbox, events, registry, apple, run, ghosts, waits>>

\* onMac: the tab is on the Mac's screen. onPhone: a device has the tab open, as
\* far as the Mac can tell; its screen may have gone dark since.
\* limited: less than 3 seconds since the last one.
Reports(report) ==
  /\ running /\ report # claude /\ (Room \/ report = "quiet")
  /\ claude' = report /\ heard' = TRUE
  /\ \E onMac \in BOOLEAN,
        onPhone \in (IF Has("phoneDecides") THEN {FALSE} ELSE BOOLEAN),
        limited \in (IF Has("noInterval") THEN {FALSE} ELSE BOOLEAN) :
       LET isNews == report \in News
           makes == isNews /\ ~Same(report, seen) /\ ~onMac /\ ~onPhone /\ ~limited
           wanted == isNews /\ ~onMac /\ \E d \in Devices : reg[d] # 0
       IN /\ (~isNews => ~onMac /\ ~onPhone /\ ~limited)
          /\ IF makes /\ wanted THEN MakesEvent(report) ELSE MakesNone
          /\ wrong' = IF wanted /\ ~makes THEN wrong \cup {"missed"} ELSE wrong
          /\ seen' = IF onMac /\ ~Has("judgedWhenShown") THEN seen ELSE report
  /\ Ends
  /\ UNCHANGED <<tried, ended, old, slept, registry, shown, run, forGood, saidGone, handed, waits>>

\* The same report once more, the tab no longer on the Mac's screen.
ReportsAgain ==
  /\ running /\ heard /\ claude \in News /\ ~Same(claude, seen)
  /\ \E d \in Devices : reg[d] # 0
  /\ wrong' = wrong \cup {"twice"} /\ seen' = claude
  /\ UNCHANGED <<claude, standing, heard, answered, outbox, events, registry, apple, run, forGood, saidGone, handed,
                 waits>>

\* The text is found, or 2 seconds are over.
HasText(e) ==
  /\ running /\ e \in reading
  /\ reading' = reading \ {e}
  /\ disk' = IF Has("storedFirst") THEN disk ELSE disk \cup {p \in mem : p[1] = e}
  /\ UNCHANGED <<tab, mem, busy, tried, ended, events, registry, apple, run, ghosts, waits>>

(* Events go to Apple *)

CollapseId(p) ==
  IF ~Has("oneId") THEN sent[p] ELSE IF ~Has("idStored") THEN quits ELSE 0

Requests(p) == {q \in wire : q.p = p} \cup {a.q : a \in {b \in back : b.q.p = p}}
FreeNumber(p) == CHOOSE n \in 0..Cardinality(Requests(p)) :
  /\ \A q \in Requests(p) : q.n # n
  /\ \A m \in 0..(n - 1) : \E q \in Requests(p) : q.n = m

TooOld(e) == e \in old \ slept
Earlier(p) == {o \in mem : o[2] = p[2] /\ o[1] < p[1]}
Later(p) == {o \in tried : o[2] = p[2] /\ o[1] > p[1]}

\* One main-actor step while Kage holds devices.lock: store what Apple ended,
\* read the registration, check the age, hand the request to the system.
Send(p) ==
  /\ running /\ p \in mem /\ p \notin busy /\ p[1] \notin reading /\ p \notin pausing
  /\ Has("ageAtSend") => ~TooOld(p[1])
  /\ Has("readAtSend") => reg[p[2]] # 0
  /\ Has("goneFirst") => ended = {}
  /\ Has("inOrder") => \A o \in Earlier(p) : o \in tried \/ TooOld(o[1])
  /\ LET r == IF Has("readAtSend") THEN reg[p[2]] ELSE 1
     IN /\ wire' = wire \cup {[p |-> p, r |-> r, c |-> CollapseId(p), n |-> FreeNumber(p),
                             awaited |-> TRUE, heard |-> TRUE]}
        /\ wrong' = wrong
             \cup (IF p[2] \in removed THEN {"removed"} ELSE {})
             \cup (IF p[2] \in off THEN {"off"} ELSE {})
             \cup (IF <<p[2], r>> \in saidGone THEN {"gone"} ELSE {})
             \cup (IF p[1] \in old THEN {"old"} ELSE {})
             \cup (IF p \in forGood THEN {"for good"} ELSE {})
             \cup (IF p[1] \in answered THEN {"answered"} ELSE {})
             \cup (IF p \notin tried /\ Later(p) # {} THEN {"order"} ELSE {})
             \cup (IF p \in owed THEN {"no pause"} ELSE {})
             \cup (IF oneInstall /\ \E o \in handed : o[1] = p[1] /\ o[2] # p[2] THEN {"install twice"} ELSE {})
  /\ handed' = handed \cup {p}
  /\ busy' = busy \cup {p} /\ tried' = tried \cup {p}
  /\ sent' = IF Has("oneId") THEN sent ELSE [sent EXCEPT ![p] = @ + 1]
  /\ disk' = IF Has("keptUntilAnswered") THEN disk ELSE disk \ {p}
  /\ UNCHANGED <<tab, mem, reading, ended, events, registry, back, shown, running, quits, trouble,
                 forGood, saidGone, waits>>

Shows(q) == shown' = shown \cup {<<q.p, q.c>>}
Answers(q, kind) == back' = IF q.heard THEN back \cup {[q |-> q, kind |-> kind]} ELSE back

\* The app shows no notification for the chat on its own screen, and a person can
\* swipe one away. Both only leave fewer on the device, so neither is a step here.
AppleTakes(q) ==
  /\ wire' = wire \ {q}
  /\ Shows(q)
  /\ \/ Answers(q, "ok") /\ UNCHANGED trouble
     \/ Troubled /\ UNCHANGED back
     \/ Troubled /\ Answers(q, "later")

AppleRefuses(q) ==
  /\ Troubled
  /\ wire' = wire \ {q}
  /\ UNCHANGED shown
  /\ \/ UNCHANGED back
     \/ \E kind \in {"later", "never", "gone"} : Answers(q, kind)

Apple(q) ==
  /\ AppleTakes(q) \/ AppleRefuses(q)
  /\ UNCHANGED <<tab, outbox, events, registry, running, quits, sent, ghosts, waits>>

\* Apple's Retry-After: none, a time already reached (0 seconds, a past date) or
\* one still ahead. One Kage can't read is none.
TryAgain(p) ==
  \E wait \in {"none", "reached", "ahead"} :
    /\ pausing' = IF wait # "reached" \/ Has("reachedIsNone") THEN pausing \cup {p} ELSE pausing \ {p}
    /\ applesTime' = IF wait = "ahead" THEN applesTime \cup {p} ELSE applesTime \ {p}
    /\ owed' = owed \cup {p}
    /\ owedApple' = IF wait = "ahead" THEN owedApple \cup {p} ELSE owedApple \ {p}

Settle(p) ==
  LET over == IF Has("eachDevice") THEN {p} ELSE {o \in mem : o[1] = p[1]}
  IN /\ mem' = mem \ over
     /\ disk' = IF Has("endStored") THEN disk \ over ELSE disk

\* One main-actor step that ends with the outbox file.
Answer(a) ==
  LET p == a.q.p
      d == p[2]
  IN
  /\ running /\ back' = back \ {a}
  /\ busy' = IF a.q.awaited THEN busy \ {p} ELSE busy
  /\ forGood' = IF a.kind \in {"ok", "never"} THEN forGood \cup {p} ELSE forGood
  /\ saidGone' = IF a.kind = "gone" THEN saidGone \cup {<<d, a.q.r>>} ELSE saidGone
  /\ IF a.kind \in {"ok", "never"} /\ (a.q.awaited \/ Has("lateCounts"))
     THEN Settle(p)
     ELSE IF a.kind = "later" /\ p \in mem
     THEN disk' = disk \cup {p} /\ UNCHANGED mem
     ELSE UNCHANGED <<mem, disk>>
  /\ IF a.kind = "later" /\ p \in mem THEN TryAgain(p) ELSE UNCHANGED waits
  /\ ended' = IF a.kind = "gone" /\ Has("goneStored") THEN ended \cup {<<d, a.q.r>>} ELSE ended
  /\ UNCHANGED <<tab, reading, tried, events, registry, wire, shown, run, wrong, handed>>

\* Kage gets devices.lock, at once or after whoever held it: devices.json first,
\* then the outbox file.
StoreGone(g) ==
  /\ running /\ g \in ended
  /\ ended' = ended \ {g}
  /\ reg' = IF Has("goneNamesRegistration") => reg[g[1]] = g[2]
            THEN [reg EXCEPT ![g[1]] = 0] ELSE reg
  /\ UNCHANGED <<tab, mem, disk, busy, reading, tried, events, regs, removed, off, oneInstall, taken, apple, run, ghosts,
                 waits>>

\* Kage's pause or Apple's time is over.
WaitIsOver(p) ==
  /\ p \in pausing \cup owed
  /\ pausing' = pausing \ {p} /\ applesTime' = applesTime \ {p}
  /\ owed' = owed \ {p} /\ owedApple' = owedApple \ {p}
  /\ UNCHANGED <<tab, outbox, events, registry, apple, run, ghosts>>

\* The Mac woke, the network came back or there is another key.
KeptOnWaking == IF Has("applesTimeIsKept") THEN applesTime ELSE {}
Wakes ==
  /\ running /\ pausing \ KeptOnWaking # {}
  /\ pausing' = pausing \cap KeptOnWaking /\ owed' = owed \cap owedApple
  /\ UNCHANGED <<tab, outbox, events, registry, apple, run, ghosts, applesTime, owedApple>>

Expecting(p) == \E q \in Requests(p) : q.awaited

\* 30 seconds without an answer. The request may still be on its way.
NoAnswer(p) ==
  /\ Has("stopsWaiting") /\ running /\ p \in busy
  /\ IF Expecting(p) THEN Troubled ELSE UNCHANGED trouble
  /\ busy' = busy \ {p}
  /\ wire' = {StopAwaiting({p}, q) : q \in wire}
  /\ back' = {[a EXCEPT !.q = StopAwaiting({p}, a.q)] : a \in back}
  /\ UNCHANGED <<tab, mem, disk, reading, tried, ended, events, registry, shown, running, quits, sent, ghosts, waits>>

\* The record that took the token over, the only one of its install that holds it.
Taker(d) == {y \in Devices \ {d} : reg[y] # 0}
Movable(p) == p[2] \in taken /\ reg[p[2]] = 0 /\ Taker(p[2]) # {}

\* What a design that hands a waiting event to the record that took the token over
\* would do. This one keeps it with the old record, where it waits for that record
\* to register again, or until it is 10 minutes old.
Move(p) ==
  /\ ~Has("keptWithOldRecord") /\ running /\ p \in mem /\ p \notin busy /\ Movable(p)
  /\ LET q == <<p[1], CHOOSE y \in Taker(p[2]) : TRUE>>
     IN /\ mem' = (mem \ {p}) \cup {q}
        /\ disk' = IF p \in disk THEN (disk \ {p}) \cup {q} ELSE disk
        /\ targets' = (targets \ {p}) \cup {q}
  /\ UNCHANGED <<tab, busy, reading, tried, ended, made, old, slept, registry, apple, run, ghosts, waits>>

Forget(p) ==
  /\ running /\ p \in mem /\ (TooOld(p[1]) \/ p[2] \in removed)
  /\ mem' = mem \ {p} /\ disk' = disk \ {p} /\ busy' = busy \ {p}
  /\ wire' = {StopAwaiting({p}, q) : q \in wire}
  /\ back' = {[a EXCEPT !.q = StopAwaiting({p}, a.q)] : a \in back}
  /\ UNCHANGED <<tab, reading, tried, ended, events, registry, shown, run, ghosts, waits>>

(* Time, devices, Kage *)

\* Once nobody waits and nothing is on its way, nothing can go wrong any more:
\* the search stops there.
Open == mem \cup disk \cup {q.p : q \in wire} \cup {a.q.p : a \in back}
Matters(d) == Room \/ \E p \in Open : p[2] = d

\* A clock that stands still while the Mac sleeps doesn't see them pass.
TenMinutesPass(e) ==
  /\ e \in 1..made /\ e \notin old /\ \E p \in Open : p[1] = e
  /\ old' = old \cup {e}
  /\ \E asleep \in (IF Has("countsSleep") THEN {FALSE} ELSE BOOLEAN) :
       slept' = IF asleep THEN slept \cup {e} ELSE slept
  /\ UNCHANGED <<tab, outbox, targets, made, registry, apple, run, ghosts, waits>>

\* Under devices.lock, in one write of devices.json before the device is answered:
\* another record of the install that holds the token loses its registration.
Register(d) ==
  /\ d \notin removed /\ regs[d] < MaxRegs /\ Matters(d)
  /\ LET others == IF Has("takesOver") /\ oneInstall THEN Taker(d) ELSE {}
     IN /\ reg' = [x \in Devices |-> IF x = d THEN regs[d] + 1 ELSE IF x \in others THEN 0 ELSE reg[x]]
        /\ taken' = (taken \ {d}) \cup others
  /\ regs' = [regs EXCEPT ![d] = @ + 1]
  /\ off' = off \ {d} /\ Troubled
  /\ UNCHANGED <<tab, outbox, events, removed, oneInstall, apple, restOfRun, ghosts, waits>>

TurnOff(d) ==
  /\ reg[d] # 0 /\ Matters(d)
  /\ reg' = [reg EXCEPT ![d] = 0] /\ off' = off \cup {d} /\ Troubled
  /\ UNCHANGED <<tab, outbox, events, regs, removed, oneInstall, taken, apple, restOfRun, ghosts, waits>>

Remove(d) ==
  /\ d \notin removed /\ Matters(d)
  /\ removed' = removed \cup {d} /\ off' = off \ {d}
  /\ reg' = [reg EXCEPT ![d] = 0] /\ Troubled
  /\ UNCHANGED <<tab, outbox, events, regs, oneInstall, taken, apple, restOfRun, ghosts, waits>>

Quit ==
  /\ running /\ quits < MaxQuits /\ (Room \/ Open # {})
  /\ running' = FALSE /\ quits' = quits + 1 /\ Troubled
  /\ heard' = FALSE /\ seen' = IF Has("seenForgotten") THEN "nothing" ELSE seen
  /\ mem' = {} /\ busy' = {} /\ back' = {} /\ reading' = {} /\ tried' = {}
  /\ ended' = IF Has("goneKept") THEN ended ELSE {}
  /\ wire' = {[q EXCEPT !.awaited = FALSE, !.heard = FALSE] : q \in wire}
  /\ pausing' = {} /\ applesTime' = {} /\ owed' = {} /\ owedApple' = {}
  /\ UNCHANGED <<claude, standing, answered, disk, events, registry, shown, sent, ghosts>>

Launch ==
  /\ ~running
  /\ running' = TRUE
  /\ mem' = IF Has("resumed") THEN disk ELSE {}
  /\ UNCHANGED <<tab, disk, busy, reading, tried, ended, events, registry, apple, quits, trouble, sent, ghosts, waits>>

KageOrAppleGoesOn ==
  \/ \E p \in mem : Send(p) \/ Forget(p) \/ Move(p)
  \/ \E p \in busy : NoAnswer(p)
  \/ \E q \in wire : Apple(q)
  \/ \E a \in back : Answer(a)
  \/ \E g \in ended : StoreGone(g)
  \/ \E e \in reading : HasText(e)
  \/ \E p \in pausing \cup owed : WaitIsOver(p)
  \/ Launch

Next ==
  \/ KageOrAppleGoesOn
  \/ \E report \in News \cup {"quiet"} : Reports(report) \/ NobodyListens(report)
  \/ ReportsAgain
  \/ \E e \in Events : TenMinutesPass(e)
  \/ \E d \in Devices : Register(d) \/ TurnOff(d) \/ Remove(d)
  \/ Wakes
  \/ Quit

Spec == Init /\ [][Next]_vars

(* What must hold *)

\* Harm: the phone stays silent though Claude waits.
NoNewsIsMissed == "missed" \notin wrong

\* Harm: the same question comes twice, or one the person already saw on the Mac.
NoNewsIsToldTwice == "twice" \notin wrong

AtMostOneNotificationPerDevice ==
  \A p \in Pairs : Cardinality({s \in shown : s[1] = p}) <= 1

NothingIsSentToARemovedDevice == "removed" \notin wrong
NothingIsSentToADeviceThatTurnedItOff == "off" \notin wrong
NothingIsSentAfterAppleSaidGone == "gone" \notin wrong
NothingOldIsSent == "old" \notin wrong
NothingIsSentAfterAppleAnsweredForGood == "for good" \notin wrong
NothingIsSentAboutAnAnsweredQuestion == "answered" \notin wrong
OlderNewsStartsFirst == "order" \notin wrong

\* Harm: Apple says to try again and Kage asks at once, thousands of times in
\* ten minutes, and the Mac's key may be throttled.
TryAgainWaitsForAPause == "no pause" \notin wrong

Over(p) ==
  p \in forGood \/ p[1] \in old \/ p[2] \in removed \/ p[1] \in answered

NoEventIsForgotten ==
  \A p \in targets : Over(p) \/ p \in (IF running THEN mem ELSE disk)

ARegistrationEndsOnlyWhenItsOwnTokenIsGone ==
  \A d \in Devices :
    reg[d] = 0 => regs[d] = 0 \/ d \in removed \cup off \cup taken \/ <<d, regs[d]>> \in saidGone

\* Harm: every event reaches the phone twice, once through a record it left behind.
OneRecordHoldsAToken == oneInstall => \E d \in Devices : reg[d] = 0
OneEventReachesAnInstallOnce == "install twice" \notin wrong

ItIsSentUntilAppleConfirms ==
  ENABLED KageOrAppleGoesOn \/ \A p \in targets : Over(p) \/ reg[p[2]] = 0
====
