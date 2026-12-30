---- MODULE Answer ----
(* Claude asks a question on the Mac, or for permission to run a command or to change a file,
   or waits with a plan, and it is answered from an iPhone or iPad.
   Made before the code: contract ios-chat-answer, R1, its design.md has the rest; the
   commands: contract ios-chat-allow, R1; the file changes: contract ios-chat-allow-more, R1,
   which is also ios-chat-change-card's R1; the plans: contract ios-chat-plan, R1, which is also
   ios-chat-plan-card's R1; approving them: contract ios-chat-plan-approve, R1.
   What is given:
     given    commands: the requests that ask to run a command. changes: those that ask to
              change a file. plans: those that wait with a plan. The others are questions.
              asks: the kinds the app says it can show; an app from before says none.
              on: the kinds whose switch is on. Each has its own, on until the person turns
              it off. approves: the switch for approving plans, which counts only while the one for plans is on
              too. mode: what the person chose on the Mac for Claude to go on in, Untried for a mode Kage doesn't
              offer with this version of Claude Code. turns: how often that changed. Only Approve.cfg looks at them
   Claude on the Mac:
     prompt   each request: not there yet, open, answered at the Mac or by the hook,
              or over because Claude ended. Two can be open at once. written: Claude made
              the change a hook allowed
     took     the answer Claude took for a request: a tap, or Nobody
   Assumed, because it was measured (FACTS.md): what a hook prints counts only for
   the request it was started for and only while that one is open. An answer at the
   Mac may leave the hook waiting, so Kage may never hear of it.
   The file both changes are about, or the one file of the plans, whose text on every card is what it held first:
     disk     at: the real place its path leads to, another one once a folder above it became a
              link. holds: its bytes, 0 when there is no file. Replacing it by the same bytes
              is no step: that is the same file. Anybody may touch it at any moment
     dropped  each allowance Kage didn't pass on because the file wasn't the one shown: the
              request, the tap and the run of Kage. Only the properties look at it
   What Claude says of its prompts (OSC 7501), and what Kage makes of it. Only Size.cfg looks at it:
     given    oversized: the changes whose message is too long for Kage's socket, and the plans that are too long,
              which their hook finds. long: the changes Kage finds too long once it has read them. silent: those it can't show for any other reason. tools: the
              tool a change was asked with, all that Claude's words say of a request
     reports  made: the request each report names, the one on the Mac's screen, and 0 when Claude waits for nothing.
              since: the report with which the present waiting began, which Claude's state file tells the time of. start:
              the last report before the hook of a request began to run. again: one prompt was reported twice
     hears    upTo: how many of the reports reached Kage. wait: the one it holds as the open wait, 0 without one. note:
              the change or the plan it says "too long" of
     word     that one on its way to the app, and in the app
   Assumed, because it was measured (ios-change-too-large/FACTS.md): a request is reported before its hook begins to
   run, and two changes of one tool are never open at once. Two plans can be, both from one message, and then they are
   the one plan file, reported once (ios-chat-plan/PLAN-FACTS.md).
   Which Kage has the tab:
     tab      mine: the Kage the app talks to has it. other: another running Kage says it
              has it too. moves: how often that changed
   Kage's hook, one process for each request:
     hook     asks: started. found: a Kage said the tab is its own. waits: its connection
              to Kage is open. elsewhere: it told another Kage. tooLong: Kage refused its change for its size
     found    which Kage said "mine", in which run, whether it was the only one, and which wait it held then. Without a
              wait the hook has nothing to say of one that is too long
              looked: after that it saw in Claude's state file whether the prompt that is open is its own
     canBe    of a plan Kage knows: its hook could name the file, and Kage's first look found the plan in it
     pipe     an answer Kage wrote into the connection that the hook hasn't read. It
              outlives Kage
   Kage:
     kage     open: the requests it knows, each change with the file its card was worked out
              from. reads: the changes it was told of and still works out, away from the main
              thread. looks: the allowances for a change it has taken in and not yet decided. Time
              goes by before the last look, so the file can change. answers: which tap it handed
              over, or dropped, for which id. refused: the taps to approve it refused while their plan stayed open.
              All of it is gone when it quits
   Between Kage and the app, carried by the gate:
     frame    a list of the open requests on its way
     wire     answers on their way. mute: the app already heard that the connection broke
     back     replies on their way
   The app:
     list     the last list it got
     card     the one request it draws. seen: on the screen with nothing over it. settled:
              seen for 0.7 s without a break. Of a closed card neither counts. mode: the one its button to approve
              names, None without that button. read: the one the person saw there when their finger set out
     aim      what the finger is on its way to: a request the person has read, Else for
              something that isn't a card or lies over it, Still when nobody is about to tap
     taps     each tap: the id it answers, the request the person meant, what the button
              said (allow, deny, or answer for a question; a plan's card has only deny, but nothing here
              relies on that: allow stands for all an app may send for a plan but words), which mode the button named,
              which one the person had read there, what the app says about it, and how often it was sent *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS MaxRequests, MaxTaps, MaxRuns, MaxTries, MaxMoves, Commands, Changes, Apps, Switches, TouchesAnytime, Guards,
  Reports, Oversized, Long, Silent, Tools, Plans, Approves, Modes, MaxTurns

VARIABLES prompt, took, hook, pipe, kage, frame, wire, back, list, card, aim, taps, handed, tab, found, given, disk, dropped,
  reports, hears, word

claude == <<prompt, took>>
between == <<frame, wire, back>>
phone == <<list, card, aim, taps>>
file == <<disk, dropped>>
heard == <<hears, word>>
talk == <<reports, heard>>
vars == <<claude, hook, pipe, kage, between, phone, handed, tab, found, given, file, talk>>

Requests == 1..MaxRequests
Has(g) == g \in Guards
Nobody == -1
NoTap == 0
Else == 0
Still == -1
None == "none"
Untried == "untried"
NoCard == [id |-> 0, shows |-> 0, mode |-> None, read |-> None, isSeen |-> FALSE, isSettled |-> FALSE, isLive |-> FALSE]
NoFrame == {[id |-> 0, shows |-> 0, mode |-> None]}
NoFile == [at |-> 0, holds |-> 0]
Kinds == {"question", "command", "change", "plan"}

Min(S) == CHOOSE x \in S : \A y \in S : x <= y
Max(S) == CHOOSE x \in S : \A y \in S : x >= y
Open == {r \in Requests : prompt[r] = "open"}
Ids(records) == {x.id : x \in records}

Kind(r) ==
  IF r \in given.commands THEN "command"
  ELSE IF r \in given.changes THEN "change"
  ELSE IF r \in given.plans THEN "plan" ELSE "question"
\* It is decided, not answered.
IsDecided(r) == Kind(r) # "question"
SwitchOf(r) == IF Kind(r) \in {"change", "plan"} /\ ~Has("itsOwnSwitch") THEN "command" ELSE Kind(r)
\* Kage looks at the switch each time, whatever it knew before.
IsOff(r, guard) == SwitchOf(r) \notin given.on /\ Has(guard)
Allows(tap) == taps[tap].button = "allow"
MayApprove == given.approves /\ "plan" \in given.on
\* What Kage says a plan can be approved with now.
Offers(x) == IF Kind(x.req) = "plan" /\ MayApprove /\ x.canBe /\ given.mode # Untried THEN given.mode ELSE None

ToolOf(r) == IF Kind(r) = "change" THEN given.tools[r] ELSE Kind(r)
Last(made) == IF made = <<>> THEN 0 ELSE made[Len(made)]

Init ==
  /\ prompt = [r \in Requests |-> "none"] /\ took = [r \in Requests |-> NoTap]
  /\ hook = [r \in Requests |-> "none"] /\ pipe = [r \in Requests |-> NoTap]
  /\ kage = [run |-> 1, isUp |-> TRUE, count |-> 0, open |-> {}, reads |-> {}, looks |-> {}, answers |-> {}, refused |-> {}]
  /\ frame = NoFrame /\ wire = {} /\ back = {}
  /\ list = {} /\ card = NoCard /\ aim = Still /\ taps = <<>>
  /\ handed = {}
  /\ tab = [mine |-> TRUE, other |-> FALSE, moves |-> 0]
  /\ found = [r \in Requests |-> [at |-> "none", run |-> 0, alone |-> FALSE, wait |-> 0]]
  /\ given \in [commands : Commands, changes : Changes, asks : Apps, on : {Kinds},
                oversized : Oversized, long : Long, silent : Silent, tools : [Requests -> Tools], plans : Plans,
                approves : Approves, mode : Modes, turns : {0}]
  /\ given.commands \cap given.changes = {} /\ given.plans \cap (given.commands \cup given.changes) = {}
  \* An app that doesn't ask for a kind never gets a card for it; its questions are Answer.cfg.
  /\ \/ \A r \in Requests : IsDecided(r) => Kind(r) \in given.asks
     \/ \A r \in Requests : IsDecided(r)
  \* What a tap on a question's card does to a plan is what one on a command's card does to it.
  /\ given.plans # {} => \A r \in Requests : IsDecided(r)
  \* Beside a plan only what is new about "too long" is looked at; the rest is there without one.
  /\ Reports /\ given.plans # {} =>
       given.plans \cap given.oversized # {} /\ given.long \cup given.silent = {} /\ "reason" \in given.asks
  /\ given.plans = {} => "plan" \notin given.asks
  /\ "approval" \in given.asks => "plan" \in given.asks
  /\ disk = [at |-> 1, holds |-> 1] /\ dropped = {}
  /\ given.long \cup given.silent \subseteq given.changes /\ given.oversized \subseteq given.changes \cup given.plans
  /\ Reports => given.oversized \cup given.long \cup given.silent # {}
  /\ given.oversized \cap given.long = {} /\ (given.oversized \cup given.long) \cap given.silent = {}
  \* Which of the two tools is which makes no difference.
  /\ \A r \in Requests : r \notin given.changes \/ r = Min(given.changes) => given.tools[r] = "Write"
  /\ reports = [made |-> <<>>, since |-> 0, start |-> [r \in Requests |-> 0], again |-> FALSE]
  /\ hears = [upTo |-> 0, wait |-> 0, note |-> 0] /\ word = [sent |-> 0, told |-> 0]

(* Claude and the person at the Mac *)

\* Of two open prompts only the one on the screen is reported, and the state file goes on waiting when the next follows.
\* The second of two plans that were open together isn't reported at all.
ReportsOf(after) ==
  LET open == {r \in Requests : after[r] = "open"}
      last == Last(reports.made)
      isTheSamePlan == \E q \in open : prompt[q] = "open" /\ last # 0 /\ Kind(last) = "plan" /\ Kind(q) = "plan"
  IN IF ~Reports \/ last \in open \/ isTheSamePlan \/ (last = 0 /\ open = {}) THEN reports
     ELSE IF open = {} THEN [reports EXCEPT !.made = Append(@, 0), !.since = 0]
     ELSE [reports EXCEPT !.made = Append(@, Min(open)), !.since = IF @ = 0 THEN Len(reports.made) + 1 ELSE @]

Asks ==
  /\ \E r \in Requests :
       /\ prompt[r] = "none" /\ \A q \in Requests : q < r => prompt[q] # "none"
       /\ Cardinality(Open) < 2
       /\ Reports => \A q \in Open : ToolOf(q) # ToolOf(r) \/ Kind(r) # "change"
       /\ \A q \in Open : Kind(q) = "plan" /\ Kind(r) = "plan" => (q \in given.oversized <=> r \in given.oversized)
       /\ prompt' = [prompt EXCEPT ![r] = "open"] /\ hook' = [hook EXCEPT ![r] = "asks"]
       /\ LET next == ReportsOf(prompt') IN reports' = [next EXCEPT !.start[r] = Len(next.made)]
  /\ UNCHANGED <<took, pipe, kage, between, phone, handed, tab, found, given, file, heard>>

MacAnswers(r) ==
  /\ prompt[r] = "open" /\ prompt' = [prompt EXCEPT ![r] = "mac"]
  /\ reports' = ReportsOf(prompt')
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given, file, heard>>

ClaudeEnds ==
  /\ Open # {} /\ prompt' = [r \in Requests |-> IF prompt[r] = "open" THEN "over" ELSE prompt[r]]
  /\ reports' = ReportsOf(prompt')
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given, file, heard>>

\* The same prompt, in the same words.
ReportsAgain ==
  /\ Reports /\ ~reports.again /\ Last(reports.made) # 0
  /\ reports' = [reports EXCEPT !.made = Append(@, Last(@)), !.again = TRUE]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, given, file, heard>>

\* Claude makes the change some time after it was allowed, and doesn't look whether the file is still the same.
IsAboutToWrite(r) == Kind(r) = "change" /\ prompt[r] = "hook" /\ took[r] > 0 /\ Allows(took[r])

ClaudeWrites(r) ==
  /\ IsAboutToWrite(r) /\ prompt' = [prompt EXCEPT ![r] = "written"]
  /\ disk' = [at |-> 1, holds |-> 2]
  /\ UNCHANGED <<took, hook, pipe, kage, between, phone, handed, tab, found, given, dropped, talk>>

(* The file. It is changed, replaced, removed or made again, or a folder above it becomes a link
   or stops being one. The other place holds the same bytes, which is the worst that can happen.
   TouchesAnytime: at any moment while Kage has a card for it. Otherwise only while Kage has an allowance for it that
   it hasn't decided: a touch changes nothing but what the last look sees, so every earlier one is the same as one
   just then. *)

Files == {[at |-> 1, holds |-> bytes] : bytes \in 0..2} \cup {[at |-> 2, holds |-> 1]}

SomebodyWillLook ==
  \/ \E x \in kage.open : /\ Kind(x.req) = "change" \/ x.canBe
                          /\ TouchesAnytime \/ \E look \in kage.looks : look.answer.id = x.id
  \/ TouchesAnytime /\ \E x \in kage.reads : Kind(x.req) = "change"

IsTouched ==
  /\ SomebodyWillLook \/ \E r \in given.changes : IsAboutToWrite(r)
  /\ disk' \in Files \ {disk}
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, given, dropped, talk>>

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
        /\ \E at \in says : found' = [found EXCEPT ![r] = [at |-> at, run |-> kage.run, alone |-> Cardinality(says) = 1,
                                                              wait |-> IF at = "main" THEN hears.wait ELSE 0]]
  /\ hook' = [hook EXCEPT ![r] = "found"]
  /\ UNCHANGED <<claude, pipe, kage, between, phone, handed, tab, given, file, talk>>

\* The content goes only to the Kage that said "mine"; a Kage that quit since is a socket nobody answers.
HookTellsOther(r) ==
  /\ hook[r] = "found" /\ found[r].at = "other" /\ tab.other
  /\ hook' = [hook EXCEPT ![r] = "elsewhere"]
  /\ UNCHANGED <<claude, pipe, kage, between, phone, handed, tab, found, given, file, talk>>

\* Its prompt is the open one when the waiting began before the hook did. This comes after Kage named its wait, so that
\* the wait can't be of a later prompt.
LooksAtItsPrompt(r) == Reports /\ Kind(r) \in {"change", "plan"}

HookLooks(r) ==
  /\ hook[r] = "found" /\ LooksAtItsPrompt(r) /\ found[r].at = "main"
  /\ LET isItsOwn == reports.since # 0 /\ reports.since <= reports.start[r]
     IN found' = [found EXCEPT ![r].wait = IF isItsOwn \/ ~Has("itsOwnPrompt") THEN @ ELSE 0]
  /\ hook' = [hook EXCEPT ![r] = "looked"]
  /\ UNCHANGED <<claude, pipe, kage, between, phone, handed, tab, given, file, talk>>

IsReadyToTell(r) == hook[r] = IF LooksAtItsPrompt(r) THEN "looked" ELSE "found"

\* Kage says "too long" of a change or a plan only while the wait its hook was told of is still the open one, and is for the same
\* tool.
Noted(r, wait) ==
  IF /\ tab.mine /\ ~IsOff(r, "onAtTheNote") /\ hears.wait # 0
     /\ hears.wait = wait \/ ~Has("boundToTheWait")
     /\ ToolOf(reports.made[hears.wait]) = ToolOf(r) \/ ~Has("sameTool")
  THEN [hears EXCEPT !.note = r] ELSE hears

\* Its message is too long for the socket, or Kage refused it and named that reason. This is the only way the word is made.
HookSaysTooLong(r) ==
  /\ hook[r] = "tooLong" \/ (hook[r] = "looked" /\ r \in given.oversized)
  /\ found[r].wait # 0 /\ kage.isUp /\ kage.run = found[r].run
  /\ hears' = Noted(r, found[r].wait)
  /\ hook' = [hook EXCEPT ![r] = "ended"] /\ Prints(r, IF Has("silentEnd") THEN NoTap ELSE Nobody)
  /\ reports' = ReportsOf(prompt')
  /\ UNCHANGED <<pipe, kage, between, phone, handed, tab, found, given, file, word>>

HookConnects(r) ==
  /\ IsReadyToTell(r) /\ r \notin given.oversized /\ found[r].at = "main" /\ kage.isUp /\ kage.run = found[r].run
  /\ (Has("asksAgain") => tab.mine) /\ ~IsOff(r, "onAtTheAsk")
  /\ LET id == IF Has("ownIds") THEN r ELSE kage.count + 1
         \* What the app will show: the hook's input, or what Claude's screen and state say just then.
         shows == IF Has("shownIsAsked") \/ Open = {} THEN r ELSE Max(Open)
         isChange == Kind(r) = "change"
         isPlan == Kind(r) = "plan"
     IN \E canBe \in IF isPlan /\ MayApprove THEN BOOLEAN ELSE {FALSE} :
          LET from == IF isChange THEN disk ELSE IF isPlan THEN [at |-> 1, holds |-> 1] ELSE NoFile
              request == [id |-> id, req |-> r, shows |-> shows, from |-> from, canBe |-> canBe, isMissed |-> FALSE]
          IN kage' = [kage EXCEPT !.count = @ + 1, !.open = @ \cup IF isChange THEN {} ELSE {request},
                                  !.reads = @ \cup IF isChange THEN {request} ELSE {}]
  /\ hook' = [hook EXCEPT ![r] = "waits"]
  /\ UNCHANGED <<claude, pipe, between, phone, handed, tab, found, given, file, talk>>

\* For whatever reason, at any time: Claude ended it, Claude no longer waits, Kage is gone or refused, time is up.
HookEnds(r) ==
  /\ hook[r] \in {"asks", "found", "looked", "waits", "tooLong", "elsewhere"} /\ pipe[r] = NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"]
  /\ Prints(r, IF Has("silentEnd") THEN NoTap ELSE Nobody)
  /\ reports' = ReportsOf(prompt')
  /\ UNCHANGED <<pipe, kage, between, phone, handed, tab, found, given, file, heard>>

HookReads(r) ==
  /\ hook[r] = "waits" /\ pipe[r] # NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"] /\ pipe' = [pipe EXCEPT ![r] = NoTap]
  /\ Prints(r, pipe[r])
  /\ reports' = ReportsOf(prompt')
  /\ UNCHANGED <<kage, between, phone, handed, tab, found, given, file, heard>>

HookIsKilled(r) ==
  /\ hook[r] = "waits" /\ pipe[r] # NoTap
  /\ hook' = [hook EXCEPT ![r] = "ended"] /\ pipe' = [pipe EXCEPT ![r] = NoTap]
  /\ UNCHANGED <<claude, kage, between, phone, handed, tab, found, given, file, talk>>

(* Kage *)

\* One switch in an order: what turning off one kind does to another shows with one. The one for plans takes the one for
\* approving them along.
TurnsTheSwitchOff(kind) ==
  /\ given.on = Kinds /\ given' = [given EXCEPT !.on = @ \ {kind}, !.approves = @ /\ kind # "plan"]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, file, talk>>

\* Turning it off closes the open requests of its own kind, and no other.
KageCloses ==
  /\ \E x \in kage.open : Kind(x.req) \notin given.on
  /\ kage' = [kage EXCEPT !.open = {x \in @ : Kind(x.req) \in given.on}]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given, file, talk>>

\* It never comes back by itself, so nobody turns it on again here.
TurnsApprovingOff ==
  /\ given.approves /\ given' = [given EXCEPT !.approves = FALSE]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, file, talk>>

\* Also back to what it was.
ChoosesAnotherMode ==
  /\ MayApprove /\ given.turns < MaxTurns
  /\ \E mode \in Modes \ {given.mode} : given' = [given EXCEPT !.mode = mode, !.turns = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, file, talk>>

TabLeaves ==
  /\ tab.mine /\ tab.moves < MaxMoves /\ tab' = [tab EXCEPT !.mine = FALSE, !.moves = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, found, given, file, talk>>

OtherHasTheTab ==
  /\ ~tab.other /\ tab.moves < MaxMoves /\ tab' = [tab EXCEPT !.other = TRUE, !.moves = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, found, given, file, talk>>

\* The card for a change comes when Kage has worked it out. Until then much can have happened.
KageHasRead(x) ==
  /\ x \in kage.reads
  /\ LET isRefused == IsOff(x.req, "onAfterReading") \/ x.req \in given.long \cup given.silent
     IN kage' = [kage EXCEPT !.reads = @ \ {x}, !.open = @ \cup IF isRefused THEN {} ELSE {x}]
  /\ hook' = IF hook[x.req] = "waits" /\ x.req \in given.long \cup (IF Has("sizeOnly") THEN {} ELSE given.silent)
             THEN [hook EXCEPT ![x.req] = "tooLong"] ELSE hook
  /\ UNCHANGED <<claude, pipe, between, phone, handed, tab, found, given, file, talk>>

HookIsGone(requests) == {x \in requests : hook[x.req] = "ended" /\ ~x.isMissed}

\* Kage hears once that a hook is gone. Heard while it still reads and not kept, it is missed for good.
KageNotices ==
  /\ Has("goesWithItsHook") /\ HookIsGone(kage.open \cup kage.reads) # {}
  /\ kage' = [kage EXCEPT !.open = @ \ HookIsGone(@),
                          !.reads = IF Has("noticesWhileItReads") THEN @ \ HookIsGone(@)
                                    ELSE {[x EXCEPT !.isMissed = @ \/ hook[x.req] = "ended"] : x \in kage.reads}]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given, file, talk>>

\* A report reaches Kage some time after Claude made it, and never when it doesn't run or no longer has the tab.
KageHears ==
  /\ Reports /\ hears.upTo < Len(reports.made)
  /\ LET at == hears.upTo + 1
     IN hears' = IF ~kage.isUp \/ ~tab.mine THEN [hears EXCEPT !.upTo = at]
                 ELSE [upTo |-> at, wait |-> IF reports.made[at] = 0 THEN 0 ELSE at,
                       note |-> IF Has("goesWithTheReport") THEN 0 ELSE hears.note]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, phone, handed, tab, found, given, file, reports, word>>

KageQuits ==
  /\ kage.isUp /\ kage.run < MaxRuns /\ hears' = [hears EXCEPT !.wait = 0, !.note = 0]
  /\ kage' = [kage EXCEPT !.isUp = FALSE, !.count = 0, !.open = {}, !.reads = {}, !.looks = {}, !.answers = {},
                          !.refused = {}]
  /\ back' = back \cup {[tap |-> look.answer.tap, kind |-> "lost"] : look \in {l \in kage.looks : ~l.answer.mute}}
  /\ UNCHANGED <<claude, hook, pipe, frame, wire, phone, handed, tab, found, given, file, reports, word>>

KageStarts ==
  /\ ~kage.isUp /\ kage' = [kage EXCEPT !.isUp = TRUE, !.run = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, between, phone, handed, tab, found, given, file, talk>>

\* A connection that was made to an earlier run of Kage is not in kage.open any more.
Asked(id) ==
  IF Has("byId") THEN {x \in kage.open : x.id = id}
  ELSE IF kage.open = {} THEN {} ELSE {CHOOSE x \in kage.open : \A y \in kage.open : x.req >= y.req}

CanHandOver(x) == (~Has("looksFirst") \/ hook[x.req] = "waits") /\ ~IsOff(x.req, "onAtTheAnswer")

Reply(m, kind) == IF m.mute THEN back ELSE back \cup {[tap |-> m.tap, kind |-> kind]}

NeedsALook(x, tap) == Kind(x.req) \in {"change", "plan"} /\ (Allows(tap) \/ ~Has("onlyAllowLooks"))

\* An allowance Kage has taken in. saw: what a look at that moment would find. Without the guard it is what decides,
\* although Kage works something out before it hands over.
TakesIn(m) == [answer |-> m, saw |-> IF Has("looksLast") THEN NoFile ELSE disk, isOver |-> FALSE]

\* The last look: whatever the card was made from, only the file that is there now counts.
Sees(look) == IF Has("looksLast") THEN disk ELSE look.saw
IsTheSame(x, seen) ==
  \/ ~Has("looksAgain")
  \/ IF Has("byPlace") THEN seen = x.from ELSE seen.holds = x.from.holds

\* After an approval every other open plan of the tab closes: two plans of one message share one file.
ClosedBeside(x, tap) ==
  IF Kind(x.req) = "plan" /\ Allows(tap) /\ Has("closesTheOtherPlans")
  THEN {y \in kage.open : Kind(y.req) = "plan"} \ {x} ELSE {}

HandsOver(m, x, looks) ==
  /\ pipe' = IF hook[x.req] = "waits" THEN [pipe EXCEPT ![x.req] = m.tap] ELSE pipe
  /\ handed' = handed \cup {[req |-> x.req, tap |-> m.tap, isRead |-> hook[x.req] = "waits",
                              isAsShown |-> Kind(x.req) \in {"change", "plan"} /\ Allows(m.tap) => disk = x.from,
                              isAsChosen |-> Kind(x.req) = "plan" /\ Allows(m.tap) =>
                                               Offers(x) # None /\ taps[m.tap].mode = Offers(x)]}
  /\ kage' = [kage EXCEPT !.open = (IF Has("onceOnly") THEN @ \ {x} ELSE @) \ ClosedBeside(x, m.tap), !.looks = looks,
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
  IN IF m.tap \in kage.refused THEN Tells("refused")
     ELSE IF earlier # {} /\ Has("onceOnly") THEN Tells(Again(earlier, m))
     ELSE IF \E x \in asked : CanHandOver(x) THEN \E x \in asked : Meets(x)
     ELSE Tells("closed")

\* Whatever an app sends for a plan but words, unless the plan can be approved just now and with the mode the tap names.
\* "Another mode was chosen" is a word of its own; the app says the same of both. The plan stays open, and the tap stays
\* refused, also when it comes again and the choice is back: the app may have said by then that nothing was sent.
Refuses(m, looks) ==
  /\ back' = Reply(m, "refused")
  /\ kage' = [kage EXCEPT !.looks = looks,
                          !.refused = IF given.approves /\ Has("aRefusalStands") THEN @ \cup {m.tap} ELSE @]
  /\ UNCHANGED <<pipe, handed, dropped>>

IsRefused(x, tap) ==
  /\ Kind(x.req) = "plan" /\ Allows(tap)
  /\ \/ Has("plansAreOnlySentBack") /\ (Offers(x) = None \/ taps[tap].mode = None)
     \/ Has("onlyTheChosenMode") /\ MayApprove /\ taps[tap].mode # given.mode

Receives(m) ==
  /\ m \in wire /\ wire' = wire \ {m}
  /\ LET Meets(x) == IF IsRefused(x, m.tap) THEN Refuses(m, kage.looks)
                     ELSE IF NeedsALook(x, m.tap) THEN KeepsLooking(kage.looks \cup {TakesIn(m)})
                     ELSE HandsOver(m, x, kage.looks)
     IN Answers(m, kage.looks, Meets)
  /\ UNCHANGED <<claude, hook, frame, phone, tab, found, given, disk, talk>>

\* Whatever was so when Kage took the allowance in is asked anew. The look is the last thing before the hand-over: both
\* are this one step.
LooksLast(look) ==
  /\ look \in kage.looks /\ ~look.isOver
  /\ LET m == look.answer
         others == kage.looks \ {look}
         Meets(x) == IF IsRefused(x, m.tap) /\ Has("asksForTheModeLast") THEN Refuses(m, others)
                     ELSE IF ~IsTheSame(x, Sees(look)) THEN Drops(m, x, others)
                     ELSE IF Has("inOneStep") THEN HandsOver(m, x, others)
                     ELSE KeepsLooking(others \cup {[look EXCEPT !.isOver = TRUE]})
     IN Answers(m, others, Meets)
  /\ UNCHANGED <<claude, hook, frame, wire, phone, tab, found, given, disk, talk>>

\* What an await between the last look and the hand-over would allow: anything happens in between.
HandsOverLater(look) ==
  /\ look \in kage.looks /\ look.isOver
  /\ \E x \in Asked(look.answer.id) : CanHandOver(x) /\ HandsOver(look.answer, x, kage.looks \ {look})
  /\ UNCHANGED <<claude, hook, frame, wire, phone, tab, found, given, disk, talk>>

(* The connections. An answer can be lost on the way, reach Kage after all, or be taken with its reply lost. *)

AnswerBreaks(m, isLost) ==
  /\ m \in wire /\ ~m.mute
  /\ wire' = (wire \ {m}) \cup IF isLost THEN {} ELSE {[m EXCEPT !.mute = TRUE]}
  /\ back' = back \cup {[tap |-> m.tap, kind |-> "lost"]}
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, phone, handed, tab, found, given, file, talk>>

ReplyIsLost(a) ==
  /\ a \in back /\ a.kind # "lost" /\ back' = (back \ {a}) \cup {[a EXCEPT !.kind = "lost"]}
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, wire, phone, handed, tab, found, given, file, talk>>

\* A list for an app that didn't say it can show a kind leaves that kind out.
Listed == {x \in kage.open : /\ Kind(x.req) \in given.on
                             /\ IsDecided(x.req) /\ Has("onlyToThoseWhoAsk") => Kind(x.req) \in given.asks}

\* The mode goes only to an app that asks for it, and only while Kage would take it.
Named(x) ==
  IF "approval" \notin given.asks /\ Has("modeOnlyIfAsked") THEN None
  ELSE IF Has("modeOnlyWhileOn") THEN Offers(x)
  ELSE IF x.canBe THEN given.mode ELSE None

Records == {[id |-> x.id, shows |-> x.shows, mode |-> Named(x)] : x \in Listed}

\* The change or the plan a list made now says "too long" of, 0 for none.
Word ==
  IF /\ kage.isUp /\ hears.wait # 0 /\ hears.note # 0
     /\ tab.mine \/ ~Has("itsTabAtTheList")
     /\ Kind(hears.note) \in given.on \/ ~Has("onAtTheList")
     /\ Kind(hears.note) = "plan" => "plan" \in given.asks \/ ~Has("plansWordOnlyIfAsked")
     /\ "reason" \in given.asks \/ ~Has("reasonOnlyIfAsked")
  THEN hears.note ELSE 0

Lists ==
  /\ frame = NoFrame /\ (Records # list \/ (Word # word.told /\ Has("aListForTheWord")))
  /\ frame' = Records /\ word' = [word EXCEPT !.sent = Word]
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, phone, handed, tab, found, given, file, reports, hears>>

ListIsLost ==
  /\ frame # NoFrame /\ frame' = NoFrame /\ word' = [word EXCEPT !.sent = 0]
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, phone, handed, tab, found, given, file, reports, hears>>

(* The app and the person holding it *)

Draws(x) ==
  [id |-> x.id, shows |-> x.shows, mode |-> x.mode, read |-> None, isSeen |-> FALSE, isSettled |-> FALSE, isLive |-> TRUE]
First(records) == Draws(CHOOSE x \in records : \A y \in records : x.id <= y.id)

After(records) == IF Has("wholeLists") THEN records ELSE list \cup records

\* A button to approve that comes, goes or names another mode starts the card's 0.7 s anew.
NamesAnew(mode) ==
  [card EXCEPT !.mode = mode, !.isSettled = card.isSettled /\ (mode = card.mode \/ ~Has("settlesAfterAnotherMode"))]

ListArrives ==
  /\ frame # NoFrame /\ frame' = NoFrame
  /\ list' = After(frame) /\ word' = [sent |-> 0, told |-> word.sent]
  /\ card' = IF card # NoCard /\ card.id \in Ids(list')
             THEN NamesAnew((CHOOSE x \in list' : x.id = card.id).mode)
             ELSE IF card # NoCard /\ Has("keepsItsPlace") THEN [card EXCEPT !.isLive = FALSE, !.isSeen = FALSE, !.isSettled = FALSE]
             ELSE IF list' = {} THEN NoCard ELSE First(list')
  /\ UNCHANGED <<claude, hook, pipe, kage, wire, back, aim, taps, handed, tab, found, given, file, reports, hears>>

\* The person puts a closed card away; the next one takes the place only now.
PutsAway ==
  /\ card # NoCard /\ ~card.isLive
  /\ card' = IF list = {} THEN NoCard ELSE First(list)
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given, file, talk>>

Aims ==
  /\ aim' = IF card = NoCard \/ ~card.isSeen THEN Else ELSE card.shows
  /\ card' = IF aim' = Else THEN card ELSE [card EXCEPT !.read = card.mode]
  /\ (aim' # aim \/ card' # card) /\ (card = NoCard \/ card.isLive)
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, taps, handed, tab, found, given, file, talk>>

Shows ==
  /\ card.isLive /\ ~card.isSeen
  /\ card' = [card EXCEPT !.isSeen = TRUE]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given, file, talk>>

\* Something covers the card, or it leaves the screen: the 0.7 s start anew once it is back.
Hides ==
  /\ card.isLive /\ card.isSeen
  /\ card' = [card EXCEPT !.isSeen = FALSE, !.isSettled = @ /\ ~Has("settlesAgain")]
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, aim, taps, handed, tab, found, given, file, talk>>

\* In 0.7 s a finger that was on its way to what stood there before has come down.
Settles ==
  /\ card.isLive /\ ~card.isSettled /\ (card.isSeen \/ ~Has("settlesAgain"))
  /\ card' = [card EXCEPT !.isSettled = TRUE]
  /\ aim' = IF aim = card.shows /\ card.read = card.mode THEN aim ELSE Still
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, taps, handed, tab, found, given, file, talk>>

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
            taps' = Append(taps, [id |-> card.id, meant |-> aim, button |-> button, mode |-> card.mode, read |-> card.read,
                                  says |-> "held", tries |-> 0])
     ELSE UNCHANGED taps
  /\ UNCHANGED <<claude, hook, pipe, kage, between, list, card, handed, tab, found, given, file, talk>>

\* The connection for answers opens only now, so time passes between the tap and this.
Sends(i) ==
  /\ \/ taps[i].says = "held"
     \/ /\ taps[i].says = "unknown" /\ taps[i].tries < MaxTries
  /\ LET id == IF Has("boundAtTheTap") \/ card = NoCard THEN taps[i].id ELSE card.id
     IN /\ wire' = wire \cup {[tap |-> i, id |-> id, try |-> taps[i].tries + 1, mute |-> FALSE]}
        /\ taps' = [taps EXCEPT ![i].says = "sending", ![i].tries = @ + 1]
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, back, list, card, aim, handed, tab, found, given, file, talk>>

Says(tap, kind) ==
  CASE kind = "sent" -> IF Has("onlySent") THEN "sent" ELSE "answered"
    [] kind = "lost" -> "unknown"
    [] kind = "closed" /\ tap.tries > 1 /\ Has("staysUnknown") -> "unknown"
    [] kind \in {"closed", "refused"} -> "notSent"
    [] OTHER -> kind

ReplyArrives(a) ==
  /\ a \in back /\ back' = back \ {a}
  /\ taps' = [taps EXCEPT ![a.tap].says = Says(taps[a.tap], a.kind)]
  \* The buttons of a command, a change or a plan come back below the line that says what became of the tap.
  /\ LET comeBack == card # NoCard /\ card.isLive /\ IsDecided(card.shows) /\ taps[a.tap].id = card.id
                     /\ MayTapAgain(taps'[a.tap])
     IN /\ card' = IF comeBack /\ Has("settlesAfterAReply") THEN [card EXCEPT !.isSettled = FALSE] ELSE card
        /\ aim' = IF comeBack /\ aim = card.shows THEN Else ELSE aim
  /\ UNCHANGED <<claude, hook, pipe, kage, frame, wire, list, handed, tab, found, given, file, talk>>

Next ==
  \/ Asks \/ ClaudeEnds
  \/ \E r \in Requests : MacAnswers(r) \/ HookConnects(r) \/ HookEnds(r) \/ HookReads(r) \/ HookIsKilled(r)
  \/ \E r \in Requests : HookFinds(r) \/ HookTellsOther(r)
  \/ \E r \in Requests : HookLooks(r) \/ HookSaysTooLong(r)
  \/ ReportsAgain \/ KageHears
  \/ KageNotices \/ KageQuits \/ KageStarts \/ TabLeaves \/ OtherHasTheTab \/ KageCloses
  \/ \E kind \in Switches : TurnsTheSwitchOff(kind)
  \/ TurnsApprovingOff \/ ChoosesAnotherMode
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

\* While approving is off a plan is only ever sent back, whatever an app sends.
NoPlanIsApproved ==
  /\ \A h \in handed : Kind(h.req) = "plan" => ~Allows(h.tap)
  /\ \A r \in given.plans : ~Runs(r)

\* An approval is passed on only while both switches are on and with the mode chosen just then.
OnlyTheModeChosen == \A h \in handed : h.isAsChosen

\* And that is the mode the person had read on the button.
OnlyTheModeRead ==
  \A h \in handed : Kind(h.req) = "plan" /\ Allows(h.tap) => taps[h.tap].mode = taps[h.tap].read

OtherPlansClose ==
  [][\A h \in handed' \ handed : Kind(h.req) = "plan" /\ Allows(h.tap) => \A x \in kage'.open : Kind(x.req) # "plan"
    ]_<<kage, handed, taps, given>>

\* A mode goes only to an app that asked for it, in a list made while approving was on.
TheModeGoesOnlyToThoseWhoAsk ==
  \A x \in frame \cup list \cup {card} : x.mode # None => "approval" \in given.asks

TheModeFollowsItsSwitch ==
  [][frame' \notin {frame, NoFrame} => \A x \in frame' : x.mode # None => MayApprove]_<<frame, given>>

\* Not claimed, and TLC finds it broken: a plan can be approved.
NoPlanIsEverApproved == \A h \in handed : ~(Kind(h.req) = "plan" /\ Allows(h.tap))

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
     /\ \A h \in handed' \ handed : Kind(h.req) \in given.on
     /\ hears'.note \notin {0, hears.note} => Kind(hears'.note) \in given.on]_<<kage, handed, given, hears>>

\* Kage says "too long" only while it has heard of nothing after the prompt the word is about. It may not have heard yet
\* what Claude reported since.
TheWordIsOfItsPrompt ==
  Word # 0 => \/ reports.made[hears.wait] = Word
              \/ \E at \in hears.wait + 1..Len(reports.made) : reports.made[at] = Word
              \/ /\ Kind(Word) = "plan" /\ reports.made[hears.wait] # 0 /\ Kind(reports.made[hears.wait]) = "plan"
                 /\ \A at \in DOMAIN reports.made : reports.made[at] # Word

TheWordIsAboutSize == Word # 0 => Word \in given.oversized \cup given.long

TheWordIsOfItsTab == Word # 0 => tab.mine

TheWordFollowsItsSwitch == Word # 0 => Kind(Word) \in given.on

TheWordGoesOnlyToThoseWhoAsk ==
  \A r \in {word.sent, word.told} \ {0} : "reason" \in given.asks /\ (Kind(r) = "plan" => "plan" \in given.asks)

\* Once Kage no longer says it, a list without it is still to come.
TheWordGoesAgain == word.told # 0 /\ Word = 0 /\ frame = NoFrame => ENABLED Lists

TooLongGetsNoCard ==
  LET unshown == given.oversized \cup given.long \cup given.silent
  IN (\A x \in kage.open : x.req \notin unshown) /\ \A h \in handed : h.req \notin unshown

\* Not claimed, and TLC finds it broken: the word does reach the app.
NoWordEver == word.told = 0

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

\* The bounds for Size.cfg and SizeTap.cfg: one of these in an order. Without a finger on the phone nothing of its card
\* counts. To an app that doesn't ask for reasons Kage says the same but for the word, so one request is enough for it.
Finger == taps # <<>> \/ aim # Still \/ card.isSeen

OthersThanAFinger ==
  (Extras \ {"tap"}) \cup {k \in Kinds : k \notin given.on} \cup (IF tab.moves > 0 THEN {"move"} ELSE {})
    \cup (IF reports.again THEN {"again"} ELSE {})

AsksForReasonsOrIsAlone == "reason" \in given.asks \/ \A r \in Requests : r > 1 => prompt[r] = "none"

OneWithoutAFinger == ~Finger /\ Cardinality(OthersThanAFinger) <= 1 /\ AsksForReasonsOrIsAlone

OnlyAFinger == OthersThanAFinger = {} /\ AsksForReasonsOrIsAlone

\* The bound for Change.cfg: with two requests one of these too, the switch turned off, or an app that doesn't ask for
\* changes. With one request and one tap all of them together, because Kage forgets a drop when it quits.
OneAtATimeBesideAnother ==
  \/ Cardinality(Extras \cup {k \in Kinds : k \notin given.on} \cup {k \in {"change"} : k \notin given.asks}) <= 1
  \/ Len(taps) <= 1 /\ \A r \in Requests : r > 1 => prompt[r] = "none"

\* The bound for Plan.cfg: one of these too in an order, the switch turned off, an app that doesn't ask for plans, or a
\* move of the tab.
OneAtATimeBesideAPlan ==
  Cardinality(Extras \cup {k \in Kinds : k \notin given.on} \cup {k \in {"plan"} : k \notin given.asks}
    \cup (IF tab.moves > 0 THEN {"move"} ELSE {})) <= 1

\* The bound for Approve.cfg. Beside a second request one of these in an order; for one alone three, because a refusal
\* that stands shows only with another choice, the first one back and an answer sent again.
BesideAnApproval ==
  Extras \cup {k \in Kinds : k \notin given.on} \cup {k \in {"plan", "approval"} : k \notin given.asks}
    \cup (IF tab.moves > 0 THEN {"move"} ELSE {})
    \cup (IF given.approves \/ "plan" \notin given.on THEN {} ELSE {"off"})
    \cup (IF given.turns > 0 THEN {"turn"} ELSE {})

FewBesideAnApproval ==
  Cardinality(BesideAnApproval) <= IF \A r \in Requests : r > 1 => prompt[r] = "none" THEN 3 ELSE 1
====
