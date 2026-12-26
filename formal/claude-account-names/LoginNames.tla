---------------------------- MODULE LoginNames ----------------------------
(***************************************************************************)
(* One folder of Claude Code, the login it holds, and what Kage shows for  *)
(* it.  Folders share nothing here, so one is enough.                      *)
(*                                                                         *)
(* A login stands in two places: the credentials ("cred", the Keychain)    *)
(* and the identity in .claude.json ("file").  A /login writes both, in    *)
(* either order, maybe after clearing both, and anything can happen        *)
(* between two writes.                                                     *)
(*                                                                         *)
(* Kage reads the file (a look every 10 seconds, and before and after each *)
(* question), asks for a status and for usage, and has a token renewed.    *)
(* Asking, answering, reading and arriving in the reducer are steps of     *)
(* their own.                                                              *)
(*                                                                         *)
(* Time runs in ticks of 5 seconds.  Questions and renewals take any time. *)
(* A read of the file reaches the reducer within its tick.                 *)
(***************************************************************************)
EXTENDS Naturals, Sequences

CONSTANTS
  Design,      \* what Kage does after a changed identity, one of Designs
  Guards,      \* safeguards in force, a subset of AllGuards
  Orders,      \* in which order a /login may write its two places
  Gap,         \* ticks from the first write of a /login to its last, at most
  LookEvery,   \* ticks between two looks
  Wait,        \* ticks of the wait
  Rest,        \* ticks a written file stands before the next login or logout begins, at least
  MaxLogins,   \* logins and logouts
  MaxMishaps   \* logins that end by themselves, an unreadable file, a restart of Kage

(* "asks":       the status is asked at once; "logged in" is shown and     *)
(*               usage fetched; "logged out" is asked again 10 s later.    *)
(* "usageWaits": the status is asked at once and "logged in" is shown;     *)
(*               10 s later it is asked again, and only then usage.        *)
(* "allWait":    "Checking..." for 10 s, then the status, then usage.      *)
Designs == {"asks", "usageWaits", "allWait"}

AllGuards == {"look", "after", "cancel", "readOrder", "pollsWait", "fetchOnlyIn", "throttle",
              "identity", "youngFile", "unread"}
Has(guard) == guard \in Guards

ASSUME Design \in Designs /\ Guards \subseteq AllGuards /\ Orders \subseteq {"credFirst", "fileFirst"}

People == {"ann", "bob"}
None == "none"
Unread == "unread"
Range(s) == {s[i] : i \in 1..Len(s)}

VARIABLES
  cred, file, hidden,  \* who stands in the credentials, who in .claude.json, and whether that can't be read
  left, who, wasIn, start, age,  \* the writes a login still has to do, whose, over a login, over which identity, its age
  logins, mishaps,
  fileAge,             \* ticks since the file was written
  seen, name,          \* identity Kage read last, and the last one that was somebody
  look, lookIn,        \* the look's read on its way to the reducer; ticks to the next look
  status, usage,       \* the two questions in flight
  waiting, waitIn,     \* the 10 s after a change
  owed,                \* an answer was dropped because the file couldn't be read; in "asks" also one that said
                       \* "logged out" in the 10 s
  throttled,           \* usage was asked less than a minute ago
  shownStatus, shownUsage,
  silent,              \* the credentials changed, nothing Kage watches did, no status was answered since
  wentBack             \* the last change of the name came from a read older than the one before

world == <<cred, file, hidden, left, who, wasIn, start, age, logins, fileAge>>
answers == <<seen, name, status, usage, owed, waiting, waitIn, owed, throttled, shownStatus, shownUsage, wentBack>>
vars == <<world, mishaps, look, lookIn, answers, silent>>

NoRead == [on |-> FALSE, who |-> None, stale |-> FALSE, later |-> {}]
Idle == [step |-> "idle", late |-> FALSE, before |-> None, says |-> None, owner |-> None,
         window |-> FALSE, amid |-> "no", read |-> NoRead, old |-> FALSE]
Nothing == [is |-> "nothing", owner |-> None, window |-> FALSE, amid |-> "no", old |-> FALSE]
Said(is) == [Nothing EXCEPT !.is = is]

Init ==
  /\ \E both \in {<<"ann", "ann">>, <<None, "ann">>, <<None, None>>, <<"bob", None>>} :
       /\ cred = both[1]
       /\ file = both[2]
       /\ shownStatus = IF both[1] = None THEN Said("out")
                        ELSE IF both[2] = None THEN Said("unsaid")
                        ELSE [Said("in") EXCEPT !.owner = "ann"]
       /\ shownUsage = IF both = <<"ann", "ann">> THEN [Said("something") EXCEPT !.owner = "ann"] ELSE Nothing
  /\ hidden = FALSE
  /\ left = <<>> /\ who = None /\ wasIn = FALSE /\ start = None /\ age = 0
  /\ logins = 0 /\ mishaps = 0
  /\ fileAge = LookEvery + 1
  /\ seen = file /\ name = "ann"
  /\ look = NoRead /\ lookIn \in 1..LookEvery
  /\ status = Idle /\ usage = Idle
  /\ waiting = FALSE /\ waitIn = 0 /\ owed = FALSE /\ throttled = FALSE
  /\ silent = FALSE /\ wentBack = FALSE

----------------------------------------------------------------------------
(* The world. *)

Both(first, person) ==
  IF first = "credFirst" THEN <<<<"cred", person>>, <<"file", person>>>>
                         ELSE <<<<"file", person>>, <<"cred", person>>>>

WaysOf(person) ==
  IF person = None THEN {Both(o, None) : o \in {"credFirst", "fileFirst"}}
  ELSE {Both(o, person) : o \in Orders}
       \cup {Both(c, None) \o Both(o, person) : c \in {"credFirst", "fileFirst"}, o \in Orders}

Does(write, rest, sameOne) ==
  /\ cred' = IF write[1] = "cred" THEN write[2] ELSE cred
  /\ file' = IF write[1] = "file" THEN write[2] ELSE file
  /\ hidden' = IF write[1] = "file" THEN FALSE ELSE hidden
  /\ fileAge' = IF write[1] = "file" THEN 0 ELSE fileAge
  /\ silent' = (silent \/ (write[1] = "cred" /\ write[2] # cred /\ sameOne))
  /\ left' = rest

Begin(person) ==
  /\ logins < MaxLogins /\ left = <<>> /\ ~hidden /\ fileAge >= Rest
  /\ logins' = logins + 1
  /\ \E way \in WaysOf(person) : Does(way[1], Tail(way), person = file)
  /\ who' = person /\ wasIn' = (cred # None) /\ start' = file /\ age' = 0
  /\ UNCHANGED <<mishaps, look, lookIn, answers>>

Write ==
  /\ left # <<>>
  /\ UNCHANGED logins
  /\ Does(left[1], Tail(left), who = start)
  /\ IF Len(left) = 1 THEN who' = None /\ wasIn' = FALSE /\ start' = None /\ age' = 0
                      ELSE UNCHANGED <<who, wasIn, start, age>>
  /\ UNCHANGED <<mishaps, look, lookIn, answers>>

LoginEnds ==
  /\ mishaps < MaxMishaps /\ left = <<>> /\ cred # None
  /\ mishaps' = mishaps + 1
  /\ cred' = None /\ silent' = TRUE
  /\ UNCHANGED <<file, hidden, left, who, wasIn, start, age, logins, fileAge, look, lookIn, answers>>

Hides ==
  /\ mishaps < MaxMishaps /\ ~hidden
  /\ mishaps' = mishaps + 1
  /\ hidden' = TRUE /\ fileAge' = 0
  /\ UNCHANGED <<cred, file, left, who, wasIn, start, age, logins, look, lookIn, answers, silent>>

Returns ==
  /\ hidden /\ hidden' = FALSE /\ fileAge' = 0
  /\ UNCHANGED <<cred, file, left, who, wasIn, start, age, logins, mishaps, look, lookIn, answers, silent>>

Less(n) == IF n = 0 THEN 0 ELSE n - 1

Tick ==
  /\ left # <<>> => age < Gap
  /\ Has("look") => lookIn > 0
  /\ ~look.on /\ status.step # "read" /\ usage.step # "read"
  /\ waiting => waitIn > 0
  /\ age' = IF left = <<>> THEN 0 ELSE age + 1
  /\ lookIn' = Less(lookIn)
  /\ waitIn' = Less(waitIn)
  /\ fileAge' = IF hidden THEN 0 ELSE IF fileAge > LookEvery THEN fileAge ELSE fileAge + 1
  /\ UNCHANGED <<cred, file, hidden, left, who, wasIn, start, logins, mishaps, look, seen, name, status, usage,
                 waiting, owed, throttled, shownStatus, shownUsage, silent, wentBack>>

----------------------------------------------------------------------------
(* Reads of the file.  They are numbered in the order they are taken, so    *)
(* one that arrives after a later one is known to be the older.             *)

FileNow == IF hidden THEN Unread ELSE file
Taken == [on |-> TRUE, who |-> FileNow, stale |-> FALSE, later |-> {}]
Overtaken(read, slot) == IF read.on THEN [read EXCEPT !.later = @ \cup {slot}] ELSE read
Arrived(read, slot, arriving) ==
  [read EXCEPT !.stale = @ \/ (slot \in read.later /\ arriving.who # Unread), !.later = @ \ {slot}]

Ask(late) == [Idle EXCEPT !.step = "asked", !.late = late, !.before = FileNow]

Changes(read) == read.who # Unread /\ read.who # seen /\ ~(Has("readOrder") /\ read.stale)

(* Every way an identity comes into the reducer goes through here.          *)
TakeChange(read, statusLeft, usageLeft) ==
  /\ seen' = read.who
  /\ name' = IF read.who = None THEN name ELSE read.who
  /\ wentBack' = read.stale
  /\ status' = IF Design # "allWait" THEN Ask(FALSE)
               ELSE IF Has("cancel") \/ statusLeft.step = "idle" THEN Idle ELSE [statusLeft EXCEPT !.old = TRUE]
  /\ usage' = IF Has("cancel") \/ usageLeft.step = "idle" THEN Idle ELSE [usageLeft EXCEPT !.old = TRUE]
  /\ waiting' = TRUE /\ waitIn' = Wait
  /\ throttled' = (throttled /\ ~Has("throttle"))
  /\ owed' = FALSE
  /\ shownStatus' = Said("checking")
  /\ shownUsage' = Nothing

LookReads ==
  /\ Has("look") /\ lookIn = 0 /\ ~look.on
  /\ look' = Taken /\ lookIn' = LookEvery
  /\ status' = [status EXCEPT !.read = Overtaken(@, "look")]
  /\ usage' = [usage EXCEPT !.read = Overtaken(@, "look")]
  /\ UNCHANGED <<world, mishaps, seen, name, owed, waiting, waitIn, throttled, shownStatus, shownUsage,
                 silent, wentBack>>

LookArrives ==
  /\ look.on
  /\ look' = NoRead
  /\ LET s == [status EXCEPT !.read = Arrived(@, "look", look)]
         u == [usage EXCEPT !.read = Arrived(@, "look", look)]
     IN IF Changes(look)
        THEN TakeChange(look, s, u)
        ELSE /\ status' = IF owed /\ ~waiting /\ look.who # Unread THEN Ask(FALSE) ELSE s
             /\ owed' = (owed /\ look.who = Unread)
             /\ usage' = u
             /\ UNCHANGED <<seen, name, waiting, waitIn, throttled, shownStatus, shownUsage, wentBack>>
  /\ UNCHANGED <<world, mishaps, lookIn, silent>>

----------------------------------------------------------------------------
(* Questions.  An answer fits when the identity before and after it is the  *)
(* one Kage knows.  When the file couldn't be read before or after it, the  *)
(* answer is dropped, and the status asked at the next look that can read.  *)

Fits(q) == Has("after") => {q.before, q.read.who} \subseteq (IF Has("unread") THEN {seen} ELSE {seen, Unread})
Blind(q) == Has("after") /\ Has("unread") /\ Unread \in {q.before, q.read.who}
TellsOfAChange(q) == Has("after") /\ Changes(q.read)

(* The answer belongs to a login whose identity isn't in the file yet.      *)
InTheWindow == cred # None /\ <<"file", cred>> \in Range(left) /\ file # cred

(* What auth status says in the middle of a /login isn't known.  "amid"     *)
(* tells a "logged out" from there: "unseen" when the same person logs in   *)
(* or the file isn't touched yet, else "wrong".                             *)
StatusAnswers ==
  /\ status.step = "asked"
  /\ \E says \in {"failed"} \cup (IF cred = None THEN {"out"} ELSE IF left # <<>> THEN {"in", "out"} ELSE {"in"}) :
       status' = [status EXCEPT !.step = "answered", !.says = says,
                                !.owner = IF says = "in" THEN cred ELSE None,
                                !.window = says = "in" /\ InTheWindow,
                                !.amid = IF says # "out" \/ left = <<>> \/ who = None \/ ~wasIn THEN "no"
                                         ELSE IF start \in {file, who} THEN "unseen" ELSE "wrong"]
  /\ silent' = (left # <<>> /\ who = start)
  /\ UNCHANGED <<world, mishaps, look, lookIn, seen, name, usage, owed, waiting, waitIn, throttled, shownStatus,
                 shownUsage, wentBack>>

StatusReads ==
  /\ status.step = "answered"
  /\ status' = [status EXCEPT !.step = "read", !.read = Taken]
  /\ look' = Overtaken(look, "status")
  /\ usage' = [usage EXCEPT !.read = Overtaken(@, "status")]
  /\ UNCHANGED <<world, mishaps, lookIn, seen, name, owed, waiting, waitIn, throttled, shownStatus, shownUsage,
                 silent, wentBack>>

Fresh == Design # "allWait" /\ (waiting \/ shownStatus.is = "checking")

ShowStatus(u) ==
  LET shown == [is |-> status.says, owner |-> status.owner, window |-> status.window, amid |-> status.amid,
                old |-> status.old]
      fetches == ~throttled /\ (Design = "usageWaits" => ~waiting)
      asksAgain == ~status.late /\ Fresh
      keep == UNCHANGED <<shownUsage, waiting, waitIn, throttled>> /\ usage' = u
  IN /\ status' = Idle
     /\ CASE status.says = "in" /\ seen = None /\ Has("identity") ->
               shownStatus' = [Said("unsaid") EXCEPT !.old = status.old] /\ keep
          [] status.says = "in" /\ ~(seen = None /\ Has("identity")) ->
               /\ shownStatus' = shown
               /\ usage' = IF fetches THEN Ask(FALSE) ELSE u
               /\ throttled' = (throttled \/ fetches)
               /\ UNCHANGED <<shownUsage, waiting, waitIn>>
          [] status.says = "out" /\ ~asksAgain ->
               /\ shownStatus' = shown
               /\ shownUsage' = Nothing /\ usage' = Idle /\ throttled' = FALSE
               /\ UNCHANGED <<waiting, waitIn>>
          [] status.says = "out" /\ asksAgain ->
               /\ waiting' = TRUE
               /\ waitIn' = IF waiting THEN waitIn ELSE Wait
               /\ usage' = u
               /\ UNCHANGED <<shownStatus, shownUsage, throttled>>
          [] OTHER -> shownStatus' = shown /\ keep
     /\ owed' = (owed \/ (Design = "asks" /\ status.says = "out" /\ asksAgain))
     /\ UNCHANGED <<seen, name, wentBack>>

StatusArrives ==
  /\ status.step = "read"
  /\ look' = Arrived(look, "status", status.read)
  /\ LET u == [usage EXCEPT !.read = Arrived(@, "status", status.read)]
     IN IF TellsOfAChange(status) THEN TakeChange(status.read, Idle, u)
        ELSE IF Fits(status) THEN ShowStatus(u)
        ELSE /\ status' = IF Blind(status) THEN Idle ELSE Ask(status.late)
             /\ owed' = (owed \/ Blind(status))
             /\ usage' = u
             /\ UNCHANGED <<seen, name, waiting, waitIn, throttled, shownStatus, shownUsage, wentBack>>
  /\ UNCHANGED <<world, mishaps, lookIn, silent>>

(* Every 30 minutes, and after a login or logout made in Kage.              *)
Poll ==
  /\ Design = "allWait" /\ Has("pollsWait") => ~waiting
  /\ status' = Ask(FALSE)
  /\ UNCHANGED <<world, mishaps, look, lookIn, seen, name, usage, owed, waiting, waitIn, throttled, shownStatus,
                 shownUsage, silent, wentBack>>

WaitEnds ==
  /\ waiting /\ waitIn = 0
  /\ waiting' = FALSE
  /\ status' = IF Design = "asks" /\ ~owed THEN status ELSE Ask(TRUE)
  /\ owed' = (owed /\ Design # "asks")
  /\ UNCHANGED <<world, mishaps, look, lookIn, seen, name, usage, waitIn, throttled, shownStatus, shownUsage,
                 silent, wentBack>>

----------------------------------------------------------------------------
(* The usage question.  Numbers, "token expired" and any other failure are   *)
(* shown the same way here: they belong to somebody.  Without credentials   *)
(* the answer belongs to nobody.                                            *)

MayFetch == shownStatus.is = "in" /\ (Design = "asks" \/ ~waiting)

(* The panel, every 5 minutes. *)
Refresh ==
  /\ MayFetch /\ ~throttled
  /\ usage' = Ask(FALSE) /\ throttled' = TRUE
  /\ UNCHANGED <<world, mishaps, look, lookIn, seen, name, status, owed, waiting, waitIn, shownStatus, shownUsage,
                 silent, wentBack>>

ThrottleEnds ==
  /\ throttled /\ throttled' = FALSE
  /\ UNCHANGED <<world, mishaps, look, lookIn, seen, name, status, usage, owed, waiting, waitIn, shownStatus,
                 shownUsage, silent, wentBack>>

UsageAnswers ==
  /\ usage.step = "asked"
  /\ usage' = [usage EXCEPT !.step = "answered", !.owner = cred, !.window = InTheWindow]
  /\ UNCHANGED <<world, mishaps, look, lookIn, seen, name, status, owed, waiting, waitIn, throttled, shownStatus,
                 shownUsage, silent, wentBack>>

UsageReads ==
  /\ usage.step = "answered"
  /\ usage' = [usage EXCEPT !.step = "read", !.read = Taken]
  /\ look' = Overtaken(look, "usage")
  /\ status' = [status EXCEPT !.read = Overtaken(@, "usage")]
  /\ UNCHANGED <<world, mishaps, lookIn, seen, name, owed, waiting, waitIn, throttled, shownStatus, shownUsage,
                 silent, wentBack>>

UsageArrives ==
  /\ usage.step = "read"
  /\ look' = Arrived(look, "usage", usage.read)
  /\ LET s == [status EXCEPT !.read = Arrived(@, "usage", usage.read)]
     IN IF TellsOfAChange(usage) THEN TakeChange(usage.read, s, Idle)
        ELSE /\ status' = s
             /\ IF Fits(usage)
                THEN /\ usage' = Idle
                     /\ shownUsage' = [is |-> "something",
                                       owner |-> usage.owner, window |-> usage.window, amid |-> "no", old |-> usage.old]
                     /\ UNCHANGED <<owed, throttled>>
                ELSE /\ usage' = IF Blind(usage) THEN Idle ELSE Ask(FALSE)
                     /\ owed' = (owed \/ Blind(usage))
                     /\ throttled' = (throttled /\ ~Blind(usage))
                     /\ UNCHANGED shownUsage
             /\ UNCHANGED <<seen, name, waiting, waitIn, shownStatus, wentBack>>
  /\ UNCHANGED <<world, mishaps, lookIn, silent>>

(* A renewal can take longer than the login it was begun for, so one can    *)
(* end at any moment.  Kage never stops one: Claude Code may have spent the *)
(* old token and not written the new one yet.  It leads to a fetch past the *)
(* minute between two.                                                      *)
RenewalEnds ==
  /\ IF MayFetch \/ ~Has("fetchOnlyIn")
     THEN usage' = Ask(FALSE) /\ throttled' = TRUE
     ELSE UNCHANGED <<usage, throttled>>
  /\ UNCHANGED <<world, mishaps, look, lookIn, seen, name, status, owed, waiting, waitIn, shownStatus, shownUsage, silent,
                 wentBack>>

----------------------------------------------------------------------------
(* Kage is started again.  It reads the identity and asks at once, unless   *)
(* the file was written in the last 10 seconds: then it waits, as after a   *)
(* change.                                                                  *)
Restart ==
  /\ mishaps < MaxMishaps /\ ~hidden
  /\ mishaps' = mishaps + 1
  /\ LET waits == Design # "asks" /\ Has("youngFile") /\ fileAge <= Wait
     IN /\ waiting' = waits
        /\ waitIn' = IF waits THEN Wait ELSE 0
        /\ status' = IF waits /\ Design = "allWait" THEN Idle ELSE Ask(FALSE)
  /\ seen' = file /\ name' = IF file = None THEN name ELSE file
  /\ look' = NoRead /\ lookIn' = LookEvery
  /\ usage' = Idle /\ owed' = FALSE /\ throttled' = FALSE
  /\ shownStatus' = Said("checking") /\ shownUsage' = Nothing
  /\ UNCHANGED <<world, silent, wentBack>>

----------------------------------------------------------------------------
Next ==
  \/ \E person \in People \cup {None} : Begin(person)
  \/ Write \/ LoginEnds \/ Hides \/ Returns \/ Tick \/ Restart
  \/ LookReads \/ LookArrives
  \/ Poll \/ WaitEnds \/ StatusAnswers \/ StatusReads \/ StatusArrives
  \/ Refresh \/ ThrottleEnds \/ UsageAnswers \/ UsageReads \/ UsageArrives \/ RenewalEnds

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
(* R1 in its own words: nothing asked for under the identity before is      *)
(* shown.                                                                   *)
NothingOfTheOneBefore == ~shownUsage.old /\ ~shownStatus.old

(* The one case Kage can't see: the answer was given after a /login wrote   *)
(* the credentials and before it wrote the identity.  It ends at the look   *)
(* that sees the identity.                                                  *)
Ahead(shown) ==
  shown.window /\ (<<"file", shown.owner>> \in Range(left) \/ (file = shown.owner /\ seen # file))

UsageIsTheirs ==
  shownUsage.is = "something" => shownUsage.owner \in {name, None} \/ Ahead(shownUsage)

StatusIsTheirs ==
  shownStatus.is = "in" => shownStatus.owner = name \/ Ahead(shownStatus)

(* "Logged out" and its reminder never come from the middle of a /login     *)
(* that has changed the identity in the file.                               *)
NoFalseAlarm == shownStatus.amid # "wrong"

(* Doesn't hold: a poll that falls into a /login before it touches the      *)
(* file, or into one of the same person.  Kage can't see those.             *)
NotEvenAnUnseenOne == shownStatus.amid = "no"

(* The name changes at the first look after the file did, and never goes    *)
(* back to one read earlier.                                                *)
SeenAtTheNextLook == fileAge > LookEvery => seen = file
NeverBack == ~wentBack

Quiet ==
  /\ left = <<>> /\ ~hidden /\ fileAge > LookEvery /\ ~look.on
  /\ status.step = "idle" /\ usage.step = "idle" /\ ~waiting /\ ~owed

(* Reached: the other login came, and Kage shows it with its usage.  A      *)
(* check that this never happens has to fail.                               *)
NobodyNew == ~(Quiet /\ logins > 0 /\ name = "bob" /\ shownStatus.is = "in" /\ shownUsage.is = "something")

(* Wrong usage that no look puts right: it stays until the next fetch.      *)
UsageRightAtRest == Quiet /\ shownUsage.is = "something" => shownUsage.owner \in {name, None}

(* When nothing moves any more, Kage shows what is there. *)
ThenRight ==
  Quiet /\ ~silent /\ shownStatus.is # "failed" =>
    IF cred = None THEN shownStatus.is = "out" /\ shownUsage.is = "nothing"
    ELSE IF file = None THEN shownStatus.is = "unsaid" /\ shownUsage.is = "nothing"
    ELSE /\ shownStatus.is = "in" /\ shownStatus.owner = cred
         /\ shownUsage.is # "nothing"
         /\ shownUsage.owner \in {cred, None}
=============================================================================
