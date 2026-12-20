-------------------------------- MODULE Send --------------------------------
(* Sending a message from the iOS app's chat to Claude (contract ios-chat-send).
   The app sends each message over a kage1 say channel of its own, once typing is unlocked and its
   connection is there; until then the message waits and can still be held back. The gate types it: for each
   part a look, then the write, then a wait until the terminal has taken it; after the
   last part one more look and the Return. Claude, the person at the Mac and the shell
   move at any moment, and what was written is taken by whatever has the terminal then.
   Leaves stands for a dropped connection and a locked app: the app's end of the channel is
   gone at once, the gate's loop goes on without knowing it. Another tab or the list on screen
   changes nothing about a message that is on its way.
   A look is one step: first what the session printed until now (a tool that Kage's hook
   reports, a question that Claude reports itself), then the foreground process, the state
   file and the conversation, with nothing awaited in between. The look and the write after
   it are two steps, so anything can happen between them.
   Time is not in the model. A report counts as recent until its prompt shows in the state
   file or the tool runs without one: measured, that takes at most 59 ms of the 250. Taken
   means that the program has applied the keys. The state file follows a prompt by a few
   milliseconds and the gate pauses longer than that before it looks again, so a prompt that
   was open when the keys were taken shows by then. What takes a person longer than the Mac
   needs between two looks (answering a prompt, starting or resuming Claude, typing at the
   Mac) happens only while no message is half typed.
   The constants in Guards name the checks the design rests on; Send.cfg has them all.
   Extras adds what needs a small configuration of its own: "lags", a screen that shows the prompt as it was
   (Drawing.cfg), "types", a person who types at the Mac while a message goes in (Typing.cfg), and "two", a
   draft that stands while another one is set aside (Drafts.cfg). *)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS Messages, Parts, MaxChannels, MaxPrompts, MaxMoves, MaxClaudes, Guards, Extras

VARIABLES
  has,       \* what has the terminal: Claude, or the shell because Claude was stopped or ended
  claude,    \* which Claude process is the latest
  current,   \* the conversation Claude is in
  moves,     \* changes of conversation so far
  prompt,    \* what Claude asks: how far it has come, and whether a tool was reported first
  prompts,   \* prompts and tools so far
  box,       \* what stands in Claude's prompt: parts of messages, or a draft written at the Mac
  stash,     \* what Ctrl+S has set aside
  drawn,     \* what the screen shows: the prompt, and whether something is set aside
  line,      \* parts standing on the shell's line
  ran,       \* the shell ran a part of a message
  queued,    \* what Claude was given and has not put into a conversation
  rows,      \* per conversation: the person's messages in its file, 0 for other text
  keys,      \* written to the terminal and not taken yet, in order
  loop,      \* per channel: where the gate is
  written,   \* per message: how often its first part was written
  asked,     \* per channel: messages on the way to the gate
  answer,    \* per channel: the answer on its way to the app
  channel,   \* the app's channel, 0 for none
  opened,    \* channels opened so far
  left,      \* a channel was lost, or a message held back
  state,     \* per message: what the app says about it
  text,      \* per message: its text
  home,      \* per message: the conversation it was written for
  viewed,    \* the conversation on screen
  seen       \* per conversation: rows the app has

vars == <<has, claude, current, moves, prompt, prompts, box, stash, drawn, line, ran, queued, rows, keys,
          loop, written, asked, answer, channel, opened, left, state, text, home, viewed, seen>>
Terminal == <<has, claude, current, moves, prompt, prompts, box, stash, line, ran, queued, rows>>
App == <<channel, opened, left, state, text, home, viewed, seen>>

Channels == 1..MaxChannels
Conversations == {1, 2}
Draft == <<0, 0>>
NoPrompt == [stage |-> "none", reported |-> FALSE]
Idle == [at |-> "idle", m |-> 0, part |-> 0, again |-> FALSE, claude |-> 0, known |-> {}]
Has(guard) == guard \in Guards
Words(m, parts) == [p \in 1..parts |-> <<m, p>>]
Whole(m) == Words(m, Parts)

Init ==
  /\ has = "claude" /\ claude = 1 /\ current = 1 /\ moves = 0
  /\ prompt = NoPrompt /\ prompts = 0
  /\ \E standing, aside \in {<<>>, <<Draft>>} :
       /\ standing = <<>> \/ aside = <<>> \/ "two" \in Extras
       /\ box = standing /\ stash = aside /\ drawn = [box |-> standing, aside |-> aside # <<>>]
  /\ line = {} /\ ran = FALSE
  /\ queued = <<>> /\ rows = [c \in Conversations |-> <<>>] /\ keys = <<>>
  /\ loop = [c \in Channels |-> Idle] /\ written = [m \in Messages |-> 0]
  /\ asked = [c \in Channels |-> <<>>] /\ answer = [c \in Channels |-> "none"]
  /\ channel = 0 /\ opened = 0 /\ left = FALSE
  /\ state = [m \in Messages |-> "none"] /\ text = [m \in Messages |-> m] /\ home = [m \in Messages |-> 0]
  /\ viewed = 1 /\ seen = [c \in Conversations |-> 0]

\* Part 0 holds no words: the keys that set a draft aside, and one character, the mark.
First == 0
Typing == {c \in Channels : loop[c].at # "idle"}
\* A person is slower than the gate, which looks again within milliseconds once it has begun to type.
NothingHalfTyped == keys = <<>> /\ \A c \in Channels : loop[c].at = "idle" \/ (loop[c].at = "look" /\ loop[c].part = First)

(* Claude, the shell and the person at the Mac *)

Reports ==
  /\ has = "claude" /\ prompt = NoPrompt /\ prompts < MaxPrompts
  /\ prompt' = [stage |-> "reported", reported |-> TRUE] /\ prompts' = prompts + 1
  /\ UNCHANGED <<has, claude, current, moves, box, stash, line, ran, queued, rows>>

RunsWithoutAsking ==
  /\ has = "claude" /\ prompt.stage = "reported" /\ prompt' = NoPrompt
  /\ UNCHANGED <<has, claude, current, moves, prompts, box, stash, line, ran, queued, rows>>

\* A permission prompt or question after a report; a menu or a prompt without a tool with none.
Opens ==
  /\ has = "claude"
  /\ \/ /\ prompt.stage = "reported" /\ prompt' = [prompt EXCEPT !.stage = "open"] /\ UNCHANGED prompts
     \/ /\ prompt = NoPrompt /\ prompts < MaxPrompts
        /\ prompt' = [stage |-> "open", reported |-> FALSE] /\ prompts' = prompts + 1
  /\ UNCHANGED <<has, claude, current, moves, box, stash, line, ran, queued, rows>>

FileSaysWaiting ==
  /\ prompt.stage = "open" /\ prompt' = [prompt EXCEPT !.stage = "said"]
  /\ UNCHANGED <<has, claude, current, moves, prompts, box, stash, line, ran, queued, rows>>

PersonAnswers ==
  /\ has = "claude" /\ prompt.stage = "said" /\ NothingHalfTyped /\ prompt' = NoPrompt
  /\ UNCHANGED <<has, claude, current, moves, prompts, box, stash, line, ran, queued, rows>>

\* /clear or /resume; one that was queued runs while text stands in the prompt.
Moves ==
  /\ has = "claude" /\ prompt = NoPrompt /\ moves < MaxMoves
  /\ current' = 3 - current /\ moves' = moves + 1
  /\ UNCHANGED <<has, claude, prompt, prompts, box, stash, line, ran, queued, rows>>

PutsIntoConversation ==
  /\ has = "claude" /\ queued # <<>>
  /\ rows' = [rows EXCEPT ![current] = Append(@, Head(queued))] /\ queued' = Tail(queued)
  /\ UNCHANGED <<has, claude, current, moves, prompt, prompts, box, stash, line, ran>>

Ends ==
  /\ has # "shell" /\ claude < MaxClaudes
  /\ has' = "shell" /\ prompt' = NoPrompt /\ box' = <<>> /\ stash' = <<>> /\ queued' = <<>>
  /\ UNCHANGED <<claude, current, moves, prompts, line, ran, rows>>

Starts ==
  /\ has = "shell" /\ NothingHalfTyped /\ has' = "claude" /\ claude' = claude + 1 /\ line' = {}
  /\ UNCHANGED <<current, moves, prompt, prompts, box, stash, ran, queued, rows>>

\* Ctrl+Z: the process lives, the shell has the terminal.
Stops ==
  /\ has = "claude" /\ prompt = NoPrompt /\ claude < MaxClaudes /\ has' = "stopped"
  /\ UNCHANGED <<claude, current, moves, prompt, prompts, box, stash, line, ran, queued, rows>>

Given(b) == IF \E m \in Messages : b = Whole(m) THEN b[1][1] ELSE 0

\* What was set aside comes back into the prompt after a Return, a shell draft does not.
Returns ==
  \/ box' = stash /\ stash' = <<>>
  \/ stash # <<>> /\ box' = <<>> /\ UNCHANGED stash

PersonSends ==
  /\ has = "claude" /\ prompt = NoPrompt /\ NothingHalfTyped /\ Typing = {} /\ box # <<>>
  /\ queued' = Append(queued, Given(box)) /\ Returns
  /\ UNCHANGED <<has, claude, current, moves, prompt, prompts, line, ran, rows>>

\* Letters typed at the Mac while a message goes in.
PersonTypes ==
  /\ "types" \in Extras /\ has = "claude" /\ prompt = NoPrompt /\ prompts < MaxPrompts
  /\ box' = Append(box, Draft) /\ prompts' = prompts + 1
  /\ UNCHANGED <<has, claude, current, moves, prompt, stash, line, ran, queued, rows>>

Environment ==
  /\ \/ Reports \/ RunsWithoutAsking \/ Opens \/ FileSaysWaiting \/ PersonAnswers
     \/ Moves \/ PutsIntoConversation \/ Ends \/ Starts \/ Stops \/ PersonSends \/ PersonTypes
  /\ UNCHANGED <<keys, loop, written, asked, answer, App>>

\* Ctrl+S sets aside what stands in the prompt; in an empty prompt it brings back what was set aside.
Toggled(b) == IF b # <<>> THEN [box |-> <<>>, stash |-> b] ELSE [box |-> stash, stash |-> <<>>]

\* The second mark is another character than the first, so an old screen can't pass for a new one.
Mark(m, again) == <<m, IF again THEN Parts + 2 ELSE 0>>
Marked(b, m, again) == b # <<>> /\ b[Len(b)] = Mark(m, again)
\* A mark that an earlier message left behind and nothing else.
LeftBehind(b) == Len(b) = 1 /\ b[1][1] # 0 /\ b[1][2] \in {0, Parts + 2}
\* The Backspace before the keys and before the first words takes the mark away.
Unmarked(b, m) == IF Marked(b, m, FALSE) \/ Marked(b, m, TRUE) \/ LeftBehind(b) THEN SubSeq(b, 1, Len(b) - 1) ELSE b

Takes ==
  /\ keys # <<>> /\ keys' = Tail(keys)
  /\ LET key == Head(keys) IN
       CASE has # "claude" /\ key.part <= Parts ->
              /\ line' = line \cup {key.m} /\ UNCHANGED <<prompt, box, stash, queued, ran>>
         [] has # "claude" /\ key.part > Parts ->
              /\ ran' = (ran \/ line # {}) /\ line' = {} /\ UNCHANGED <<prompt, box, stash, queued>>
         [] has = "claude" /\ prompt.stage \in {"open", "said"} ->
              /\ prompt' = IF key.part > Parts THEN NoPrompt ELSE prompt
              /\ UNCHANGED <<line, ran, box, stash, queued>>
         [] has = "claude" /\ prompt.stage \in {"none", "reported"} /\ key.part = 0 ->
              /\ LET toggled == Toggled(Unmarked(box, key.m)) IN
                   box' = Append(toggled.box, Mark(key.m, key.again)) /\ stash' = toggled.stash
              /\ UNCHANGED <<prompt, line, ran, queued>>
         [] has = "claude" /\ prompt.stage \in {"none", "reported"} /\ key.part \in 1..Parts ->
              /\ box' = Append(IF key.part = 1 THEN Unmarked(box, key.m) ELSE box, <<key.m, key.part>>)
              /\ UNCHANGED <<stash, prompt, line, ran, queued>>
         [] has = "claude" /\ prompt.stage \in {"none", "reported"} /\ key.part > Parts ->
              /\ IF box = <<>> THEN UNCHANGED <<box, stash, queued>>
                 ELSE queued' = Append(queued, Given(box)) /\ Returns
              /\ UNCHANGED <<prompt, line, ran>>
  /\ UNCHANGED <<has, claude, current, moves, prompts, rows, loop, written, asked, answer, App>>

(* The gate *)

\* Everything that speaks against typing for m right now; "unsaid" is a prompt no look can see yet.
Signs(c, m) ==
  (IF prompt.stage = "said" THEN {"waiting"} ELSE {})
  \cup (IF prompt.reported /\ prompt.stage \in {"reported", "open"} THEN {"tool"} ELSE {})
  \cup (IF has # "claude" THEN {"background"} ELSE {})
  \cup (IF has = "shell" \/ loop[c].claude # claude THEN {"gone"} ELSE {})
  \cup (IF current # home[m] THEN {"elsewhere"} ELSE {})
Unsaid == IF prompt.stage = "open" /\ ~prompt.reported THEN {"unsaid"} ELSE {}

\* Known keeps what spoke against a write at the gate's last step before it; "early" is a prompt that
\* was open when the text before that write had been taken.
Step(c, at, part, again) ==
  LET other == IF part > 1 /\ box # Words(loop[c].m, part - 1) THEN {"other"} ELSE {}
      early == IF prompt.stage = "open" /\ (at = "look" \/ "early" \in loop[c].known) THEN {"early"} ELSE {} IN
  loop' = [loop EXCEPT ![c].at = at, ![c].part = part, ![c].again = again, ![c].known = Signs(c, loop[c].m) \cup Unsaid \cup early \cup (IF at = "write" THEN other ELSE {})]

Begins(c) ==
  /\ loop[c].at = "idle" /\ asked[c] # <<>>
  /\ Has("oneAtATime") => Typing = {}
  /\ LET m == Head(asked[c]) IN
       IF Has("ids") /\ loop[c].m = m THEN UNCHANGED loop
       ELSE loop' = [loop EXCEPT ![c] = [at |-> "look", m |-> m, part |-> First, again |-> FALSE, claude |-> claude, known |-> {}]]
  /\ asked' = [asked EXCEPT ![c] = Tail(@)]
  /\ UNCHANGED <<Terminal, keys, written, answer, App>>

Ended(c, said) ==
  /\ loop' = [loop EXCEPT ![c] = [Idle EXCEPT !.m = loop[c].m]]
  /\ answer' = [answer EXCEPT ![c] = IF c = channel THEN said ELSE "none"]

Calm == ~left /\ prompts = 0 /\ moves = 0 /\ claude = 1 /\ has = "claude"

\* What the screen shows of Claude's prompt. The mark at its end says that the screen is later than the keys:
\* alone it stands in a clear prompt, behind other text in one that the keys brought back. After that, and before
\* the Return, the prompt has to hold what was typed so far and nothing else. Claude keeps one draft set aside, so
\* the keys would lose it when another one stands in the prompt; then none are written.
Shows(m, part, again) ==
  CASE part = First /\ ~again /\ Has("oneDraft") -> IF Unmarked(drawn.box, m) # <<>> /\ drawn.aside THEN "two" ELSE "clear"
    [] part = 1 /\ Has("screen") /\ Has("mark") ->
         IF drawn.box = <<Mark(m, again)>> THEN "clear"
         ELSE IF ~Marked(drawn.box, m, again) THEN "unknown"
         ELSE IF drawn.aside /\ Has("oneDraft") THEN "two" ELSE "foreign"
    [] part = 1 /\ Has("screen") -> IF Unmarked(drawn.box, m) = <<>> THEN "clear" ELSE "foreign"
    [] part > 1 /\ Has("screenLater") -> IF drawn.box = Words(m, part - 1) THEN "clear" ELSE "unknown"
    [] OTHER -> "clear"

NoWordsYet(part) == part <= 1

\* The gate reads the screen again until its time is up, and a Claude that does nothing else has drawn by then.
Now == [box |-> box, aside |-> stash # <<>>]
DrawnInTime == drawn = Now \/ ~Calm

Looks(c) ==
  LET m == loop[c].m
      part == loop[c].part
      last == part > Parts
      heeded == (IF Has("waiting") THEN {"waiting"} ELSE {})
        \cup (IF Has("tools") THEN {"tool"} ELSE {})
        \cup (IF Has("foreground") /\ (Has("foregroundAtTheEnd") \/ ~last) THEN {"background"} ELSE {})
        \cup (IF Has("sameClaude") THEN {"gone"} ELSE {})
        \cup (IF Has("conversation") THEN {"elsewhere"} ELSE {})
      against == Signs(c, m) \cap heeded
      shows == Shows(m, part, loop[c].again)
      skips == \/ ~Has("lookAgain") /\ part > First
               \/ ~Has("lookAfterText") /\ last
  IN
  /\ loop[c].at = "look"
  /\ part = First /\ Has("emptied") => keys = <<>>
  /\ \/ /\ (against = {} /\ shows = "clear") \/ skips
        /\ IF skips THEN loop' = [loop EXCEPT ![c].at = "write"] ELSE Step(c, "write", part, loop[c].again)
        /\ UNCHANGED answer
     \/ /\ against = {} /\ ~skips /\ shows = "foreign" /\ ~loop[c].again
        /\ Step(c, "write", First, TRUE)
        /\ UNCHANGED answer
     \/ /\ ~skips
        /\ against # {} \/ shows = "two" \/ (shows = "unknown" /\ DrawnInTime) \/ (shows = "foreign" /\ loop[c].again)
        /\ Ended(c, IF NoWordsYet(part) THEN "notTyped" ELSE "stands")
  /\ UNCHANGED <<Terminal, keys, written, asked, App>>

Writes(c) ==
  LET m == loop[c].m
      part == loop[c].part IN
  /\ loop[c].at = "write"
  /\ keys' = Append(keys, [m |-> m, part |-> part, again |-> loop[c].again, known |-> loop[c].known])
  /\ written' = [written EXCEPT ![m] = IF part = 1 THEN @ + 1 ELSE @]
  /\ IF part > Parts THEN Ended(c, "returned")
     ELSE loop' = [loop EXCEPT ![c].at = "taking", ![c].part = part + 1] /\ UNCHANGED answer
  /\ UNCHANGED <<Terminal, asked, App>>

AllTaken(c) ==
  /\ loop[c].at = "taking" /\ (keys = <<>> \/ ~Has("taken")) /\ (prompt.stage # "open" \/ ~Has("settles"))
  /\ Step(c, "look", loop[c].part, loop[c].again)
  /\ UNCHANGED <<Terminal, keys, written, asked, answer, App>>

\* What an earlier message wrote is still on its way when the time is up: nothing is written behind it.
WaitsInVain(c) ==
  /\ loop[c].at = "look" /\ loop[c].part = First /\ keys # <<>> /\ Has("emptied") /\ ~Calm
  /\ Ended(c, "notTyped")
  /\ UNCHANGED <<Terminal, keys, written, asked, App>>

\* Nobody takes the keys in time. They stay where they are and may be taken later.
StopsWaiting(c) ==
  /\ loop[c].at = "taking" /\ keys # <<>> /\ ~Calm
  /\ Ended(c, IF NoWordsYet(loop[c].part) THEN "notTyped" ELSE "stands")
  /\ UNCHANGED <<Terminal, keys, written, asked, App>>

Gate == \E c \in Channels : Begins(c) \/ Looks(c) \/ Writes(c) \/ AllTaken(c) \/ StopsWaiting(c) \/ WaitsInVain(c)

(* The app *)

Open == {"waiting", "sending", "returned", "unknown", "stands"}
OnTheWay == {m \in Messages : state[m] \in {"waiting", "sending"}}
Unsent == {m \in Messages : state[m] = "none"}
Seen(c) == SubSeq(rows[c], 1, seen[c])
Holds(c, t) == {i \in 1..Len(Seen(c)) : Seen(c)[i] # 0 /\ text[Seen(c)[i]] = t}

\* A tap on Send, or on Send Again at a message that may have arrived or stands in the prompt: the new one takes
\* the place of that one. The next tap on Send has to wait until the gate has answered this one.
Sends ==
  /\ OnTheWay = {} /\ Unsent # {}
  /\ LET m == CHOOSE m \in Unsent : \A n \in Unsent : m <= n
         again == {n \in Messages : state[n] \in {"unknown", "stands"}} IN
     \E t \in {text[n] : n \in {n \in Messages : n <= m}} : \E old \in {0} \cup {n \in again : text[n] = t} :
       /\ text' = [text EXCEPT ![m] = t] /\ home' = [home EXCEPT ![m] = viewed]
       /\ state' = [n \in Messages |->
            CASE n = m -> IF ~Has("newerOnly") /\ Holds(viewed, t) # {} THEN "shown" ELSE "waiting"
              [] n = old -> "replaced"
              [] OTHER -> state[n]]
  /\ UNCHANGED <<Terminal, keys, loop, written, asked, answer, channel, opened, left, viewed, seen>>

\* Typing is unlocked and its connection is there: the message goes out on a channel of its own.
GoesOut ==
  /\ channel = 0 /\ opened < MaxChannels /\ channel' = opened + 1 /\ opened' = opened + 1
  /\ \E m \in Messages :
       /\ state[m] = "waiting" /\ state' = [state EXCEPT ![m] = "sending"]
       /\ asked' = [asked EXCEPT ![opened + 1] = IF Has("sendsOnce") THEN <<m>> ELSE <<m, m>>]
  /\ UNCHANGED <<Terminal, keys, loop, written, answer, left, text, home, viewed, seen>>

\* Face ID was refused, the app locked, the Mac can't be reached or takes no messages from this device; or the
\* channel was refused or lost before the app handed it the message.
HeldBack ==
  /\ left' = TRUE
  /\ \E m \in Messages :
       /\ state' = [state EXCEPT ![m] = "back"]
       /\ \/ state[m] = "waiting" /\ UNCHANGED <<channel, asked>>
          \/ /\ state[m] = "sending" /\ channel # 0 /\ asked[channel] # <<>> /\ loop[channel].m = 0
             /\ channel' = 0 /\ asked' = [asked EXCEPT ![channel] = <<>>]
  /\ UNCHANGED <<Terminal, keys, loop, written, answer, opened, text, home, viewed, seen>>

\* The answer ends the channel.
Hears ==
  /\ channel # 0 /\ answer[channel] # "none"
  /\ answer' = [answer EXCEPT ![channel] = "none"] /\ channel' = 0
  /\ LET m == loop[channel].m IN
       state' = [state EXCEPT ![m] =
         IF @ # "sending" /\ Has("firstOutcome") THEN @ ELSE IF answer[channel] = "notTyped" THEN "back" ELSE answer[channel]]
  /\ UNCHANGED <<Terminal, keys, loop, written, asked, opened, left, text, home, viewed, seen>>

Leaves ==
  /\ channel # 0 /\ channel' = 0 /\ answer' = [answer EXCEPT ![channel] = "none"] /\ left' = TRUE
  /\ state' = [m \in Messages |->
       IF state[m] = "sending" THEN IF Has("noRetry") THEN "unknown" ELSE "waiting" ELSE state[m]]
  /\ UNCHANGED <<Terminal, keys, loop, written, asked, opened, text, home, viewed, seen>>

\* A row goes to the oldest message with its text that is still open, so an unknown one or one the person
\* sent from the terminal becomes "shown" too.
SeesRow ==
  /\ seen[viewed] < Len(rows[viewed]) /\ seen' = [seen EXCEPT ![viewed] = @ + 1]
  /\ LET row == rows[viewed][seen[viewed] + 1]
         fits == {m \in Messages : row # 0 /\ state[m] \in Open /\ home[m] = viewed /\ text[m] = text[row]}
         takes == IF Has("onceEach") THEN {m \in fits : \A n \in fits : m <= n} ELSE fits IN
       state' = [m \in Messages |-> IF m \in takes THEN "shown" ELSE state[m]]
  /\ UNCHANGED <<Terminal, keys, loop, written, asked, answer, channel, opened, left, text, home, viewed>>

Follows ==
  /\ viewed # current /\ viewed' = current
  /\ UNCHANGED <<Terminal, keys, loop, written, asked, answer, channel, opened, left, state, text, home, seen>>

\* The Return was written but the conversation doesn't show the message: after a while the app says that it may have
\* arrived. Nothing it can see rules a late row out, so this can come at any time; the row still counts then.
GivesUp ==
  /\ \E m \in Messages : state[m] = "returned" /\ state' = [state EXCEPT ![m] = "unknown"]
  /\ UNCHANGED <<Terminal, keys, loop, written, asked, answer, channel, opened, left, text, home, viewed, seen>>

Device == Sends \/ GoesOut \/ HeldBack \/ Hears \/ Leaves \/ SeesRow \/ Follows \/ GivesUp

Draws == drawn # Now /\ drawn' = Now /\ UNCHANGED <<Terminal, keys, loop, written, asked, answer, App>>

Next ==
  \/ /\ Environment \/ Takes \/ Gate \/ Device
     /\ drawn' = IF "lags" \in Extras THEN drawn ELSE Now'
  \/ Draws
Spec == Init /\ [][Next]_vars

(* Properties *)

\* Harm: Claude gets a message twice for one tap.
AtMostOncePerTap == \A m \in Messages : written[m] <= 1

\* Harm: the phone's words run as a command in the shell.
NothingRunsInTheShell == ~ran

Returning(key) == key.part > Parts

\* Harm: the Return answers a question or allows a tool though the Mac could have known of it.
\* The order that is left: the prompt opens after the whole text was taken, and the first sign of it
\* that a look can read comes after the last look.
ReturnOnlyMeetsWhatShowedAfterTheLastLook ==
  \A i \in DOMAIN keys : Returning(keys[i]) => keys[i].known \cap {"waiting", "tool", "early"} = {}

\* Harm: the same, for a prompt that was already open at the last look.
ReturnOnlyMeetsWhatOpenedAfterTheLastLook ==
  \A i \in DOMAIN keys : Returning(keys[i]) => "unsaid" \notin keys[i].known

\* Harm: words land in a shell, in a prompt or in another conversation though the Mac could have known.
NothingIsTypedAgainstASign == \A i \in DOMAIN keys : keys[i].known \subseteq {"unsaid"}

\* Harm: Claude reads two messages, or a draft from the Mac and a message, as one.
NothingJoinsAMessage ==
  (keys # <<>> /\ Returning(Head(keys)) /\ has = "claude" /\ prompt.stage \in {"none", "reported"})
    => box = Whole(Head(keys).m)

\* Harm: the person at the Mac loses a draft that they had set aside.
NoDraftIsLost ==
  (keys # <<>> /\ Head(keys).part = First /\ has = "claude" /\ prompt.stage \in {"none", "reported"})
    => Unmarked(box, Head(keys).m) = <<>> \/ stash = <<>>

\* Harm: the app says a message arrived that is not in the conversation.
ShownIsInTheConversation ==
  \A c \in Conversations : \A t \in {text[m] : m \in Messages} :
    Cardinality({m \in Messages : state[m] = "shown" /\ home[m] = c /\ text[m] = t}) <= Cardinality(Holds(c, t))

\* Harm: the text is offered again although Claude may have it.
BackMeansNothingWasTyped == \A m \in Messages : state[m] = "back" => written[m] = 0

\* Harm: a message changes its outcome after the person has read it.
AnOutcomeStays ==
  [][\A m \in Messages : state[m] \in {"shown", "back"} => state'[m] = state[m]]_vars

AtRest ==
  /\ keys = <<>> /\ queued = <<>> /\ drawn = Now /\ ~ENABLED Gate /\ channel = 0 /\ OnTheWay = {}
  /\ \A c \in Conversations : seen[c] = Len(rows[c])
\* Harm: a message to a Claude that does nothing else never arrives, or never shows.
ACalmClaudeGetsIt == Calm /\ AtRest => \A m \in Messages : state[m] \in {"none", "shown", "replaced"}


(* The windows that are left. Each of these is violated, which shows that the order exists;
   the skill's second command checks that. None of them is in Send.cfg. *)

AtTheTerminal(key) == keys # <<>> /\ Head(keys) = key
TakenByAPrompt(key) == AtTheTerminal(key) /\ has = "claude" /\ prompt.stage \in {"open", "said"}

\* A prompt opens, or first shows, after the last look and takes the Return.
NoPromptTakesTheReturn == \A i \in DOMAIN keys : Returning(keys[i]) => ~TakenByAPrompt(keys[i])

\* The same for a prompt without a report that the state file doesn't show yet at the last look.
NoPromptIsOpenAtTheLastLook ==
  \A i \in DOMAIN keys : Returning(keys[i]) /\ TakenByAPrompt(keys[i]) => "unsaid" \notin keys[i].known

\* The conversation changes after the last look and the Return is taken in the new one.
NoReturnIsTakenInAnotherConversation ==
  \A i \in DOMAIN keys :
    Returning(keys[i]) /\ AtTheTerminal(keys[i]) /\ has = "claude" /\ prompt = NoPrompt /\ box # <<>>
      => current = home[keys[i].m]

\* Claude holds the message in its queue while the conversation changes.
NoMessageWaitsIntoAnotherConversation ==
  \A c \in Conversations : \A i \in DOMAIN rows[c] : rows[c][i] # 0 => home[rows[c][i]] = c

=============================================================================
