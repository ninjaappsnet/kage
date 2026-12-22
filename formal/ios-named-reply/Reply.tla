------------------------------- MODULE Reply -------------------------------
(* Writing to Claude over a file that a message of Claude names, in the iOS app (contract ios-named-reply).
   One tab on one Mac. A line of its chat opens a file in a sheet. Under the file stands the chat's own message box: the
   same text, the same reasons, the same message on its way. What is sent there is an answer to the conversation the
   file was opened from. Meanwhile the Mac goes on by itself: /clear and /resume change Claude's session, a rewind makes
   another version of the same session's conversation, Claude ends and starts again. The app's chat learns of it later,
   or not at all while the connection is down.
   A message waits in the app for Face ID and for the typing connection, is handed to it, and is looked at once more by
   the gate, which knows the session but not the version. Say has a model of its own (formal/ios-chat-send); here it is
   one step.
   A tap can come late: from the chat's box as the file covers it, or from the file's box as the sheet goes away.
   The constants in Guards name the checks the design rests on; Reply.cfg has them all. *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxMoves, MaxTaps, MaxTexts, Guards

VARIABLES
  claude,    \* the conversation of the tab's Claude: its session and the version of it; session 0 while none runs
  sessions,  \* sessions of Claude so far
  versions,  \* versions made by a rewind so far
  moves,     \* what happened to Claude at the Mac so far
  link,      \* whether the app is connected to the Mac
  screen,    \* what the app shows: the tab's "chat", its "terminal", or "other", another tab
  shown,     \* the conversation the tab's chat shows
  file,      \* the conversation the open file was opened from
  page,      \* which file of the sheet is on screen
  leaving,   \* the same of a sheet that is going away and may still pass a tap on
  box,       \* the texts that stand in the box
  written,   \* texts written so far
  why,       \* the box says why a message came back or didn't go
  msg,       \* the message on its way, or the one the app knows no end of
  taps,      \* taps on Send that made a message
  wire,      \* requests handed to the typing connection
  typed,     \* what the gate typed into Claude, with its texts, and into which conversation
  tapped,    \* texts somebody tapped Send for, on the box that is on top
  troubled   \* something else has happened than writing, sending and looking at files

Mac == <<claude, sessions, versions, moves>>
View == <<screen, shown, file, page, leaving>>
Text == <<box, written, why, msg, taps, tapped>>
vars == <<Mac, link, View, Text, wire, typed, troubled>>

Has(guard) == guard \in Guards
None == [session |-> 0, version |-> 0]
NoMessage == [tap |-> 0, over |-> FALSE, to |-> None, was |-> None, texts |-> {}, phase |-> "none"]
Trouble == troubled' = TRUE

Init ==
  /\ claude = [session |-> 1, version |-> 0] /\ sessions = 1 /\ versions = 0 /\ moves = 0
  /\ link = TRUE /\ screen = "chat" /\ shown = claude /\ file = None /\ page = 1 /\ leaving = None
  /\ box = {} /\ written = 0 /\ why = FALSE /\ msg = NoMessage /\ taps = 0 /\ tapped = {}
  /\ wire = {} /\ typed = {} /\ troubled = FALSE

(* The Mac *)

Moves(next) ==
  /\ moves < MaxMoves /\ moves' = moves + 1 /\ claude' = next /\ Trouble
  /\ UNCHANGED <<link, View, Text, wire, typed>>

\* Also Claude starting again after it ended.
Clears == Moves([session |-> sessions + 1, version |-> 0]) /\ sessions' = sessions + 1 /\ UNCHANGED versions
Resumes(s) ==
  /\ s # claude.session /\ Moves([session |-> s, version |-> 0]) /\ UNCHANGED <<sessions, versions>>
Rewinds ==
  /\ claude # None /\ Moves([claude EXCEPT !.version = versions + 1])
  /\ versions' = versions + 1 /\ UNCHANGED sessions
ClaudeEnds == claude # None /\ Moves(None) /\ UNCHANGED <<sessions, versions>>

(* What the app shows *)

\* The chat keeps what it has while Claude is gone or the connection is down.
ChatArrives ==
  /\ link /\ screen = "chat" /\ claude # None /\ shown # claude /\ shown' = claude
  /\ UNCHANGED <<Mac, link, screen, file, page, leaving, Text, wire, typed, troubled>>

OpensFile ==
  /\ screen = "chat" /\ shown # None /\ file = None /\ file' = shown /\ page' = 1 /\ leaving' = None
  /\ UNCHANGED <<Mac, link, screen, shown, Text, wire, typed, troubled>>

GoesFromFileToFile ==
  /\ file # None /\ page' = 3 - page
  /\ UNCHANGED <<Mac, link, screen, shown, file, leaving, Text, wire, typed, troubled>>

ClosesFile ==
  /\ file # None /\ leaving' = file /\ file' = None
  /\ UNCHANGED <<Mac, link, screen, shown, page, Text, wire, typed, troubled>>

SheetIsGone ==
  /\ leaving # None /\ leaving' = None
  /\ UNCHANGED <<Mac, link, screen, shown, file, page, Text, wire, typed, troubled>>

\* Another tab, or this one's terminal, which a reason under the file offers too.
LeavesTheChat(to) ==
  /\ screen = "chat" /\ screen' = to /\ shown' = None /\ Trouble
  /\ IF Has("closesWithItsChat") /\ file # None THEN leaving' = file /\ file' = None ELSE UNCHANGED <<file, leaving>>
  /\ UNCHANGED <<Mac, link, page, Text, wire, typed>>

ComesBack ==
  /\ screen # "chat" /\ screen' = "chat"
  /\ UNCHANGED <<Mac, link, shown, file, page, leaving, Text, wire, typed, troubled>>

(* Writing and sending *)

Writes ==
  /\ written < MaxTexts /\ screen = "chat" /\ written' = written + 1 /\ box' = box \cup {written + 1} /\ why' = FALSE
  /\ UNCHANGED <<Mac, link, View, msg, taps, tapped, wire, typed, troubled>>

ComesBackWith(texts) ==
  /\ box' = IF Has("keepsTheText") THEN box \cup texts ELSE box
  /\ why' = Has("saysWhy")
  /\ msg' = NoMessage

\* A tap on Send in the chat (over is None) or over a file, or on Send Again at a message nobody knows the end of.
Taps(over, again) ==
  /\ taps < MaxTaps /\ link /\ screen = "chat" /\ shown # None
  /\ IF again THEN msg.phase = "doubt" ELSE msg.phase = "none" /\ box # {}
  /\ over = file \/ ~Has("onTop")
  /\ LET texts == IF again THEN msg.texts ELSE box
         isTheOne == over = None \/ over = shown IN
     /\ tapped' = tapped \cup texts
     /\ IF Has("compares") /\ ~isTheOne
        THEN /\ why' = Has("saysWhy")
             /\ box' = IF Has("keepsTheText") \/ again THEN box ELSE {}
             /\ UNCHANGED <<msg, taps>>
        ELSE /\ taps' = taps + 1 /\ why' = FALSE
             /\ box' = IF again THEN box ELSE {}
             /\ msg' = [tap |-> taps + 1, over |-> over # None, was |-> over, texts |-> texts, phase |-> "sending",
                        to |-> IF over # None /\ Has("names") THEN over ELSE shown]
  /\ UNCHANGED <<Mac, link, View, written, wire, typed, troubled>>

IsWaiting == msg.phase = "sending" /\ \A r \in wire : r.tap # msg.tap

\* Typing is unlocked and its connection is there.
HandsOver ==
  /\ IsWaiting /\ link
  /\ IF Has("looksAgain") /\ msg.over /\ shown # msg.to
     THEN ComesBackWith(msg.texts) /\ UNCHANGED wire
     ELSE /\ wire' = wire \cup {[tap |-> msg.tap, to |-> msg.to, texts |-> msg.texts, says |-> "nothing"]}
          /\ UNCHANGED <<box, why, msg>>
  /\ UNCHANGED <<Mac, link, View, written, taps, tapped, typed, troubled>>

\* Face ID is refused, typing locks, or the app is left, before it was handed over.
WaitEnds ==
  /\ IsWaiting /\ ComesBackWith(msg.texts) /\ Trouble
  /\ UNCHANGED <<Mac, link, View, written, taps, tapped, wire, typed>>

GateSays(r) ==
  /\ r \in wire /\ r.says = "nothing"
  /\ LET fits == claude # None /\ claude.session = r.to.session IN
     /\ wire' = (wire \ {r}) \cup {[r EXCEPT !.says = IF fits THEN "typed" ELSE "refused"]}
     /\ typed' = IF fits THEN typed \cup {[tap |-> r.tap, into |-> claude, texts |-> r.texts]} ELSE typed
  /\ UNCHANGED <<Mac, link, View, Text, troubled>>

AppHears(r) ==
  /\ r \in wire /\ r.says # "nothing" /\ wire' = wire \ {r}
  /\ IF msg.tap # r.tap \/ msg.phase # "sending" THEN UNCHANGED <<box, why, msg>>
     ELSE IF r.says = "typed" THEN msg' = NoMessage /\ UNCHANGED <<box, why>>
     ELSE ComesBackWith(msg.texts)
  /\ UNCHANGED <<Mac, link, View, written, taps, tapped, typed, troubled>>

\* What was handed over may still be typed, and nobody hears of it.
ConnectionDrops ==
  /\ link /\ link' = FALSE /\ Trouble
  /\ msg' = IF msg.phase = "sending" /\ ~IsWaiting THEN [msg EXCEPT !.phase = "doubt"] ELSE msg
  /\ UNCHANGED <<Mac, View, box, written, why, taps, tapped, wire, typed>>

ConnectionComes ==
  /\ ~link /\ link' = TRUE
  /\ UNCHANGED <<Mac, View, Text, wire, typed, troubled>>

Next ==
  \/ Clears \/ Rewinds \/ ClaudeEnds \/ \E s \in 1..sessions : Resumes(s)
  \/ ChatArrives \/ OpensFile \/ GoesFromFileToFile \/ ClosesFile \/ SheetIsGone
  \/ LeavesTheChat("terminal") \/ LeavesTheChat("other") \/ ComesBack
  \/ Writes \/ \E over \in {None, file, leaving}, again \in BOOLEAN : Taps(over, again)
  \/ HandsOver \/ WaitEnds \/ ConnectionDrops \/ ConnectionComes
  \/ \E r \in wire : GateSays(r) \/ AppHears(r)

Spec == Init /\ [][Next]_vars

(* What must hold. "was" is only there to say it: the conversation the file was opened from. *)

\* Harm: "yes, that one" reaches a Claude that never made the picture the person looks at.
NamesTheFilesConversation == msg.over => msg.to = msg.was

\* Harm: the same, whatever the message was called on its way.
OnlyIntoTheFilesSession ==
  [][\A t \in typed' \ typed :
       t.tap = msg.tap /\ msg.over => t.into.session = msg.was.session]_vars

\* Harm: the chat under the file is another one by now, the app knows it, and the message goes out all the same.
NothingOnceTheChatShowsAnother ==
  [][\A r \in wire' \ wire : r.says = "nothing" /\ msg.over => shown = msg.was]_vars

\* Harm: the person gives Face ID for a message that can't go.
AsksOnlyForWhatMayGo == [][taps' > taps /\ msg'.over => shown = msg'.was]_vars

\* Harm: a tap goes through the open file, or comes from one that is closed, and sends what the person isn't looking at.
OnlyFromTheTop == [][taps' > taps => msg'.was = file]_vars

\* Harm: the file stands over another chat or a terminal, and its box writes there.
OnlyOverItsChat == file # None => screen = "chat"

\* Harm: what was written is gone.
NoTextIsLost ==
  \A t \in 1..written : t \in box \/ t \in msg.texts \/ \E k \in typed : t \in k.texts

\* Harm: the text stands in the box again, or never left it, and nobody knows why.
SaysWhy ==
  [][/\ msg.phase = "sending" /\ msg'.phase = "none" /\ wire' = wire => why'
     /\ msg.phase = "sending" /\ msg'.phase = "none" /\ box' # box => why'
     /\ tapped' # tapped /\ taps' = taps => why']_vars

\* Harm: a message that nothing disturbs doesn't arrive.
ACalmOneArrives ==
  ~troubled =>
    /\ ~why
    /\ msg.phase = "none" => tapped = {} \/ Cardinality(typed) = taps
    /\ msg.phase = "sending" => (ENABLED HandsOver) \/ wire # {}

(* The windows that are left. Each is violated, which shows that the order exists; guards.sh checks that. *)

\* A rewind the app hadn't seen when it handed the message over: the same session, cut shorter.
OnlyIntoTheFilesVersion ==
  [][\A t \in typed' \ typed : t.tap = msg.tap /\ msg.over => t.into = msg.was]_vars

\* Messages do get there from over a file.
NothingIsTypedOverAFile == [][typed' # typed => ~msg.over]_vars
=============================================================================
