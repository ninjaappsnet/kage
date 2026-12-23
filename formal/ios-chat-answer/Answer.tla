---- MODULE Answer ----
(* Claude asks a question on the Mac, or for permission to run a command, and it is answered
   from an iPhone or iPad.
   Made before the code: contract ios-chat-answer, R1, its design.md has the rest; the
   commands: contract ios-chat-allow, R1.
   What is given:
     given    commands: the requests that ask to run a command, the others are questions.
              asks: the app says that it can show commands; an app from before never does.
              isOn: the person's switch for commands, on until they turn it off
   Claude on the Mac:
     prompt   each request: not there yet, open, answered at the Mac or by the hook,
              or over because Claude ended. Two can be open at once
     took     the answer Claude took for a request: a tap, or Nobody
   Assumed, because it was measured (FACTS.md): what a hook prints counts only for
   the request it was started for and only while that one is open. An answer at the
   Mac may leave the hook waiting, so Kage may never hear of it.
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
     kage     open: the requests it knows. answers: which tap it handed over for which
              id. Both are gone when it quits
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

CONSTANTS MaxRequests, MaxTaps, MaxRuns, MaxTries, MaxMoves, Commands, Apps, SwitchTurnsOff, Guards

VARIABLES prompt, took, hook, pipe, kage, frame, wire, back, list, card, aim, taps, handed, tab, found, given

claude == <<prompt, took>>
between == <<frame, wire, back>>
phone == <<list, card, aim, taps>>
vars == <<claude, hook, pipe, kage, between, phone, handed, tab, found, given>>

Requests == 1..MaxRequests
Has(g) == g \in Guards
Nobody == -1
NoTap == 0
Else == 0
Still == -1
NoCard == [id |-> 0, shows |-> 0, isSeen |-> FALSE, isSettled |-> FALSE, isLive |-> FALSE]
NoFrame == {[id |-> 0, shows |-> 0]}

Min(S) == CHOOSE x \in S : \A y \in S : x <= y
Max(S) == CHOOSE x \in S : \A y \in S : x >= y
Open == {r \in Requests : prompt[r] = "open"}
Ids(records) == {x.id : x \in records}

IsCommand(r) == r \in given.commands
\* Kage looks at the switch each time, whatever it knew before.
IsOff(r, guard) == IsCommand(r) /\ ~given.isOn /\ Has(guard)

Init ==
  /\ prompt = [r \in Requests |-> "none"] /\ took = [r \in Requests |-> NoTap]
  /\ hook = [r \in Requests |-> "none"] /\ pipe = [r \in Requests |-> NoTap]
  /\ kage = [run |-> 1, isUp |-> TRUE, count |-> 0, open |-> {}, answers |-> {}]
  /\ frame = NoFrame /\ wire = {} /\ back = {}
  /\ list = {} /\ card = NoCard /\ aim = Still /\ taps = <<>>
  /\ handed = {}
  /\ tab = [mine |-> TRUE, other |-> FALSE, moves |-> 0]
  /\ found = [r \in Requests |-> [at |-> "none", run |-> 0, alone |-> FALSE]]
  /\ given \in [commands : Commands, asks : Apps, isOn : {TRUE}]
  \* An app from before never gets a card for a command; its questions are Answer.cfg.
  /\ given.asks \/ given.commands = Requests

(* Claude and the person at the Mac *)

Asks ==
  /\ \E r \in Requests :
       /\ prompt[r] = "none" /\ \A q \in Requests : q < r => prompt[q] # "none"
       /\ Cardinality(Open) < 2
       /\ prompt' = [prompt EXCEPT ![r] = "open"] /\ hook' = [hook EXCEPT ![r] = "asks"]
  /\ UNCHANGED <<took, pipe, kage, between, phone, handed, tab, found, given>>

MacAnswers(r) ==
  /\ prompt[r] = "open" /\ prompt' = [prompt EXCEPT ![r] = "mac"]
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given>>

ClaudeEnds ==
  /\ Open # {} /\ prompt' = [r \in Requests |-> IF prompt[r] = "open" THEN "over" ELSE prompt[r]]
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given>>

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
  /\ UNCHANGED <<claude, pipe, kage, between, phone, handed, tab, given>>

\* The content goes only to the Kage that said "mine"; a Kage that quit since is a socket nobody answers.
HookTellsOther(r) ==
  /\ hook[r] = "found" /\ found[r].at = "other" /\ tab.other
  /\ hook' = [hook EXCEPT ![r] = "elsewhere"]
  /\ UNCHANGED <<claude, pipe, kage, between, phone, handed, tab, found, given>>

HookConnects(r) ==
  /\ hook[r] = "found" /\ found[r].at = "main" /\ kage.isUp /\ kage.run = found[r].run
  /\ (Has("asksAgain") => tab.mine) /\ ~IsOff(r, "onAtTheAsk")
  /\ LET id == IF Has("ownIds") THEN r ELSE kage.count + 1
         \* What the app will show: the hook's input, or what Claude's screen and state say just then.
         shows == IF Has("shownIsAsked") \/ Open = {} THEN r ELSE Max(Open)
     IN kage' = [kage EXCEPT !.count = @ + 1, !.open = @ \cup {[id |-> id, req |-> r, shows |-> shows]}]
  /\ hook' = [hook EXCEPT ![r] = "waits"]
  /\ UNCHANGED <<claude, pipe, between, phone, handed, tab, found, given>>

\* For whatever reason, at any time: Claude ended it, Claude no longer waits, Kage is gone or refused, time is up.
HookEnds(r) ==
  /\ hook[r] \in {"asks", "found", "waits", "elsewhere"} /\ pipe[r] = NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"]
  /\ Prints(r, IF Has("silentEnd") THEN NoTap ELSE Nobody)
  /\ UNCHANGED <<pipe, kage, between, phone, handed, tab, found, given>>

HookReads(r) ==
  /\ hook[r] = "waits" /\ pipe[r] # NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"] /\ pipe' = [pipe EXCEPT ![r] = NoTap]
  /\ Prints(r, pipe[r])
  /\ UNCHANGED <<kage, between, phone, handed, tab, found, given>>

HookIsKilled(r) ==
  /\ hook[r] = "waits" /\ pipe[r] # NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"] /\ pipe' = [pipe EXCEPT ![r] = NoTap]
  /\ UNCHANGED <<claude, kage, between, phone, handed, tab, found, given>>

(* Kage *)

TurnsTheSwitchOff ==
  /\ SwitchTurnsOff /\ given.isOn /\ given' = [given EXCEPT !.isOn = FALSE]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found>>

\* Turning it off closes the commands that are open, and no question.
KageCloses ==
  /\ ~given.isOn /\ \E x \in kage.open : IsCommand(x.req)
  /\ kage' = [kage EXCEPT !.open = {x \in @ : ~IsCommand(x.req)}]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given>>

TabLeaves ==
  /\ tab.mine /\ tab.moves < MaxMoves /\ tab' = [tab EXCEPT !.mine = FALSE, !.moves = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, found, given>>

OtherHasTheTab ==
  /\ ~tab.other /\ tab.moves < MaxMoves /\ tab' = [tab EXCEPT !.other = TRUE, !.moves = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, found, given>>

HookIsGone == {x \in kage.open : hook[x.req] = "ended"}

KageNotices ==
  /\ Has("goesWithItsHook") /\ HookIsGone # {}
  /\ kage' = [kage EXCEPT !.open = @ \ HookIsGone]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given>>

KageQuits ==
  /\ kage.isUp /\ kage.run < MaxRuns
  /\ kage' = [kage EXCEPT !.isUp = FALSE, !.count = 0, !.open = {}, !.answers = {}]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given>>

KageStarts ==
  /\ ~kage.isUp /\ kage' = [kage EXCEPT !.isUp = TRUE, !.run = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given>>

\* A connection that was made to an earlier run of Kage is not in kage.open any more.
Asked(id) ==
  IF Has("byId") THEN {x \in kage.open : x.id = id}
  ELSE IF kage.open = {} THEN {} ELSE {CHOOSE x \in kage.open : \A y \in kage.open : x.req >= y.req}

CanHandOver(x) == (~Has("looksFirst") \/ hook[x.req] = "waits") /\ ~IsOff(x.req, "onAtTheAnswer")

Reply(m, kind) == IF m.mute THEN back ELSE back \cup {[tap |-> m.tap, kind |-> kind]}

Receives(m) ==
  /\ m \in wire /\ wire' = wire \ {m}
  /\ LET earlier == {a \in kage.answers : a.id = m.id}
         asked == Asked(m.id)
     IN IF earlier # {} /\ Has("onceOnly")
        THEN /\ back' = Reply(m, IF \E a \in earlier : a.tap = m.tap THEN "sent" ELSE "other")
             /\ UNCHANGED <<pipe, kage, handed, tab, found, given>>
        ELSE IF \E x \in asked : CanHandOver(x)
        THEN \E x \in asked :
               /\ pipe' = IF hook[x.req] = "waits" THEN [pipe EXCEPT ![x.req] = m.tap] ELSE pipe
               /\ handed' = handed \cup {[req |-> x.req, tap |-> m.tap, isRead |-> hook[x.req] = "waits"]}
               /\ kage' = [kage EXCEPT !.open = IF Has("onceOnly") THEN @ \ {x} ELSE @,
                                       !.answers = @ \cup {[id |-> m.id, tap |-> m.tap]}]
               /\ back' = Reply(m, "sent")
        ELSE back' = Reply(m, "closed") /\ UNCHANGED <<pipe, kage, handed, tab, found, given>>
  /\ UNCHANGED <<claude, hook, frame, phone, tab, found, given>>

(* The connections. An answer can be lost on the way, reach Kage after all, or be taken with its reply lost. *)

AnswerBreaks(m, isLost) ==
  /\ m \in wire /\ ~m.mute
  /\ wire' = (wire \ {m}) \cup IF isLost THEN {} ELSE {[m EXCEPT !.mute = TRUE]}
  /\ back' = back \cup {[tap |-> m.tap, kind |-> "lost"]}
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, phone, handed, tab, found, given>>

ReplyIsLost(a) ==
  /\ a \in back /\ a.kind # "lost" /\ back' = (back \ {a}) \cup {[a EXCEPT !.kind = "lost"]}
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, wire, phone, handed, tab, found, given>>

\* A list for an app that didn't say it can show commands leaves them out.
Listed == {x \in kage.open : IsCommand(x.req) => given.isOn /\ (given.asks \/ ~Has("onlyToThoseWhoAsk"))}

Records == {[id |-> x.id, shows |-> x.shows] : x \in Listed}

Lists ==
  /\ frame = NoFrame /\ Records # list
  /\ frame' = Records
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, phone, handed, tab, found, given>>

ListIsLost ==
  /\ frame # NoFrame /\ frame' = NoFrame
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, phone, handed, tab, found, given>>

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
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, aim, taps, handed, tab, found, given>>

\* The person puts a closed card away; the next one takes the place only now.
PutsAway ==
  /\ card # NoCard /\ ~card.isLive
  /\ card' = IF list = {} THEN NoCard ELSE First(list)
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given>>

Aims ==
  /\ aim' = IF card = NoCard \/ ~card.isSeen THEN Else ELSE card.shows
  /\ aim' # aim /\ (card = NoCard \/ card.isLive)
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, card, taps, handed, tab, found, given>>

Shows ==
  /\ card.isLive /\ ~card.isSeen
  /\ card' = [card EXCEPT !.isSeen = TRUE]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given>>

\* Something covers the card, or it leaves the screen: the 0.7 s start anew once it is back.
Hides ==
  /\ card.isLive /\ card.isSeen
  /\ card' = [card EXCEPT !.isSeen = FALSE, !.isSettled = @ /\ ~Has("settlesAgain")]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given>>

\* In 0.7 s a finger that was on its way to what stood there before has come down.
Settles ==
  /\ card.isLive /\ ~card.isSettled /\ (card.isSeen \/ ~Has("settlesAgain"))
  /\ card' = [card EXCEPT !.isSettled = TRUE]
  /\ aim' = IF aim = card.shows THEN aim ELSE Still
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, taps, handed, tab, found, given>>

IsDone(t) == t.says \in {"notSent", "unknown", "other"}

\* A finger that comes down where it was going hits the button it was going to; any other hits either.
Buttons == IF IsCommand(card.shows) THEN {"allow", "deny"} ELSE {"answer"}

TapLands ==
  /\ aim # Still /\ aim' = Still
  /\ IF /\ card.isLive /\ card.isSeen /\ Len(taps) < MaxTaps
        /\ card.isSettled \/ ~Has("settles")
        /\ \A i \in DOMAIN taps : taps[i].id = card.id => IsDone(taps[i])
     THEN \E button \in Buttons :
            taps' = Append(taps, [id |-> card.id, meant |-> aim, button |-> button, says |-> "held", tries |-> 0])
     ELSE UNCHANGED taps
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, card, handed, tab, found, given>>

\* The connection for answers opens only now, so time passes between the tap and this.
Sends(i) ==
  /\ \/ taps[i].says = "held"
     \/ /\ taps[i].says = "unknown" /\ taps[i].tries < MaxTries
  /\ LET id == IF Has("boundAtTheTap") \/ card = NoCard THEN taps[i].id ELSE card.id
     IN /\ wire' = wire \cup {[tap |-> i, id |-> id, try |-> taps[i].tries + 1, mute |-> FALSE]}
        /\ taps' = [taps EXCEPT ![i].says = "sending", ![i].tries = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, back, list, card, aim, handed, tab, found, given>>

Says(tap, kind) ==
  CASE kind = "sent" -> IF Has("onlySent") THEN "sent" ELSE "answered"
    [] kind = "lost" -> "unknown"
    [] kind = "closed" /\ tap.tries > 1 /\ Has("staysUnknown") -> "unknown"
    [] kind = "closed" -> "notSent"
    [] OTHER -> kind

ReplyArrives(a) ==
  /\ a \in back /\ back' = back \ {a}
  /\ taps' = [taps EXCEPT ![a.tap].says = Says(taps[a.tap], a.kind)]
  \* The two buttons of a command come back below the line that says what became of the tap.
  /\ LET comeBack == card # NoCard /\ card.isLive /\ IsCommand(card.shows) /\ taps[a.tap].id = card.id /\ IsDone(taps'[a.tap])
     IN /\ card' = IF comeBack /\ Has("settlesAfterAReply") THEN [card EXCEPT !.isSettled = FALSE] ELSE card
        /\ aim' = IF comeBack /\ aim = card.shows THEN Else ELSE aim
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, wire, list, handed, tab, found, given>>

Next ==
  \/ Asks \/ ClaudeEnds
  \/ \E r \in Requests : MacAnswers(r) \/ HookConnects(r) \/ HookEnds(r) \/ HookReads(r) \/ HookIsKilled(r)
  \/ \E r \in Requests : HookFinds(r) \/ HookTellsOther(r)
  \/ KageNotices \/ KageQuits \/ KageStarts \/ TabLeaves \/ OtherHasTheTab \/ TurnsTheSwitchOff \/ KageCloses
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
Runs(r) == IsCommand(r) /\ took[r] # NoTap /\ (~Has("saysWhich") \/ took[r] = Nobody \/ taps[took[r]].button = "allow")

\* A command runs only by a tap on Allow once, made on its own card.
RunsOnlyWhatWasAllowed ==
  \A r \in Requests : Runs(r) => took[r] > 0 /\ taps[took[r]].button = "allow" /\ taps[took[r]].meant = r

\* An app that didn't say it can show commands never gets one.
OnlyToThoseWhoAsk == given.asks \/ \A x \in frame \cup list \cup {card} : ~IsCommand(x.shows)

AtMostOnce == \A g, h \in handed : g.req = h.req \/ g.tap = h.tap => g = h

\* Word of "sent" means a hook that could still read it got the answer.
NeverIntoTheVoid == \A h \in handed : h.isRead

SaysOnlyWhatIsKnown ==
  \A i \in DOMAIN taps :
    /\ taps[i].says = "sent" => \E h \in handed : h.tap = i
    /\ taps[i].says \in {"notSent", "other"} => \A h \in handed : h.tap # i
    /\ taps[i].says = "answered" => \E r \in Requests : took[r] = i

\* A card whose hook is gone loses its buttons: something that takes them away is still to come.
ClosedCardsClose ==
  (card # NoCard /\ card.isLive /\ \A x \in kage.open : x.id = card.id => hook[x.req] = "ended")
    => \/ ENABLED KageNotices
       \/ /\ card.id \notin Ids(After(Records))
          /\ frame # NoFrame \/ Records # list

\* A Kage is told a question only for a tab it has, and only when no other Kage said "mine" too.
ToldOnlyItsOwner == [][\A x \in kage'.open \ kage.open : tab.mine /\ found[x.req].alone]_<<kage, tab, found>>

\* Once the switch is off Kage takes no command any more and hands no answer to one over.
NothingAfterTheSwitch ==
  [][~given.isOn => /\ \A x \in kage'.open \ kage.open : ~IsCommand(x.req)
                    /\ \A h \in handed' \ handed : ~IsCommand(h.req)]_<<kage, handed, given>>

\* Nothing takes the place of a card that still has its buttons.
ReadInPeace == [][card # NoCard /\ card'.id # card.id => ~card.isLive]_card

\* A bound for Allow.cfg: Kage starting anew, an answer sent again and a second tap, one of them in an order.
\* Answer.cfg has all three in one.
OneAtATime ==
  Cardinality({x \in {"run", "try", "tap"} :
    \/ x = "run" /\ kage.run > 1
    \/ x = "try" /\ \E i \in DOMAIN taps : taps[i].tries > 1
    \/ x = "tap" /\ Len(taps) > 1}) <= 1
====
