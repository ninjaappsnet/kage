---- MODULE Answer ----
(* Claude asks a question on the Mac, or for permission to run a command or to change a file,
   and it is answered from an iPhone or iPad.
   Made before the code: contract ios-chat-answer, R1, its design.md has the rest; the
   commands: contract ios-chat-allow, R1; the file changes: contract ios-chat-allow-more, R1,
   which is also ios-chat-change-card's R1.
   What is given:
     given    commands: the requests that ask to run a command. changes: those that ask to
              change a file. The others are questions.
              asks: the kinds the app says it can show; an app from before says none.
              on: the kinds whose switch is on. Each has its own, on until the person turns
              it off
   Claude on the Mac:
     prompt   each request: not there yet, open, answered at the Mac or by the hook,
              or over because Claude ended. Two can be open at once. written: Claude made
              the change a hook allowed
     took     the answer Claude took for a request: a tap, or Nobody
   Assumed, because it was measured (FACTS.md): what a hook prints counts only for
   the request it was started for and only while that one is open. An answer at the
   Mac may leave the hook waiting, so Kage may never hear of it.
   The file both changes are about:
     disk     at: the real place its path leads to, another one once a folder above it became a
              link. holds: its bytes, 0 when there is no file. Replacing it by the same bytes
              is no step: that is the same file. Anybody may touch it at any moment
     dropped  each allowance Kage didn't pass on because the file wasn't the one shown: the
              request, the tap and the run of Kage. Only the properties look at it
   Which Kage has the tab:
     tab      mine: the Kage the app talks to has it. other: another running Kage says it
              has it too. moves: how often that changed
   Kage's hook, one process for each request:
     hook     asks: started. found: a Kage said the tab is its own. waits: its connection
              to Kage is open. elsewhere: it told another Kage
     found    which Kage said "mine", in which run, and whether it was the only one
     pipe     an answer Kage wrote into the connection that the hook hasn't read. It
              outlives Kage
   Kage:
     kage     open: the requests it knows, each change with the file its card was worked out
              from. reads: the changes it was told of and still works out, away from the main
              thread. looks: the allowances for a change it has taken in and not yet decided. Time
              goes by before the last look, so the file can change. answers: which tap it handed
              over, or dropped, for which id. All of it is gone when it quits
   Between Kage and the app, carried by the gate:
     frame    a list of the open requests on its way
     wire     answers on their way. mute: the app already heard that the connection broke
     back     replies on their way
   The app:
     list     the last list it got
     card     the one request it draws. seen: on the screen with nothing over it. settled:
              seen for 0.7 s without a break. Of a closed card neither counts
     aim      what the finger is on its way to: a request the person has read, Else for
              something that isn't a card or lies over it, Still when nobody is about to tap
     taps     each tap: the id it answers, the request the person meant, what the button
              said (allow, deny, or answer for a question), what the app says about it, and
              how often it was sent *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS MaxRequests, MaxTaps, MaxRuns, MaxTries, MaxMoves, Commands, Changes, Apps, Switches, TouchesAnytime, Guards

VARIABLES prompt, took, hook, pipe, kage, frame, wire, back, list, card, aim, taps, handed, tab, found, given, disk, dropped

claude == <<prompt, took>>
between == <<frame, wire, back>>
phone == <<list, card, aim, taps>>
file == <<disk, dropped>>
vars == <<claude, hook, pipe, kage, between, phone, handed, tab, found, given, file>>

Requests == 1..MaxRequests
Has(g) == g \in Guards
Nobody == -1
NoTap == 0
Else == 0
Still == -1
NoCard == [id |-> 0, shows |-> 0, isSeen |-> FALSE, isSettled |-> FALSE, isLive |-> FALSE]
NoFrame == {[id |-> 0, shows |-> 0]}
NoFile == [at |-> 0, holds |-> 0]
Kinds == {"question", "command", "change"}

Min(S) == CHOOSE x \in S : \A y \in S : x <= y
Max(S) == CHOOSE x \in S : \A y \in S : x >= y
Open == {r \in Requests : prompt[r] = "open"}
Ids(records) == {x.id : x \in records}

Kind(r) == IF r \in given.commands THEN "command" ELSE IF r \in given.changes THEN "change" ELSE "question"
\* It is decided with one of two buttons, not answered.
IsDecided(r) == Kind(r) # "question"
SwitchOf(r) == IF Kind(r) = "change" /\ ~Has("itsOwnSwitch") THEN "command" ELSE Kind(r)
\* Kage looks at the switch each time, whatever it knew before.
IsOff(r, guard) == SwitchOf(r) \notin given.on /\ Has(guard)
Allows(tap) == taps[tap].button = "allow"

Init ==
  /\ prompt = [r \in Requests |-> "none"] /\ took = [r \in Requests |-> NoTap]
  /\ hook = [r \in Requests |-> "none"] /\ pipe = [r \in Requests |-> NoTap]
  /\ kage = [run |-> 1, isUp |-> TRUE, count |-> 0, open |-> {}, reads |-> {}, looks |-> {}, answers |-> {}]
  /\ frame = NoFrame /\ wire = {} /\ back = {}
  /\ list = {} /\ card = NoCard /\ aim = Still /\ taps = <<>>
  /\ handed = {}
  /\ tab = [mine |-> TRUE, other |-> FALSE, moves |-> 0]
  /\ found = [r \in Requests |-> [at |-> "none", run |-> 0, alone |-> FALSE]]
  /\ given \in [commands : Commands, changes : Changes, asks : Apps, on : {Kinds}]
  /\ given.commands \cap given.changes = {}
  \* An app that doesn't ask for a kind never gets a card for it; its questions are Answer.cfg.
  /\ \/ \A r \in Requests : IsDecided(r) => Kind(r) \in given.asks
     \/ \A r \in Requests : IsDecided(r)
  /\ disk = [at |-> 1, holds |-> 1] /\ dropped = {}

(* Claude and the person at the Mac *)

Asks ==
  /\ \E r \in Requests :
       /\ prompt[r] = "none" /\ \A q \in Requests : q < r => prompt[q] # "none"
       /\ Cardinality(Open) < 2
       /\ prompt' = [prompt EXCEPT ![r] = "open"] /\ hook' = [hook EXCEPT ![r] = "asks"]
  /\ UNCHANGED <<took, pipe, kage, between, phone, handed, tab, found, given, file>>

MacAnswers(r) ==
  /\ prompt[r] = "open" /\ prompt' = [prompt EXCEPT ![r] = "mac"]
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given, file>>

ClaudeEnds ==
  /\ Open # {} /\ prompt' = [r \in Requests |-> IF prompt[r] = "open" THEN "over" ELSE prompt[r]]
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given, file>>

\* Claude makes the change some time after it was allowed, and doesn't look whether the file is still the same.
IsAboutToWrite(r) == Kind(r) = "change" /\ prompt[r] = "hook" /\ took[r] > 0 /\ Allows(took[r])

ClaudeWrites(r) ==
  /\ IsAboutToWrite(r) /\ prompt' = [prompt EXCEPT ![r] = "written"]
  /\ disk' = [at |-> 1, holds |-> 2]
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given, dropped>>

(* The file. It is changed, replaced, removed or made again, or a folder above it becomes a link
   or stops being one. The other place holds the same bytes, which is the worst that can happen.
   TouchesAnytime: at any moment while Kage has a card for it. Otherwise only while Kage has an allowance for it that
   it hasn't decided: a touch changes nothing but what the last look sees, so every earlier one is the same as one
   just then. *)

Files == {[at |-> 1, holds |-> bytes] : bytes \in 0..2} \cup {[at |-> 2, holds |-> 1]}

SomebodyWillLook ==
  \/ \E x \in kage.open : Kind(x.req) = "change" /\ (TouchesAnytime \/ \E look \in kage.looks : look.answer.id = x.id)
  \/ TouchesAnytime /\ \E x \in kage.reads : Kind(x.req) = "change"

IsTouched ==
  /\ SomebodyWillLook \/ \E r \in given.changes : IsAboutToWrite(r)
  /\ disk' \in Files \ {disk}
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, given, dropped>>

(* The hook *)

Prints(r, answer) ==
  IF prompt[r] = "open" /\ answer # NoTap
  THEN prompt' = [prompt EXCEPT ![r] = "hook"] /\ took' = [took EXCEPT ![r] = answer]
  ELSE UNCHANGED claude

\* The hook sends the surface id alone and learns which running Kages say the tab is theirs.
HookFinds(r) ==
  /\ hook[r] = "asks"
  /\ LET says == (IF kage.isUp /\ tab.mine THEN {"main"} ELSE {}) \cup (IF tab.other THEN {"other"} ELSE {})
     IN /\ says # {} /\ (Has("oneOwner") => Cardinality(says) = 1)
        /\ \E at \in says : found' = [found EXCEPT ![r] = [at |-> at, run |-> kage.run, alone |-> Cardinality(says) = 1]]
  /\ hook' = [hook EXCEPT ![r] = "found"]
  /\ UNCHANGED <<claude, pipe, kage, between, phone, handed, tab, given, file>>

\* The content goes only to the Kage that said "mine"; a Kage that quit since is a socket nobody answers.
HookTellsOther(r) ==
  /\ hook[r] = "found" /\ found[r].at = "other" /\ tab.other
  /\ hook' = [hook EXCEPT ![r] = "elsewhere"]
  /\ UNCHANGED <<claude, pipe, kage, between, phone, handed, tab, found, given, file>>

HookConnects(r) ==
  /\ hook[r] = "found" /\ found[r].at = "main" /\ kage.isUp /\ kage.run = found[r].run
  /\ (Has("asksAgain") => tab.mine) /\ ~IsOff(r, "onAtTheAsk")
  /\ LET id == IF Has("ownIds") THEN r ELSE kage.count + 1
         \* What the app will show: the hook's input, or what Claude's screen and state say just then.
         shows == IF Has("shownIsAsked") \/ Open = {} THEN r ELSE Max(Open)
         isChange == Kind(r) = "change"
         request == [id |-> id, req |-> r, shows |-> shows, from |-> IF isChange THEN disk ELSE NoFile, isMissed |-> FALSE]
     IN kage' = [kage EXCEPT !.count = @ + 1, !.open = @ \cup IF isChange THEN {} ELSE {request},
                             !.reads = @ \cup IF isChange THEN {request} ELSE {}]
  /\ hook' = [hook EXCEPT ![r] = "waits"]
  /\ UNCHANGED <<claude, pipe, between, phone, handed, tab, found, given, file>>

\* For whatever reason, at any time: Claude ended it, Claude no longer waits, Kage is gone or refused, time is up.
HookEnds(r) ==
  /\ hook[r] \in {"asks", "found", "waits", "elsewhere"} /\ pipe[r] = NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"]
  /\ Prints(r, IF Has("silentEnd") THEN NoTap ELSE Nobody)
  /\ UNCHANGED <<pipe, kage, between, phone, handed, tab, found, given, file>>

HookReads(r) ==
  /\ hook[r] = "waits" /\ pipe[r] # NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"] /\ pipe' = [pipe EXCEPT ![r] = NoTap]
  /\ Prints(r, pipe[r])
  /\ UNCHANGED <<kage, between, phone, handed, tab, found, given, file>>

HookIsKilled(r) ==
  /\ hook[r] = "waits" /\ pipe[r] # NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"] /\ pipe' = [pipe EXCEPT ![r] = NoTap]
  /\ UNCHANGED <<claude, kage, between, phone, handed, tab, found, given, file>>

(* Kage *)

\* One switch in an order: what turning off one kind does to another shows with one.
TurnsTheSwitchOff(kind) ==
  /\ given.on = Kinds /\ given' = [given EXCEPT !.on = @ \ {kind}]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, file>>

\* Turning it off closes the open requests of its own kind, and no other.
KageCloses ==
  /\ \E x \in kage.open : Kind(x.req) \notin given.on
  /\ kage' = [kage EXCEPT !.open = {x \in @ : Kind(x.req) \in given.on}]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given, file>>

TabLeaves ==
  /\ tab.mine /\ tab.moves < MaxMoves /\ tab' = [tab EXCEPT !.mine = FALSE, !.moves = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, found, given, file>>

OtherHasTheTab ==
  /\ ~tab.other /\ tab.moves < MaxMoves /\ tab' = [tab EXCEPT !.other = TRUE, !.moves = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, found, given, file>>

\* The card for a change comes when Kage has worked it out. Until then much can have happened.
KageHasRead(x) ==
  /\ x \in kage.reads
  /\ kage' = [kage EXCEPT !.reads = @ \ {x}, !.open = @ \cup IF IsOff(x.req, "onAfterReading") THEN {} ELSE {x}]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given, file>>

HookIsGone(requests) == {x \in requests : hook[x.req] = "ended" /\ ~x.isMissed}

\* Kage hears once that a hook is gone. Heard while it still reads and not kept, it is missed for good.
KageNotices ==
  /\ Has("goesWithItsHook") /\ HookIsGone(kage.open \cup kage.reads) # {}
  /\ kage' = [kage EXCEPT !.open = @ \ HookIsGone(@),
                          !.reads = IF Has("noticesWhileItReads") THEN @ \ HookIsGone(@)
                                    ELSE {[x EXCEPT !.isMissed = @ \/ hook[x.req] = "ended"] : x \in kage.reads}]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given, file>>

KageQuits ==
  /\ kage.isUp /\ kage.run < MaxRuns
  /\ kage' = [kage EXCEPT !.isUp = FALSE, !.count = 0, !.open = {}, !.reads = {}, !.looks = {}, !.answers = {}]
  /\ back' = back \cup {[tap |-> look.answer.tap, kind |-> "lost"] : look \in {l \in kage.looks : ~l.answer.mute}}
  /\ UNCHANGED <<claude, hook, pipe, frame, wire, phone, handed, tab, found, given, file>>

KageStarts ==
  /\ ~kage.isUp /\ kage' = [kage EXCEPT !.isUp = TRUE, !.run = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given, file>>

\* A connection that was made to an earlier run of Kage is not in kage.open any more.
Asked(id) ==
  IF Has("byId") THEN {x \in kage.open : x.id = id}
  ELSE IF kage.open = {} THEN {} ELSE {CHOOSE x \in kage.open : \A y \in kage.open : x.req >= y.req}

CanHandOver(x) == (~Has("looksFirst") \/ hook[x.req] = "waits") /\ ~IsOff(x.req, "onAtTheAnswer")

Reply(m, kind) == IF m.mute THEN back ELSE back \cup {[tap |-> m.tap, kind |-> kind]}

NeedsALook(x, tap) == Kind(x.req) = "change" /\ (Allows(tap) \/ ~Has("onlyAllowLooks"))

\* An allowance Kage has taken in. saw: what a look at that moment would find. Without the guard it is what decides,
\* although Kage works something out before it hands over.
TakesIn(m) == [answer |-> m, saw |-> IF Has("looksLast") THEN NoFile ELSE disk, isOver |-> FALSE]

\* The last look: whatever the card was made from, only the file that is there now counts.
Sees(look) == IF Has("looksLast") THEN disk ELSE look.saw
IsTheSame(x, seen) ==
  \/ ~Has("looksAgain")
  \/ IF Has("byPlace") THEN seen = x.from ELSE seen.holds = x.from.holds

HandsOver(m, x, looks) ==
  /\ pipe' = IF hook[x.req] = "waits" THEN [pipe EXCEPT ![x.req] = m.tap] ELSE pipe
  /\ handed' = handed \cup {[req |-> x.req, tap |-> m.tap, isRead |-> hook[x.req] = "waits",
                              isAsShown |-> Kind(x.req) = "change" /\ Allows(m.tap) => disk = x.from]}
  /\ kage' = [kage EXCEPT !.open = IF Has("onceOnly") THEN @ \ {x} ELSE @, !.looks = looks,
                          !.answers = @ \cup {[id |-> m.id, tap |-> m.tap, isDropped |-> FALSE]}]
  /\ back' = Reply(m, "sent")
  /\ UNCHANGED dropped

\* Kage closes the connection of the hook, which ends without a word (HookEnds). The prompt on the Mac stays.
Drops(m, x, looks) ==
  /\ LET drop == [id |-> m.id, tap |-> m.tap, isDropped |-> TRUE]
     IN kage' = [kage EXCEPT !.open = IF Has("closesAtTheDrop") THEN @ \ {x} ELSE @, !.looks = looks,
                             !.answers = IF Has("remembersTheDrop") THEN @ \cup {drop} ELSE @]
  /\ dropped' = dropped \cup {[req |-> x.req, tap |-> m.tap, run |-> kage.run]}
  /\ back' = Reply(m, "changed")
  /\ UNCHANGED <<pipe, handed>>

\* A drop answered nobody, so another tap hears that the request is closed, not that somebody was first.
Again(earlier, m) ==
  CASE \E a \in earlier : a.tap = m.tap /\ a.isDropped -> "changed"
    [] \E a \in earlier : a.tap = m.tap -> "sent"
    [] (\E a \in earlier : a.isDropped) /\ Has("dropIsNoAnswer") -> "closed"
    [] OTHER -> "other"

KeepsLooking(looks) == kage' = [kage EXCEPT !.looks = looks] /\ UNCHANGED <<pipe, back, handed, dropped>>

\* What Kage says to an answer, unless Meets decides about the request it is for.
Answers(m, looks, Meets(_)) ==
  LET earlier == {a \in kage.answers : a.id = m.id}
      asked == Asked(m.id)
      Tells(kind) == back' = Reply(m, kind) /\ kage' = [kage EXCEPT !.looks = looks] /\ UNCHANGED <<pipe, handed, dropped>>
  IN IF earlier # {} /\ Has("onceOnly") THEN Tells(Again(earlier, m))
     ELSE IF \E x \in asked : CanHandOver(x) THEN \E x \in asked : Meets(x)
     ELSE Tells("closed")

Receives(m) ==
  /\ m \in wire /\ wire' = wire \ {m}
  /\ LET Meets(x) == IF NeedsALook(x, m.tap) THEN KeepsLooking(kage.looks \cup {TakesIn(m)})
                     ELSE HandsOver(m, x, kage.looks)
     IN Answers(m, kage.looks, Meets)
  /\ UNCHANGED <<claude, hook, frame, phone, tab, found, given, disk>>

\* Whatever was so when Kage took the allowance in is asked anew. The look is the last thing before the hand-over: both
\* are this one step.
LooksLast(look) ==
  /\ look \in kage.looks /\ ~look.isOver
  /\ LET m == look.answer
         others == kage.looks \ {look}
         Meets(x) == IF ~IsTheSame(x, Sees(look)) THEN Drops(m, x, others)
                     ELSE IF Has("inOneStep") THEN HandsOver(m, x, others)
                     ELSE KeepsLooking(others \cup {[look EXCEPT !.isOver = TRUE]})
     IN Answers(m, others, Meets)
  /\ UNCHANGED <<claude, hook, frame, wire, phone, tab, found, given, disk>>

\* What an await between the last look and the hand-over would allow: anything happens in between.
HandsOverLater(look) ==
  /\ look \in kage.looks /\ look.isOver
  /\ \E x \in Asked(look.answer.id) : CanHandOver(x) /\ HandsOver(look.answer, x, kage.looks \ {look})
  /\ UNCHANGED <<claude, hook, frame, wire, phone, tab, found, given, disk>>

(* The connections. An answer can be lost on the way, reach Kage after all, or be taken with its reply lost. *)

AnswerBreaks(m, isLost) ==
  /\ m \in wire /\ ~m.mute
  /\ wire' = (wire \ {m}) \cup IF isLost THEN {} ELSE {[m EXCEPT !.mute = TRUE]}
  /\ back' = back \cup {[tap |-> m.tap, kind |-> "lost"]}
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, phone, handed, tab, found, given, file>>

ReplyIsLost(a) ==
  /\ a \in back /\ a.kind # "lost" /\ back' = (back \ {a}) \cup {[a EXCEPT !.kind = "lost"]}
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, wire, phone, handed, tab, found, given, file>>

\* A list for an app that didn't say it can show a kind leaves that kind out.
Listed == {x \in kage.open : /\ Kind(x.req) \in given.on
                             /\ IsDecided(x.req) /\ Has("onlyToThoseWhoAsk") => Kind(x.req) \in given.asks}

Records == {[id |-> x.id, shows |-> x.shows] : x \in Listed}

Lists ==
  /\ frame = NoFrame /\ Records # list
  /\ frame' = Records
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, phone, handed, tab, found, given, file>>

ListIsLost ==
  /\ frame # NoFrame /\ frame' = NoFrame
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, phone, handed, tab, found, given, file>>

(* The app and the person holding it *)

Draws(x) == [id |-> x.id, shows |-> x.shows, isSeen |-> FALSE, isSettled |-> FALSE, isLive |-> TRUE]
First(records) == Draws(CHOOSE x \in records : \A y \in records : x.id <= y.id)

After(records) == IF Has("wholeLists") THEN records ELSE list \cup records

ListArrives ==
  /\ frame # NoFrame /\ frame' = NoFrame
  /\ list' = After(frame)
  /\ card' = IF card # NoCard /\ card.id \in Ids(list') THEN card
             ELSE IF card # NoCard /\ Has("keepsItsPlace") THEN [card EXCEPT !.isLive = FALSE, !.isSeen = FALSE, !.isSettled = FALSE]
             ELSE IF list' = {} THEN NoCard ELSE First(list')
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, aim, taps, handed, tab, found, given, file>>

\* The person puts a closed card away; the next one takes the place only now.
PutsAway ==
  /\ card # NoCard /\ ~card.isLive
  /\ card' = IF list = {} THEN NoCard ELSE First(list)
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given, file>>

Aims ==
  /\ aim' = IF card = NoCard \/ ~card.isSeen THEN Else ELSE card.shows
  /\ aim' # aim /\ (card = NoCard \/ card.isLive)
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, card, taps, handed, tab, found, given, file>>

Shows ==
  /\ card.isLive /\ ~card.isSeen
  /\ card' = [card EXCEPT !.isSeen = TRUE]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given, file>>

\* Something covers the card, or it leaves the screen: the 0.7 s start anew once it is back.
Hides ==
  /\ card.isLive /\ card.isSeen
  /\ card' = [card EXCEPT !.isSeen = FALSE, !.isSettled = @ /\ ~Has("settlesAgain")]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given, file>>

\* In 0.7 s a finger that was on its way to what stood there before has come down.
Settles ==
  /\ card.isLive /\ ~card.isSettled /\ (card.isSeen \/ ~Has("settlesAgain"))
  /\ card' = [card EXCEPT !.isSettled = TRUE]
  /\ aim' = IF aim = card.shows THEN aim ELSE Still
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, taps, handed, tab, found, given, file>>

IsDone(t) == t.says \in {"notSent", "unknown", "other"}

\* A finger that comes down where it was going hits the button it was going to; any other hits either.
Buttons == IF IsDecided(card.shows) THEN {"allow", "deny"} ELSE {"answer"}

\* After a drop the same words stand in the card until the list without the request closes it, and no tap counts.
MayTapAgain(t) == IsDone(t) \/ (t.says = "changed" /\ ~Has("dropIsFinal"))

TapLands ==
  /\ aim # Still /\ aim' = Still
  /\ IF /\ card.isLive /\ card.isSeen /\ Len(taps) < MaxTaps
        /\ card.isSettled \/ ~Has("settles")
        /\ \A i \in DOMAIN taps : taps[i].id = card.id => MayTapAgain(taps[i])
     THEN \E button \in Buttons :
            taps' = Append(taps, [id |-> card.id, meant |-> aim, button |-> button, says |-> "held", tries |-> 0])
     ELSE UNCHANGED taps
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, card, handed, tab, found, given, file>>

\* The connection for answers opens only now, so time passes between the tap and this.
Sends(i) ==
  /\ \/ taps[i].says = "held"
     \/ /\ taps[i].says = "unknown" /\ taps[i].tries < MaxTries
  /\ LET id == IF Has("boundAtTheTap") \/ card = NoCard THEN taps[i].id ELSE card.id
     IN /\ wire' = wire \cup {[tap |-> i, id |-> id, try |-> taps[i].tries + 1, mute |-> FALSE]}
        /\ taps' = [taps EXCEPT ![i].says = "sending", ![i].tries = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, back, list, card, aim, handed, tab, found, given, file>>

Says(tap, kind) ==
  CASE kind = "sent" -> IF Has("onlySent") THEN "sent" ELSE "answered"
    [] kind = "lost" -> "unknown"
    [] kind = "closed" /\ tap.tries > 1 /\ Has("staysUnknown") -> "unknown"
    [] kind = "closed" -> "notSent"
    [] OTHER -> kind

ReplyArrives(a) ==
  /\ a \in back /\ back' = back \ {a}
  /\ taps' = [taps EXCEPT ![a.tap].says = Says(taps[a.tap], a.kind)]
  \* The two buttons of a command or a change come back below the line that says what became of the tap.
  /\ LET comeBack == card # NoCard /\ card.isLive /\ IsDecided(card.shows) /\ taps[a.tap].id = card.id
                     /\ MayTapAgain(taps'[a.tap])
     IN /\ card' = IF comeBack /\ Has("settlesAfterAReply") THEN [card EXCEPT !.isSettled = FALSE] ELSE card
        /\ aim' = IF comeBack /\ aim = card.shows THEN Else ELSE aim
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, wire, list, handed, tab, found, given, file>>

Next ==
  \/ Asks \/ ClaudeEnds
  \/ \E r \in Requests : MacAnswers(r) \/ HookConnects(r) \/ HookEnds(r) \/ HookReads(r) \/ HookIsKilled(r)
  \/ \E r \in Requests : HookFinds(r) \/ HookTellsOther(r)
  \/ KageNotices \/ KageQuits \/ KageStarts \/ TabLeaves \/ OtherHasTheTab \/ KageCloses
  \/ \E kind \in Switches : TurnsTheSwitchOff(kind)
  \/ \E x \in kage.reads : KageHasRead(x)
  \/ \E look \in kage.looks : LooksLast(look) \/ HandsOverLater(look)
  \/ IsTouched \/ \E r \in given.changes : ClaudeWrites(r)
  \/ \E m \in wire : Receives(m) \/ AnswerBreaks(m, TRUE) \/ AnswerBreaks(m, FALSE)
  \/ \E a \in back : ReplyIsLost(a) \/ ReplyArrives(a)
  \/ Lists \/ ListIsLost \/ ListArrives
  \/ PutsAway \/ Aims \/ Shows \/ Hides \/ Settles \/ TapLands
  \/ \E i \in DOMAIN taps : Sends(i)

Spec == Init /\ [][Next]_vars

(* What must hold *)

\* An answer reaches only the request the person had read when they tapped.
OnlyWhatWasMeant == \A h \in handed : taps[h.tap].meant = h.req

ClaudeTakesWhatWasMeant == \A r \in Requests : took[r] > 0 => taps[took[r]].meant = r

NothingWithoutATap == \A r \in Requests : took[r] # Nobody

\* What the hook tells Claude Code for a tap. Without the guard it knows only that somebody tapped.
Runs(r) == IsDecided(r) /\ took[r] # NoTap /\ (~Has("saysWhich") \/ took[r] = Nobody \/ Allows(took[r]))

\* A command runs and a file is changed only by a tap on Allow Once, made on its own card.
RunsOnlyWhatWasAllowed ==
  \A r \in Requests : Runs(r) => took[r] > 0 /\ Allows(took[r]) /\ taps[took[r]].meant = r

\* An app that didn't say it can show a kind never gets one.
OnlyToThoseWhoAsk == \A x \in frame \cup list \cup {card} : IsDecided(x.shows) => Kind(x.shows) \in given.asks

\* Kage hands an allowance over only when its last look found the file the card was made from, at the same place.
OnlyTheFileShown == \A h \in handed : h.isAsShown

\* A Don't Allow goes through whatever became of the file.
OnlyAnAllowanceIsDropped == \A d \in dropped : Allows(d.tap)

\* After a drop the hook says nothing for the request, and no card comes for it any more.
ADropIsTheEnd ==
  \A d \in dropped : took[d.req] = NoTap /\ (d.run = kage.run => \A x \in kage.open \cup kage.reads : x.req # d.req)

\* The same tap sent again hears the same, for as long as this Kage runs.
TheSameTapHearsTheSame ==
  \A a \in back, d \in dropped :
    a.tap = d.tap /\ a.kind # "lost" /\ kage.isUp /\ d.run = kage.run => a.kind = "changed"

NoTapAfterADrop ==
  [][\A i \in DOMAIN taps' \ DOMAIN taps, j \in DOMAIN taps : taps[j].id = taps'[i].id => taps[j].says # "changed"]_taps

\* Not claimed, and TLC finds it broken: Claude doesn't look at the file again after Kage did.
UntouchedUntilWritten ==
  [][disk' # disk => \A r \in Requests : IsAboutToWrite(r) => prompt'[r] = "written"]_<<disk, claude, taps, given>>

AtMostOnce == \A g, h \in handed : g.req = h.req \/ g.tap = h.tap => g = h

\* Word of "sent" means a hook that could still read it got the answer.
NeverIntoTheVoid == \A h \in handed : h.isRead

SaysOnlyWhatIsKnown ==
  \A i \in DOMAIN taps :
    /\ taps[i].says = "sent" => \E h \in handed : h.tap = i
    /\ taps[i].says \in {"notSent", "other", "changed"} => \A h \in handed : h.tap # i
    /\ taps[i].says = "other" => \E h \in handed : taps[h.tap].id = taps[i].id
    /\ taps[i].says = "changed" => \E d \in dropped : d.tap = i
    /\ taps[i].says = "answered" => \E r \in Requests : took[r] = i

\* A card whose hook is gone loses its buttons: something that takes them away is still to come.
ClosedCardsClose ==
  (card # NoCard /\ card.isLive /\ \A x \in kage.open : x.id = card.id => hook[x.req] = "ended")
    => \/ ENABLED KageNotices
       \/ /\ card.id \notin Ids(After(Records))
          /\ frame # NoFrame \/ Records # list

\* A Kage is told a question only for a tab it has, and only when no other Kage said "mine" too.
ToldOnlyItsOwner ==
  [][\A x \in (kage'.open \cup kage'.reads) \ (kage.open \cup kage.reads) :
        ~x.isMissed => tab.mine /\ found[x.req].alone]_<<kage, tab, found>>

\* Once the switch of a kind is off Kage takes no request of it any more and hands no answer to one over.
NothingAfterTheSwitch ==
  [][/\ \A x \in kage'.open \ kage.open : Kind(x.req) \in given.on
     /\ \A h \in handed' \ handed : Kind(h.req) \in given.on]_<<kage, handed, given>>

\* Nothing takes the place of a card that still has its buttons.
ReadInPeace == [][card # NoCard /\ card'.id # card.id => ~card.isLive]_card

\* A bound for Allow.cfg: Kage starting anew, an answer sent again and a second tap, one of them in an order.
\* Answer.cfg has all three in one.
Extras ==
  {x \in {"run", "try", "tap"} :
    \/ x = "run" /\ kage.run > 1
    \/ x = "try" /\ \E i \in DOMAIN taps : taps[i].tries > 1
    \/ x = "tap" /\ Len(taps) > 1}

OneAtATime == Cardinality(Extras) <= 1

\* The bound for Change.cfg: with two requests one of these too, the switch turned off, or an app that doesn't ask for
\* changes. With one request and one tap all of them together, because Kage forgets a drop when it quits.
OneAtATimeBesideAnother ==
  \/ Cardinality(Extras \cup {k \in Kinds : k \notin given.on} \cup {k \in {"change"} : k \notin given.asks}) <= 1
  \/ Len(taps) <= 1 /\ \A r \in Requests : r > 1 => prompt[r] = "none"
====
