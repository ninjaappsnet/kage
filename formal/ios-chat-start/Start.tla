------------------------------- MODULE Start -------------------------------
(* Starting Claude in a folder from the iOS app and handing it the first message (contract ios-chat-start).
   One folder on one Mac. A tap on Send makes up to three requests, one after the other: claude-new opens a tab with
   "claude" in it, claude-state follows that tab until its Claude is idle by its own state file, and say types the
   message. The message stays in the app until say carries it, so before that nothing of it can arrive. Say has a
   model of its own (formal/ios-chat-send); here it is a look and a write, with anything in between.
   claude-new and say go over the typing connection, claude-state and the snapshots over the view connection. Each can
   drop at any moment. A request whose connection dropped may still be carried out later (mute: nobody hears its
   answer), or never. Leaving the app, the app's lock and 60 seconds without an idle Claude all end the wait the same
   way (WaitEnds).
   A tab is named by the id the app made for it. Kage opens at most one tab with an id for as long as it runs: once
   that tab is closed, a request with its id opens nothing.
   The constants in Guards name the checks the design rests on; Start.cfg has them all. *)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS MaxTaps, MaxMoves, MaxCloses, Guards

VARIABLES
  opener,    \* per id: the tap whose request opened the tab that is open now, 0 for none
  claude,    \* per id: "none" (slow shell, not found, ended), "asks" (trust, login, a prompt) or "idle"
  talk,      \* per id: the number of its Claude's session, 0 before the first
  talks,     \* sessions of Claude so far
  moves,     \* what Claude, the shell and the person at the Mac did to Claude so far
  used,      \* ids Kage has opened a tab with
  closes,    \* tabs closed at the Mac so far
  opened,    \* per tap: tabs its request opened
  into,      \* per tap: where its message was typed
  news,      \* tab-new requests on their way or running
  ready,     \* word of an idle Claude on its way to the app
  says,      \* say requests on their way or running
  back,      \* answers on their way to the app
  snap,      \* the latest snapshot asked for, with the tabs the app knew of when it asked
  list,      \* the tabs of the latest snapshot that came
  taps,      \* per tap: the id it goes to, what the app says about the message and about the tab
  place,     \* the tab the next Send goes to, 0 for a new one
  known,     \* ids the app knows to have been open
  ids,       \* ids made so far
  troubled   \* something else than a Claude that starts and takes a message has happened

Mac == <<opener, claude, talk, talks, moves, used, closes>>
Facts == <<opened, into>>
Wire == <<news, ready, says, back>>
App == <<taps, place, known, ids>>
View == <<snap, list>>
vars == <<Mac, Facts, Wire, App, View, troubled>>

Taps == 1..MaxTaps
Ids == 1..MaxTaps
Has(guard) == guard \in Guards
NoSnap == [at |-> "none", knew |-> {}, lists |-> {}]
Open == {id \in Ids : opener[id] # 0}
Going == {"opening", "waiting", "saying"}
Tap(i) == taps[i]
Phase(i) == IF i \in DOMAIN taps THEN taps[i].phase ELSE "none"
Trouble == troubled' = TRUE

Init ==
  /\ opener = [id \in Ids |-> 0] /\ claude = [id \in Ids |-> "none"] /\ talk = [id \in Ids |-> 0]
  /\ talks = 0 /\ moves = 0 /\ used = {} /\ closes = 0
  /\ opened = [i \in Taps |-> 0] /\ into = [i \in Taps |-> <<>>]
  /\ news = {} /\ ready = {} /\ says = {} /\ back = {}
  /\ snap = NoSnap /\ list = {}
  /\ taps = <<>> /\ place = 0 /\ known = {} /\ ids = 0
  /\ troubled = FALSE

(* The Mac: Claude, the shell and the person sitting there *)

ClaudeMoves(id, to) ==
  /\ id \in Open /\ moves < MaxMoves /\ to # claude[id]
  /\ claude' = [claude EXCEPT ![id] = to] /\ moves' = moves + 1
  /\ IF claude[id] = "none" THEN talks' = talks + 1 /\ talk' = [talk EXCEPT ![id] = talks + 1]
     ELSE UNCHANGED <<talk, talks>>
  /\ IF claude[id] = "none" /\ to = "idle" THEN UNCHANGED troubled ELSE Trouble
  /\ UNCHANGED <<opener, used, closes, Facts, Wire, App, View>>

PersonCloses(id) ==
  /\ id \in Open /\ closes < MaxCloses /\ closes' = closes + 1
  /\ opener' = [opener EXCEPT ![id] = 0] /\ claude' = [claude EXCEPT ![id] = "none"]
  /\ Trouble
  /\ UNCHANGED <<talk, talks, moves, used, Facts, Wire, App, View>>

(* claude-new. Kage looks whether it knows the id and opens the tab in one step. *)

Answers(request, of, kind) ==
  back' = IF request.mute THEN back ELSE back \cup {[tap |-> request.tap, of |-> of, kind |-> kind]}

KageOpens(n) ==
  /\ n \in news /\ news' = news \ {n}
  /\ used' = used \cup {n.id}
  /\ IF n.id \in used /\ Has("oneTabPerId")
     THEN Answers(n, "new", IF n.id \in Open THEN "there" ELSE "gone") /\ UNCHANGED <<opener, claude, opened>>
     ELSE /\ opener' = [opener EXCEPT ![n.id] = n.tap] /\ claude' = [claude EXCEPT ![n.id] = "none"]
          /\ opened' = [opened EXCEPT ![n.tap] = @ + 1]
          /\ Answers(n, "new", "there")
  /\ UNCHANGED <<talk, talks, moves, closes, into, ready, says, App, View, troubled>>

\* Refused by the gate, or never handed to a connection: certainly nothing was opened.
NewIsRefused(n) ==
  /\ n \in news /\ news' = news \ {n} /\ Answers(n, "new", "refused") /\ Trouble
  /\ UNCHANGED <<Mac, Facts, ready, says, App, View>>

\* The connection drops, the app is left, or Kage doesn't say in time whether it opened the tab.
NewBreaks(n, isLost) ==
  /\ n \in news /\ ~n.mute
  /\ news' = (news \ {n}) \cup IF isLost THEN {} ELSE {[n EXCEPT !.mute = TRUE]}
  /\ back' = back \cup {[tap |-> n.tap, of |-> "new", kind |-> "lost"]} /\ Trouble
  /\ UNCHANGED <<Mac, Facts, ready, says, App, View>>

(* claude-state: the gate reads Claude's state file and looks who has the terminal *)

SeesIdle(i) ==
  /\ Phase(i) = "waiting" /\ Tap(i).id \in Open /\ claude[Tap(i).id] = "idle"
  /\ ready' = ready \cup {[tap |-> i, talk |-> talk[Tap(i).id]]} /\ ready' # ready
  /\ UNCHANGED <<Mac, Facts, news, says, back, App, View, troubled>>

\* The view connection dropped. While the app waits it asks again, and sees the same again.
WordIsLost(r) ==
  /\ r \in ready /\ ready' = ready \ {r} /\ Trouble
  /\ UNCHANGED <<Mac, Facts, news, says, back, App, View>>

(* say: a look, then the write, over one connection to the session of that tab, which ends with the tab *)

SayLooks(s) ==
  /\ s \in says /\ s.at = "look"
  /\ LET isIdle == s.id \in Open /\ claude[s.id] = "idle"
         isTheOne == s.id \in Open /\ talk[s.id] = s.talk IN
     IF s.id \in Open /\ (isIdle \/ ~Has("looks")) /\ (isTheOne \/ ~Has("namesTheTalk"))
     THEN /\ says' = (says \ {s}) \cup {[s EXCEPT !.at = "write", !.sawIdle = isIdle, !.sawTalk = talk[s.id],
                                             !.opener = opener[s.id]]}
          /\ UNCHANGED back
     ELSE says' = says \ {s} /\ Answers(s, "say", "notTyped")
  /\ UNCHANGED <<Mac, Facts, news, ready, App, View, troubled>>

SayWrites(s, kind) ==
  /\ s \in says /\ s.at = "write" /\ says' = says \ {s}
  /\ IF opener[s.id] # s.opener THEN Answers(s, "say", "notTyped") /\ UNCHANGED into
     ELSE /\ into' = [into EXCEPT ![s.tap] = Append(@,
               [id |-> s.id, opener |-> s.opener, sawIdle |-> s.sawIdle, wanted |-> s.talk, talk |-> s.sawTalk,
                met |-> claude[s.id]])]
          /\ Answers(s, "say", kind)
  /\ IF kind = "returned" THEN UNCHANGED troubled ELSE Trouble
  /\ UNCHANGED <<Mac, opened, news, ready, App, View>>

\* Refused by the gate, never handed to a connection, or stopped by one of the checks of ios-chat-send.
SayIsRefused(s) ==
  /\ s \in says /\ says' = says \ {s} /\ Answers(s, "say", "notTyped") /\ Trouble
  /\ UNCHANGED <<Mac, Facts, news, ready, App, View>>

\* The connection drops or the app is left; or the gate ends without a word.
SayBreaks(s, isLost) ==
  /\ s \in says /\ ~s.mute
  /\ says' = (says \ {s}) \cup IF isLost THEN {} ELSE {[s EXCEPT !.mute = TRUE]}
  /\ back' = back \cup {[tap |-> s.tap, of |-> "say", kind |-> "lost"]} /\ Trouble
  /\ UNCHANGED <<Mac, Facts, news, ready, App, View>>

AnswerIsLost(a) ==
  /\ a \in back /\ a.kind # "lost" /\ back' = (back \ {a}) \cup {[a EXCEPT !.kind = "lost"]} /\ Trouble
  /\ UNCHANGED <<Mac, Facts, news, ready, says, App, View>>

(* The app *)

NewSay(i, id, number) ==
  [tap |-> i, id |-> id, talk |-> number, at |-> "look", sawIdle |-> FALSE, sawTalk |-> 0, opener |-> 0,
   mute |-> FALSE]
NewTab(i, id) == [tap |-> i, id |-> id, mute |-> FALSE]

Sends ==
  /\ Len(taps) < MaxTaps /\ \A i \in DOMAIN taps : taps[i].phase \notin Going
  /\ LET i == Len(taps) + 1
         id == IF place # 0 THEN place ELSE ids + 1
         isThere == id \in known IN
     /\ ids' = IF id > ids THEN id ELSE ids
     /\ place' = id
     /\ taps' = Append(taps,
          [id |-> id, phase |-> IF isThere THEN "waiting" ELSE "opening", tab |-> IF isThere THEN "there" ELSE "asked"])
     /\ news' = IF isThere THEN news ELSE news \cup {NewTab(i, id)}
  /\ UNCHANGED <<Mac, Facts, ready, says, back, known, View, troubled>>

\* Only the first answer to a request the app still waits for counts.
HearsOfTheTab(a) ==
  /\ a \in back /\ a.of = "new" /\ back' = back \ {a}
  /\ LET i == a.tap
         again == a.kind = "lost" /\ ~Has("opensOnce") IN
     IF Phase(i) # "opening" THEN UNCHANGED <<taps, place, known, news, says>>
     ELSE /\ known' = IF a.kind = "there" THEN known \cup {Tap(i).id} ELSE known
          /\ taps' = [taps EXCEPT
               ![i].phase = IF a.kind = "there" THEN IF Has("waits") THEN "waiting" ELSE "saying"
                            ELSE IF again THEN "opening" ELSE "back",
               ![i].tab = CASE a.kind = "there" -> "there"
                            [] again -> "asked"
                            [] @ = "there" -> @
                            [] a.kind = "lost" /\ Has("doubtsTheTab") -> "unknown"
                            [] OTHER -> "no"]
          /\ place' = IF a.kind = "gone" \/ (a.kind = "lost" /\ ~again /\ ~Has("asksForTheSameId")) THEN 0
                      ELSE IF a.kind = "there" \/ again \/ Has("keepsTheTab") THEN place ELSE 0
          /\ news' = IF again THEN news \cup {NewTab(i, Tap(i).id)} ELSE news
          /\ says' = IF a.kind = "there" /\ ~Has("waits") THEN says \cup {NewSay(i, Tap(i).id, talk[Tap(i).id])}
                     ELSE says
  /\ UNCHANGED <<Mac, Facts, ready, ids, View, troubled>>

HearsClaudeIsIdle(r) ==
  /\ r \in ready /\ ready' = ready \ {r}
  /\ IF Phase(r.tap) = "waiting" \/ (Phase(r.tap) = "back" /\ ~Has("onlyWhileItWaits"))
     THEN /\ taps' = [taps EXCEPT ![r.tap].phase = "saying"]
          /\ says' = says \cup {NewSay(r.tap, Tap(r.tap).id, r.talk)}
     ELSE UNCHANGED <<taps, says>>
  /\ UNCHANGED <<Mac, Facts, news, back, place, known, ids, View, troubled>>

\* 60 seconds are over, the app is left or locked, or the tab was closed at the Mac.
WaitEnds(i) ==
  /\ Phase(i) = "waiting" /\ taps' = [taps EXCEPT ![i].phase = "back"]
  /\ place' = IF Has("keepsTheTab") THEN place ELSE 0
  /\ Trouble
  /\ UNCHANGED <<Mac, Facts, Wire, known, ids, View>>

\* A tab whose Claude has the message, or may have it, is an ordinary chat from then on.
HearsOfTheMessage(a) ==
  /\ a \in back /\ a.of = "say" /\ back' = back \ {a}
  /\ LET i == a.tap
         again == a.kind = "lost" /\ ~Has("saysOnce")
         next == CASE a.kind = "returned" -> "typed"
                   [] a.kind = "stands" -> "stands"
                   [] again -> "saying"
                   [] a.kind = "lost" /\ Has("doubtsTheMessage") -> "unknown"
                   [] OTHER -> "back" IN
     IF Phase(i) # "saying" THEN UNCHANGED <<taps, place, says>>
     ELSE /\ taps' = [taps EXCEPT ![i].phase = next]
          /\ place' = IF next = "saying" \/ (next = "back" /\ Has("keepsTheTab")) THEN place ELSE 0
          /\ says' = IF again THEN says \cup {NewSay(i, Tap(i).id, talk[Tap(i).id])} ELSE says
  /\ UNCHANGED <<Mac, Facts, news, ready, known, ids, View, troubled>>

(* The snapshots of the view connection. One that is lost is asked for again. *)

AsksForTheList ==
  /\ snap' = [at |-> "asked", knew |-> known, lists |-> {}] /\ snap' # snap
  /\ UNCHANGED <<Mac, Facts, Wire, App, list, troubled>>

KageLists ==
  /\ snap.at = "asked" /\ snap' = [snap EXCEPT !.at = "taken", !.lists = Open]
  /\ UNCHANGED <<Mac, Facts, Wire, App, list, troubled>>

ListArrives ==
  /\ snap.at = "taken" /\ snap' = NoSnap /\ list' = snap.lists
  /\ known' = known \cup snap.lists
  /\ LET sure == IF Has("laterList") THEN snap.knew ELSE known IN
       place' = IF Has("letsGoOfAClosedTab") /\ place \in sure /\ place \notin snap.lists THEN 0 ELSE place
  /\ taps' = [i \in DOMAIN taps |->
       IF Has("learnsFromTheList") /\ taps[i].id \in snap.lists THEN [taps[i] EXCEPT !.tab = "there"] ELSE taps[i]]
  /\ UNCHANGED <<Mac, Facts, Wire, ids, troubled>>

Next ==
  \/ \E id \in Ids : PersonCloses(id) \/ \E to \in {"none", "asks", "idle"} : ClaudeMoves(id, to)
  \/ \E n \in news : KageOpens(n) \/ NewIsRefused(n) \/ NewBreaks(n, TRUE) \/ NewBreaks(n, FALSE)
  \/ \E i \in Taps : SeesIdle(i) \/ WaitEnds(i)
  \/ \E r \in ready : WordIsLost(r) \/ HearsClaudeIsIdle(r)
  \/ \E s \in says :
       \/ SayLooks(s) \/ SayWrites(s, "returned") \/ SayWrites(s, "stands")
       \/ SayIsRefused(s) \/ SayBreaks(s, TRUE) \/ SayBreaks(s, FALSE)
  \/ \E a \in back : AnswerIsLost(a) \/ HearsOfTheTab(a) \/ HearsOfTheMessage(a)
  \/ Sends \/ AsksForTheList \/ KageLists \/ ListArrives

Spec == Init /\ [][Next]_vars

(* What must hold *)

\* Harm: one tap leaves two Claudes working in the folder.
AtMostOneTabPerTap == \A i \in Taps : opened[i] <= 1

\* Harm: Claude gets a message twice for one tap.
AtMostOncePerTap == \A i \in Taps : Len(into[i]) <= 1

\* Harm: the app opens a tab or types a message a second time by itself, after an answer it didn't get.
NothingAgainWithoutATap ==
  [][/\ \A n \in news' \ news : n.mute \/ Len(taps') > Len(taps)
     /\ \A s \in says' \ says : s.mute \/ s.at = "write" \/ taps[s.tap].phase # "saying"]_vars

Typed == UNION {{[tap |-> i, to |-> into[i][k]] : k \in DOMAIN into[i]} : i \in Taps}

\* Harm: the message goes to a Claude in a tab the person didn't mean. Only the tab this tap opened is right, or, when
\* it opened none, the one with its id, which an earlier tap opened and typed nothing into.
OnlyIntoItsTab ==
  \A t \in Typed :
    /\ t.to.id = taps[t.tap].id
    /\ t.to.opener = t.tap \/ (opened[t.tap] = 0 /\ t.to.opener \in 1..t.tap)
    /\ \A u \in Typed : u.tap # t.tap => u.to.id # t.to.id

\* Harm: the words answer the question whether to trust the folder, or run in the shell, though the Mac could know.
NothingWithoutALook == \A t \in Typed : t.to.sawIdle

\* Harm: the tab's Claude ended meanwhile, and the words go to another one that somebody started there.
OnlyTheClaudeThatWasIdle == \A t \in Typed : t.to.talk = t.to.wanted

\* Harm: the text is offered again although Claude has it or gets it later, also from a Claude that is ready only then.
BackMeansNothingWasTyped == \A i \in DOMAIN taps : taps[i].phase = "back" => into[i] = <<>>

\* Harm: the person looks for a tab that isn't there, or opens a second one because the app denies the first.
SaysOnlyWhatIsKnownOfTheTab ==
  \A i \in DOMAIN taps :
    /\ taps[i].tab = "no" => opened[i] = 0
    /\ taps[i].tab = "there" => \E j \in DOMAIN taps : taps[j].id = taps[i].id /\ opened[j] > 0

\* Harm: the Mac lists the tab and the app goes on saying that it may not be there.
ShowsATabTheMacLists == \A i \in DOMAIN taps : taps[i].tab \in {"unknown", "no"} => taps[i].id \notin list

\* Harm: something goes on after the app has said how it ended.
AnOutcomeStays ==
  [][\A i \in DOMAIN taps : taps[i].phase \notin Going => taps'[i].phase = taps[i].phase]_vars

IsUntouched(id) == \A i \in DOMAIN taps : taps[i].id = id => taps[i].phase \notin {"typed", "stands", "unknown"}

\* Harm: every try leaves one more empty Claude behind. Opening one while an earlier tap's tab still waits for its first
\* message is wrong, whichever id it has.
OneEmptyTab ==
  [][\A i \in Taps : opened'[i] > opened[i] =>
       \A id \in Open : opener[id] <= i => ~IsUntouched(id)]_vars

\* Harm: the tab of the last try stands there empty, and the message starts somewhere else.
TheNextSendGoesToTheEmptyTab ==
  [][Len(taps') > Len(taps) => \A id \in Open \cap known : IsUntouched(id) => taps'[Len(taps')].id = id]_vars

\* Harm: the tab was closed at the Mac, and every further Send goes to it.
AClosedTabIsLetGo ==
  [][snap.at = "taken" /\ snap'.at = "none" /\ place \in snap.knew \ snap.lists => place' = 0]_vars

\* Harm: a start that nothing disturbs never arrives.
AtRest == news = {} /\ ready = {} /\ says = {} /\ back = {} /\ \A id \in Open : claude[id] = "idle"
ACalmStartArrives ==
  ~troubled /\ AtRest => \A i \in DOMAIN taps : taps[i].phase = "typed" \/ ENABLED SeesIdle(i)

(* The windows that are left. Each of these is violated, which shows that the order exists; guards.sh checks that.
   None of them is in Start.cfg. *)

\* A prompt opens, or Claude ends, between the look and the write. What say does about it is in formal/ios-chat-send.
NothingChangesAfterTheLook == \A t \in Typed : t.to.met = "idle"

\* A request whose connection dropped opens its tab after the app has said that nothing was sent.
NoTabComesLate ==
  [][\A i \in DOMAIN taps : opened'[i] > opened[i] => taps[i].phase = "opening"]_vars

\* Such a late tab is the one an earlier tap asked for, and the message of the next tap goes there.
OnlyIntoATabOfTheSameTap == \A t \in Typed : t.to.opener = t.tap

\* The first message arrives only on a second try.
OnlyTheFirstTapEverTypes == into[2] = <<>>
=============================================================================
