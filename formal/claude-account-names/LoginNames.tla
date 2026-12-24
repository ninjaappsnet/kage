---------------------------- MODULE LoginNames ----------------------------
(***************************************************************************)
(* One folder of Claude Code, the login it holds, and what Kage shows for  *)
(* it.  Folders don't share anything here, so one is enough.               *)
(*                                                                         *)
(* A login stands in two places: the credentials ("cred") and the identity *)
(* in .claude.json ("file").  A /login writes both, in either order, and   *)
(* anything can happen between the two.                                    *)
(*                                                                         *)
(* Kage reads the file (a look every 10 seconds, and before and after each *)
(* question), asks for a status and for usage, and has a token renewed.    *)
(* Reading, answering and arriving in the reducer are steps of their own.  *)
(*                                                                         *)
(* Guards names the safeguards of the design; taking one out must break a  *)
(* property, else it isn't needed.                                         *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
  Guards,          \* safeguards in force, a subset of AllGuards
  MaxEvents,       \* logins, logouts, ended logins, polls, refreshes, failures
  WritesWithin10s  \* TRUE: both writes of a /login are less than 10 s apart

AllGuards == {"look", "after", "cancel", "readOrder", "settle", "secondLook", "throttle"}
Has(guard) == guard \in Guards

People == {"ann", "bob"}
None == "none"

VARIABLES
  cred, file,      \* who stands in the credentials, who in .claude.json
  login,           \* a login or logout being written
  events,
  seen,            \* identity Kage read last
  look,            \* the look's read on its way to the reducer
  status, usage,   \* the two questions in flight
  renewal,         \* a token renewal in flight
  settling,        \* the 10 s after a changed identity
  throttled, renewed,
  shownStatus, shownUsage,
  silent           \* the credentials changed and nothing Kage watches did

vars == <<cred, file, login, events, seen, look, status, usage, renewal, settling,
          throttled, renewed, shownStatus, shownUsage, silent>>

NoLogin == [places |-> {}, who |-> None, changes |-> FALSE]
NoRead == [on |-> FALSE, who |-> None, stale |-> FALSE, later |-> {}]
Idle == [step |-> "idle", before |-> None, says |-> None, whole |-> TRUE, at |-> None,
         read |-> NoRead, old |-> FALSE]
Nothing == [is |-> "nothing", owner |-> None, whole |-> TRUE, at |-> None, old |-> FALSE]

Init ==
  /\ cred \in {"ann", None}
  /\ file = "ann"
  /\ login = NoLogin
  /\ events = 0
  /\ seen = "ann"
  /\ look = NoRead
  /\ status = Idle
  /\ usage = Idle
  /\ renewal = FALSE
  /\ settling = FALSE
  /\ throttled = FALSE
  /\ renewed = FALSE
  /\ shownStatus = IF cred = None THEN "out" ELSE "in"
  /\ shownUsage = IF cred = None THEN Nothing
                  ELSE [is |-> "numbers", owner |-> "ann", whole |-> TRUE, at |-> "ann", old |-> FALSE]
  /\ silent = FALSE

----------------------------------------------------------------------------
(* The world. *)

World == <<cred, file, login>>
Kage == <<seen, look, status, usage, renewal, settling, throttled, renewed, shownStatus, shownUsage>>

Begin(who) ==
  /\ events < MaxEvents
  /\ login = NoLogin
  /\ events' = events + 1
  /\ login' = [places |-> {"cred", "file"}, who |-> who, changes |-> who # file]
  /\ UNCHANGED <<cred, file, silent, Kage>>

Write(place) ==
  /\ place \in login.places
  /\ login' = IF login.places = {place} THEN NoLogin ELSE [login EXCEPT !.places = @ \ {place}]
  /\ cred' = IF place = "cred" THEN login.who ELSE cred
  /\ file' = IF place = "file" THEN login.who ELSE file
  /\ silent' = (silent \/ (place = "cred" /\ ~login.changes))
  /\ UNCHANGED <<events, Kage>>

LoginEnds ==
  /\ events < MaxEvents
  /\ login = NoLogin
  /\ cred # None
  /\ events' = events + 1
  /\ cred' = None
  /\ silent' = TRUE
  /\ UNCHANGED <<file, login, Kage>>

----------------------------------------------------------------------------
(* Reads of the file.  Each knows which reads were taken after it, so one   *)
(* that arrives late can be told from a new one.                            *)

Taken == [on |-> TRUE, who |-> file, stale |-> FALSE, later |-> {}]
Overtaken(read, slot) == IF read.on THEN [read EXCEPT !.later = @ \cup {slot}] ELSE read
Arrived(read, slot) ==
  [read EXCEPT !.stale = @ \/ slot \in read.later, !.later = @ \ {slot}]

Ask(question) ==
  [Idle EXCEPT !.step = "asked", !.before = file]

----------------------------------------------------------------------------
(* What the reducer does with an identity it is handed: `read` arrived.     *)
(* Every way into the reducer goes through here.                            *)

Changes(read) == read.who # seen /\ ~(Has("readOrder") /\ read.stale)

TakeChange(read, statusLeft, usageLeft) ==
  /\ seen' = read.who
  /\ status' = Ask("status")
  /\ usage' = IF Has("cancel") THEN Idle ELSE [usageLeft EXCEPT !.old = usageLeft.step # "idle"]
  /\ renewal' = IF Has("cancel") THEN FALSE ELSE renewal
  /\ settling' = Has("settle")
  /\ throttled' = IF Has("throttle") THEN FALSE ELSE throttled
  /\ renewed' = IF Has("throttle") THEN FALSE ELSE renewed
  /\ shownStatus' = "checking"
  /\ shownUsage' = Nothing
  /\ silent' = FALSE

LookReads ==
  /\ Has("look")
  /\ ~look.on
  /\ look' = Taken
  /\ status' = [status EXCEPT !.read = Overtaken(@, "look")]
  /\ usage' = [usage EXCEPT !.read = Overtaken(@, "look")]
  /\ file # seen \/ status.read.on \/ usage.read.on
  /\ UNCHANGED <<World, events, seen, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>

LookArrives ==
  /\ look.on
  /\ look' = NoRead
  /\ LET s == [status EXCEPT !.read = Arrived(@, "look")]
         u == [usage EXCEPT !.read = Arrived(@, "look")]
     IN IF Changes(look)
        THEN TakeChange(look, s, u)
        ELSE /\ status' = s
             /\ usage' = u
             /\ UNCHANGED <<seen, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>
  /\ UNCHANGED <<World, events>>

----------------------------------------------------------------------------
(* The status question. *)

Poll ==
  /\ events < MaxEvents
  /\ events' = events + 1
  /\ status' = Ask("status")
  /\ silent' = FALSE
  /\ UNCHANGED <<World, seen, look, usage, renewal, settling, throttled, renewed, shownStatus, shownUsage>>

StatusAnswers ==
  /\ status.step = "asked"
  /\ \/ status' = [status EXCEPT !.step = "answered", !.says = IF cred = None THEN "out" ELSE "in",
                                !.whole = login.places # {"cred"} /\ login.places # {"file"}, !.at = file]
        /\ UNCHANGED events
     \/ /\ events < MaxEvents
        /\ events' = events + 1
        /\ status' = [status EXCEPT !.step = "answered", !.says = "failed", !.at = file]
  /\ UNCHANGED <<World, seen, look, usage, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>

StatusReads ==
  /\ status.step = "answered"
  /\ status' = [status EXCEPT !.step = "read", !.read = Taken]
  /\ look' = Overtaken(look, "status")
  /\ usage' = [usage EXCEPT !.read = Overtaken(@, "status")]
  /\ UNCHANGED <<World, events, seen, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>

Fits(question) ==
  ~Has("after") \/ (question.before = question.read.who /\ question.read.who = seen)

StatusArrives ==
  /\ status.step = "read"
  /\ look' = Arrived(look, "status")
  /\ LET u == [usage EXCEPT !.read = Arrived(@, "status")]
     IN IF Has("after") /\ Changes(status.read)
        THEN TakeChange(status.read, status, u)
        ELSE IF ~Fits(status)
        THEN /\ status' = Ask("status")
             /\ usage' = u
             /\ UNCHANGED <<seen, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>
        ELSE /\ status' = Idle
             /\ shownStatus' = IF settling /\ Has("secondLook") /\ status.says # "in" THEN shownStatus ELSE status.says
             /\ shownUsage' = IF status.says = "out" THEN Nothing ELSE shownUsage
             /\ LET fetches == status.says = "in" /\ ~settling /\ ~throttled
                IN /\ usage' = IF fetches THEN Ask("usage") ELSE IF status.says = "out" THEN Idle ELSE u
                   /\ throttled' = (throttled \/ fetches)
             /\ UNCHANGED <<seen, renewal, settling, renewed, silent>>
  /\ UNCHANGED <<World, events>>

(* 10 seconds after the change, by a timer of its own. *)
Settled ==
  /\ settling
  /\ WritesWithin10s => ~(login.places = {"cred"} /\ login.changes /\ file = seen)
  /\ settling' = FALSE
  /\ status' = Ask("status")
  /\ silent' = FALSE
  /\ UNCHANGED <<World, events, seen, look, usage, renewal, throttled, renewed, shownStatus, shownUsage>>

----------------------------------------------------------------------------
(* The usage question and the renewal it can lead to. *)

MayFetch == shownStatus = "in" /\ ~settling

Refresh ==
  /\ events < MaxEvents
  /\ MayFetch
  /\ ~throttled
  /\ events' = events + 1
  /\ usage' = Ask("usage")
  /\ throttled' = TRUE
  /\ UNCHANGED <<World, seen, look, status, renewal, settling, renewed, shownStatus, shownUsage, silent>>

ThrottleEnds ==
  /\ throttled
  /\ events < MaxEvents
  /\ throttled' = FALSE
  /\ UNCHANGED <<World, events, seen, look, status, usage, renewal, settling, renewed, shownStatus, shownUsage, silent>>

UsageAnswers ==
  /\ usage.step = "asked"
  /\ \E says \in IF cred = None THEN {"error"} ELSE {"numbers", "expired"}:
       usage' = [usage EXCEPT !.step = "answered", !.says = <<says, cred>>,
                              !.whole = cred = file, !.at = file]
  /\ UNCHANGED <<World, events, seen, look, status, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>

UsageReads ==
  /\ usage.step = "answered"
  /\ usage' = [usage EXCEPT !.step = "read", !.read = Taken]
  /\ look' = Overtaken(look, "usage")
  /\ status' = [status EXCEPT !.read = Overtaken(@, "usage")]
  /\ UNCHANGED <<World, events, seen, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>

UsageArrives ==
  /\ usage.step = "read"
  /\ look' = Arrived(look, "usage")
  /\ LET s == [status EXCEPT !.read = Arrived(@, "usage")]
         said == usage.says[1]
     IN IF Has("after") /\ Changes(usage.read)
        THEN TakeChange(usage.read, s, Idle)
        ELSE IF ~Fits(usage)
        THEN /\ usage' = Ask("usage")
             /\ status' = s
             /\ UNCHANGED <<seen, renewal, settling, throttled, renewed, shownStatus, shownUsage, silent>>
        ELSE /\ usage' = Idle
             /\ status' = s
             /\ shownUsage' = [is |-> IF said = "numbers" THEN "numbers" ELSE "failed", owner |-> usage.says[2],
                               whole |-> usage.whole, at |-> usage.at, old |-> usage.old]
             /\ LET renews == said = "expired" /\ ~renewed /\ shownStatus = "in"
                IN /\ renewal' = (renewal \/ renews)
                   /\ renewed' = (renewed \/ renews)
             /\ UNCHANGED <<seen, settling, throttled, shownStatus, silent>>
  /\ UNCHANGED <<World, events>>

RenewalEnds ==
  /\ renewal
  /\ renewal' = FALSE
  /\ IF MayFetch
     THEN usage' = Ask("usage") /\ throttled' = TRUE
     ELSE UNCHANGED <<usage, throttled>>
  /\ UNCHANGED <<World, events, seen, look, status, settling, renewed, shownStatus, shownUsage, silent>>

----------------------------------------------------------------------------
Next ==
  \/ \E who \in People \cup {None}: Begin(who)
  \/ \E place \in {"cred", "file"}: Write(place)
  \/ LoginEnds
  \/ LookReads \/ LookArrives
  \/ Poll \/ StatusAnswers \/ StatusReads \/ StatusArrives \/ Settled
  \/ Refresh \/ ThrottleEnds \/ UsageAnswers \/ UsageReads \/ UsageArrives \/ RenewalEnds

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
(* R1, as the contract says it: nothing asked for under the identity before *)
(* the one Kage read last is shown.                                         *)
NothingOfTheOneBefore == ~shownUsage.old

(* What is shown belongs to the login whose name stands beside it.  Two     *)
(* exceptions Kage can't see: the answer came between the two writes of a   *)
(* /login ("whole" is false), or the folder held somebody else for a moment *)
(* and nobody read it then ("at" is not who is shown).                      *)
SameLogin ==
  shownUsage.is = "numbers" =>
    \/ shownUsage.owner = seen
    \/ ~shownUsage.whole
    \/ shownUsage.at # seen

(* The first exception only runs ahead: once the file names the new login   *)
(* and Kage has read it, nobody else's numbers stand beside it.             *)
OnlyAheadOfTheFile ==
  shownUsage.is = "numbers" /\ shownUsage.owner # seen /\ shownUsage.at = seen =>
    login.places = {"file"} \/ file # seen

(* "Logged out" stands there only when an answer said so that didn't fall   *)
(* into a /login; the reminder follows the same answer.                     *)
LoggedOutIsTrue ==
  shownStatus = "out" /\ status.step = "idle" /\ ~silent /\ login = NoLogin /\ file = seen /\ ~look.on =>
    cred = None

Quiet ==
  /\ login = NoLogin /\ file = seen /\ ~look.on
  /\ status.step = "idle" /\ usage.step = "idle" /\ ~renewal /\ ~settling

(* When nothing moves any more, Kage shows what is there. *)
ThenRight ==
  Quiet /\ ~silent /\ shownStatus # "failed" =>
    /\ shownStatus = IF cred = None THEN "out" ELSE "in"
    /\ cred = None => shownUsage.is = "nothing"
    /\ cred = None \/ shownUsage.is # "nothing"
    /\ shownUsage.is = "numbers" => (shownUsage.owner = cred \/ shownUsage.at # seen)
=============================================================================
