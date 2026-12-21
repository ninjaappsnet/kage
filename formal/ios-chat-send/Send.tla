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
   (Drawing.cfg, and Late.cfg with two messages), "types", a person who types at the Mac while a message goes
   in (Typing.cfg), "two", a draft that stands while another one is set aside (Drafts.cfg, Late.cfg),
   "dies", a gate that ends at any moment without a word (Late.cfg), and "blank", a prompt that holds only white
   space (empty rows or spaces), which Ctrl+S can't set aside (Drafts.cfg), and "spaces", white space that the person
   at the Mac types before the first words of a message (Typing.cfg). *)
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
  coming,    \* what it will show after that, in order: what the prompt has been since
  line,      \* parts standing on the shell's line
  ran,       \* the shell ran a part of a message
  queued,    \* what Claude was given and has not put into a conversation
  rows,      \* per conversation: the person's messages in its file, 0 for other text
  keys,      \* written to the terminal and not taken yet, in order
  loop,      \* per channel: where the gate is
  used,      \* the last of the four marks that any gate left at the end of the prompt, kept between messages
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

vars == <<has, claude, current, moves, prompt, prompts, box, stash, drawn, coming, line, ran, queued, rows, keys,
          loop, used, written, asked, answer, channel, opened, left, state, text, home, viewed, seen>>
Terminal == <<has, claude, current, moves, prompt, prompts, box, stash, line, ran, queued, rows>>
App == <<channel, opened, left, state, text, home, viewed, seen>>

Channels == 1..MaxChannels
Conversations == {1, 2}
Draft == <<0, 0>>
\* White space only: no letter shows it. Ctrl+S doesn't set it aside, and with a draft set aside it brings that one
\* back in its place (measured on 2.1.353, hold/screen/white-24-80.log).
Blank == <<0, 5>>
NoPrompt == [stage |-> "none", reported |-> FALSE]
NoKeys == [backs |-> 0, sets |-> FALSE, mark |-> 0]
Idle == [at |-> "idle", m |-> 0, part |-> 0, own |-> <<>>, base |-> <<>>, key |-> NoKeys, claude |-> 0, known |-> {}]
Has(guard) == guard \in Guards
Words(m, parts) == [p \in 1..parts |-> <<m, p>>]
Whole(m) == Words(m, Parts)

(* A mark is one of four letters, and every message uses the same four. Words and a draft can end in one of them too:
   here the last part of a message ends in the first, a draft in the second. *)
Letters == 1..4
Mark(e) == <<0, e>>
IsMark(x) == x[1] = 0 /\ x[2] \in Letters
EndOf(b) ==
  IF b = <<>> THEN 0
  ELSE LET x == b[Len(b)] IN CASE x[1] = 0 -> IF x = Draft THEN 2 ELSE x[2] [] x[2] = Parts -> 1 [] OTHER -> 0
Without(b, n) == SubSeq(b, 1, IF Len(b) > n THEN Len(b) - n ELSE 0)
EndsInMarks(b, n) == \A i \in 1..Len(b) : i > Len(b) - n => IsMark(b[i])
Inked(b) == SelectSeq(b, LAMBDA x : x # Blank)
OnlyBlank(b) == b # <<>> /\ Inked(b) = <<>>

Init ==
  /\ has = "claude" /\ claude = 1 /\ current = 1 /\ moves = 0
  /\ prompt = NoPrompt /\ prompts = 0
  /\ \E standing \in {<<>>, <<Draft>>} \cup (IF "blank" \in Extras THEN {<<Blank>>} ELSE {}), aside \in {<<>>, <<Draft>>} :
       /\ standing = <<>> \/ aside = <<>> \/ "two" \in Extras \/ standing = <<Blank>>
       /\ box = standing /\ stash = aside /\ drawn = [box |-> standing, aside |-> aside # <<>>]
  /\ coming = <<>> /\ line = {} /\ ran = FALSE
  /\ queued = <<>> /\ rows = [c \in Conversations |-> <<>>] /\ keys = <<>>
  /\ loop = [c \in Channels |-> Idle] /\ used = 0 /\ written = [m \in Messages |-> 0]
  /\ asked = [c \in Channels |-> <<>>] /\ answer = [c \in Channels |-> "none"]
  /\ channel = 0 /\ opened = 0 /\ left = FALSE
  /\ state = [m \in Messages |-> "none"] /\ text = [m \in Messages |-> m] /\ home = [m \in Messages |-> 0]
  /\ viewed = 1 /\ seen = [c \in Conversations |-> 0]

Typing == {c \in Channels : loop[c].at # "idle"}
\* A person is slower than the gate, which looks again within milliseconds once it has begun to type.
NothingHalfTyped == keys = <<>> /\ \A c \in Channels : loop[c].at = "idle" \/ (loop[c].at = "look" /\ loop[c].part = 0 /\ loop[c].own = <<>>)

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
  /\ has = "claude" /\ prompt = NoPrompt /\ NothingHalfTyped /\ Typing = {} /\ Inked(box) # <<>>
  /\ queued' = Append(queued, Given(box)) /\ Returns
  /\ UNCHANGED <<has, claude, current, moves, prompt, prompts, line, ran, rows>>

\* Letters typed at the Mac while a message goes in.
PersonTypes ==
  /\ "types" \in Extras /\ has = "claude" /\ prompt = NoPrompt /\ prompts < MaxPrompts
  /\ \E typed \in {Draft} \cup (IF "spaces" \in Extras /\ \A c \in DOMAIN loop : loop[c].part = 0 THEN {Blank} ELSE {}) :
       box' = Append(box, typed)
  /\ prompts' = prompts + 1
  /\ UNCHANGED <<has, claude, current, moves, prompt, stash, line, ran, queued, rows>>

Environment ==
  /\ \/ Reports \/ RunsWithoutAsking \/ Opens \/ FileSaysWaiting \/ PersonAnswers
     \/ Moves \/ PutsIntoConversation \/ Ends \/ Starts \/ Stops \/ PersonSends \/ PersonTypes
  /\ UNCHANGED <<keys, loop, used, written, asked, answer, App>>

\* Ctrl+S sets aside what stands in the prompt; in one with nothing but white space it brings back what was set aside.
Toggled(b) ==
  IF Inked(b) # <<>> THEN [box |-> <<>>, stash |-> b]
  ELSE IF stash # <<>> THEN [box |-> stash, stash |-> <<>>]
  ELSE [box |-> b, stash |-> stash]

(* What one write does, in this order: Backspaces, Ctrl+S, the mark, or a part of the message behind them. Part 0 holds
   no words. *)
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
              /\ LET kept == Without(box, key.backs)
                     toggled == IF key.sets THEN Toggled(kept) ELSE [box |-> kept, stash |-> stash] IN
                   /\ box' = IF key.mark = 0 THEN toggled.box ELSE Append(toggled.box, Mark(key.mark))
                   /\ stash' = toggled.stash
              /\ UNCHANGED <<prompt, line, ran, queued>>
         [] has = "claude" /\ prompt.stage \in {"none", "reported"} /\ key.part \in 1..Parts ->
              /\ box' = Append(Without(box, key.backs), <<key.m, key.part>>)
              /\ UNCHANGED <<stash, prompt, line, ran, queued>>
         [] has = "claude" /\ prompt.stage \in {"none", "reported"} /\ key.part > Parts ->
              /\ IF Inked(box) = <<>> THEN UNCHANGED <<box, stash, queued>>
                 ELSE queued' = Append(queued, Given(box)) /\ Returns
              /\ UNCHANGED <<prompt, line, ran>>
  /\ UNCHANGED <<has, claude, current, moves, prompts, rows, loop, used, written, asked, answer, App>>

(* The gate *)

\* Everything that speaks against typing for m right now; "unsaid" is a prompt no look can see yet.
Signs(c, m) ==
  (IF prompt.stage = "said" THEN {"waiting"} ELSE {})
  \cup (IF prompt.reported /\ prompt.stage \in {"reported", "open"} THEN {"tool"} ELSE {})
  \cup (IF has # "claude" THEN {"background"} ELSE {})
  \cup (IF has = "shell" \/ loop[c].claude # claude THEN {"gone"} ELSE {})
  \cup (IF current # home[m] THEN {"elsewhere"} ELSE {})
Unsaid == IF prompt.stage = "open" /\ ~prompt.reported THEN {"unsaid"} ELSE {}

Now == [box |-> box, aside |-> stash # <<>>]

\* Known keeps what spoke against a write at the gate's last step before it; "early" is a prompt that
\* was open when the text before that write had been taken, "old" a screen that is older than a key written before
\* the gate's last mark.
Known(c, at) ==
  LET part == loop[c].part
      other == IF part > 0 /\ box # Words(loop[c].m, part) THEN {"other"} ELSE {}
      early == IF prompt.stage = "open" /\ (at = "look" \/ "early" \in loop[c].known) THEN {"early"} ELSE {}
      withoutTheMark == IF part = 0 /\ loop[c].own # <<>> THEN {[Now EXCEPT !.box = Without(@, 1)]} ELSE {}
      old == IF drawn \in {Now} \cup withoutTheMark THEN {} ELSE {"old"} IN
  Signs(c, loop[c].m) \cup Unsaid \cup early \cup (IF at = "write" THEN other \cup old ELSE {})

Begins(c) ==
  /\ loop[c].at = "idle" /\ asked[c] # <<>>
  /\ Has("oneAtATime") => Typing = {}
  /\ LET m == Head(asked[c]) IN
       IF Has("ids") /\ loop[c].m = m THEN UNCHANGED loop
       ELSE loop' = [loop EXCEPT ![c] = [Idle EXCEPT !.at = "look", !.m = m, !.claude = claude]]
  /\ asked' = [asked EXCEPT ![c] = Tail(@)]
  /\ UNCHANGED <<Terminal, keys, used, written, answer, App>>

Ended(c, said) ==
  /\ loop' = [loop EXCEPT ![c] = [Idle EXCEPT !.m = loop[c].m]]
  /\ answer' = [answer EXCEPT ![c] = IF c = channel THEN said ELSE "none"]

Calm == ~left /\ prompts = 0 /\ moves = 0 /\ claude = 1 /\ has = "claude"

(* What the screen says about the next write. The first key of a message is a mark alone, because the screen it is
   chosen from can be older than the keys an earlier message left: a mark destroys nothing. When the prompt is what it
   was then (base) and the mark, the screen is later than every key before that mark, given that the last mark any gate
   left there was another one. A prompt that ends in the mark but is not what it was shows that the first screen was
   old: one more mark, from there. Only then come keys that can destroy something, and they begin with a Backspace for
   each of these marks (own). Claude keeps one draft set aside, so Ctrl+S would lose it when another one stands in the
   prompt: then the marks are taken back and nothing is typed. *)
Following(e) == (e % 4) + 1
NextMark ==
  LET next == IF Has("rotates") THEN Following(used) ELSE 1 IN IF next = EndOf(Inked(drawn.box)) THEN Following(next) ELSE next

LoneMark(b) == Len(b) = 1 /\ IsMark(b[1])
Writing(backs, sets, mark) == [says |-> "write", key |-> [backs |-> backs, sets |-> sets, mark |-> mark]]
FirstWords(backs) == [says |-> "words", key |-> [NoKeys EXCEPT !.backs = backs]]
Wait == [says |-> "again", key |-> NoKeys]
TwoDrafts(b) == b # <<>> /\ drawn.aside /\ Has("oneDraft")
\* What the gate reads of the screen: white space too, once it looks for it.
Read(b) == IF Has("whiteSpace") THEN b ELSE Inked(b)

\* White space alone can't be set aside, so nothing is typed into it.
FirstKeys ==
  LET b == Read(drawn.box) IN
  IF TwoDrafts(b) /\ ~LoneMark(b) THEN Wait
  ELSE IF OnlyBlank(b) THEN Wait
  ELSE IF Has("markFirst") THEN Writing(0, FALSE, NextMark)
  ELSE Writing(IF TwoDrafts(b) THEN 1 ELSE 0, TRUE, NextMark)

\* The screen is later when its letters are: white space doesn't take part in that proof.
AfterAMark(own, base) ==
  LET mark == own[Len(own)]
      isLater == Inked(drawn.box) = Append(Inked(base), Mark(mark))
      stands == Without(Read(drawn.box), Len(own)) IN
  IF ~Has("screen") THEN FirstWords(Len(own))
  ELSE IF ~isLater /\ Has("mark") THEN
    IF EndOf(Inked(drawn.box)) = mark /\ Len(own) < 4 THEN Writing(0, FALSE, NextMark) ELSE Wait
  ELSE IF stands = <<>> THEN FirstWords(Len(own))
  ELSE IF OnlyBlank(stands) THEN Writing(Len(own), FALSE, 0)
  ELSE IF ~TwoDrafts(stands) THEN Writing(Len(own), TRUE, NextMark)
  ELSE IF LoneMark(stands) THEN Writing(Len(own) + 1, FALSE, NextMark)
  ELSE Writing(Len(own), FALSE, 0)

\* After the first words, and before the Return, the prompt has to hold what was typed so far and nothing else.
AfterWords(c) ==
  IF ~Has("screenLater") \/ Inked(drawn.box) = Words(loop[c].m, loop[c].part) THEN [says |-> "words", key |-> NoKeys] ELSE Wait

TakesBack(c) == loop[c].own # <<>> /\ loop[c].key.mark = 0
Chosen(c) ==
  IF loop[c].part > 0 THEN AfterWords(c)
  ELSE IF loop[c].own = <<>> THEN FirstKeys
  ELSE AfterAMark(loop[c].own, loop[c].base)

\* The gate reads the screen again until its time is up, and a Claude that does nothing else has drawn by then.
DrawnInTime == coming = <<>> \/ ~Calm

Looks(c) ==
  LET m == loop[c].m
      part == loop[c].part
      last == part = Parts
      begins == part = 0 /\ loop[c].own = <<>>
      heeded == (IF Has("waiting") THEN {"waiting"} ELSE {})
        \cup (IF Has("tools") THEN {"tool"} ELSE {})
        \cup (IF Has("foreground") /\ (Has("foregroundAtTheEnd") \/ ~last) THEN {"background"} ELSE {})
        \cup (IF Has("sameClaude") THEN {"gone"} ELSE {})
        \cup (IF Has("conversation") THEN {"elsewhere"} ELSE {})
      against == Signs(c, m) \cap heeded
      next == Chosen(c)
      addsAMark == next.key.mark # 0 /\ next.key.backs = 0 /\ ~next.key.sets
      skips == \/ ~Has("lookAgain") /\ ~begins
               \/ ~Has("lookAfterText") /\ last
  IN
  /\ loop[c].at = "look"
  /\ begins /\ Has("emptied") => keys = <<>>
  /\ \/ /\ (~TakesBack(c) /\ against = {}) \/ skips
        /\ next.says # "again"
        /\ loop' = [loop EXCEPT ![c].at = "write", ![c].key = next.key, 
                               ![c].own = IF next.says = "words" THEN <<>> ELSE IF next.key.mark = 0 THEN @
                                          ELSE IF addsAMark THEN Append(@, next.key.mark) ELSE <<next.key.mark>>,
                               ![c].base = IF addsAMark THEN drawn.box ELSE <<>>,
                               ![c].known = IF skips THEN @ ELSE Known(c, "write")]
        /\ UNCHANGED answer
     \/ /\ ~skips
        /\ against # {} \/ TakesBack(c) \/ (next.says = "again" /\ DrawnInTime)
        /\ Ended(c, IF part = 0 THEN "notTyped" ELSE "stands")
  /\ UNCHANGED <<Terminal, keys, used, written, asked, App>>

\* A mark or what takes marks away, else the next part of the message or the Return.
Writes(c) ==
  LET m == loop[c].m
      key == loop[c].key
      words == loop[c].own = <<>>
      part == IF words THEN loop[c].part + 1 ELSE 0
      leaves == IF words THEN EndOf(<<<<m, part>>>>) ELSE key.mark IN
  /\ loop[c].at = "write"
  /\ keys' = Append(keys, [m |-> m, part |-> part, backs |-> key.backs, sets |-> key.sets, mark |-> key.mark, known |-> loop[c].known])
  /\ written' = [written EXCEPT ![m] = IF part = 1 THEN @ + 1 ELSE @]
  /\ used' = IF Has("rotates") /\ part <= Parts /\ leaves # 0 THEN leaves ELSE used
  /\ IF part > Parts THEN Ended(c, "returned")
     ELSE /\ loop' = [loop EXCEPT ![c].at = "taking", ![c].part = part]
          /\ UNCHANGED answer
  /\ UNCHANGED <<Terminal, asked, App>>

AllTaken(c) ==
  /\ loop[c].at = "taking" /\ (keys = <<>> \/ ~Has("taken")) /\ (prompt.stage # "open" \/ ~Has("settles"))
  /\ loop' = [loop EXCEPT ![c].at = "look", ![c].known = Known(c, "look")]
  /\ UNCHANGED <<Terminal, keys, used, written, asked, answer, App>>

\* What an earlier message wrote is still on its way when the time is up: nothing is written behind it.
WaitsInVain(c) ==
  /\ loop[c].at = "look" /\ loop[c].part = 0 /\ loop[c].own = <<>> /\ keys # <<>> /\ Has("emptied") /\ ~Calm
  /\ Ended(c, "notTyped")
  /\ UNCHANGED <<Terminal, keys, used, written, asked, App>>

\* Nobody takes the keys in time. They stay where they are and may be taken later.
StopsWaiting(c) ==
  /\ loop[c].at = "taking" /\ keys # <<>> /\ ~Calm
  /\ Ended(c, IF loop[c].part = 0 THEN "notTyped" ELSE "stands")
  /\ UNCHANGED <<Terminal, keys, used, written, asked, App>>

\* The gate's process ends with its connection, at any step and without an answer.
Dies(c) ==
  /\ "dies" \in Extras /\ loop[c].at # "idle" /\ ~Calm /\ Ended(c, "none")
  /\ UNCHANGED <<Terminal, keys, used, written, asked, App>>

Gate ==
  \E c \in Channels :
    Begins(c) \/ Looks(c) \/ Writes(c) \/ AllTaken(c) \/ StopsWaiting(c) \/ WaitsInVain(c) \/ Dies(c)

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
  /\ UNCHANGED <<Terminal, keys, loop, used, written, asked, answer, channel, opened, left, viewed, seen>>

\* Typing is unlocked and its connection is there: the message goes out on a channel of its own.
GoesOut ==
  /\ channel = 0 /\ opened < MaxChannels /\ channel' = opened + 1 /\ opened' = opened + 1
  /\ \E m \in Messages :
       /\ state[m] = "waiting" /\ state' = [state EXCEPT ![m] = "sending"]
       /\ asked' = [asked EXCEPT ![opened + 1] = IF Has("sendsOnce") THEN <<m>> ELSE <<m, m>>]
  /\ UNCHANGED <<Terminal, keys, loop, used, written, answer, left, text, home, viewed, seen>>

\* Face ID was refused, the app locked, the Mac can't be reached or takes no messages from this device; or the
\* channel was refused or lost before the app handed it the message.
HeldBack ==
  /\ left' = TRUE
  /\ \E m \in Messages :
       /\ state' = [state EXCEPT ![m] = "back"]
       /\ \/ state[m] = "waiting" /\ UNCHANGED <<channel, asked>>
          \/ /\ state[m] = "sending" /\ channel # 0 /\ asked[channel] # <<>> /\ loop[channel].m = 0
             /\ channel' = 0 /\ asked' = [asked EXCEPT ![channel] = <<>>]
  /\ UNCHANGED <<Terminal, keys, loop, used, written, answer, opened, text, home, viewed, seen>>

\* The answer ends the channel.
Hears ==
  /\ channel # 0 /\ answer[channel] # "none"
  /\ answer' = [answer EXCEPT ![channel] = "none"] /\ channel' = 0
  /\ LET m == loop[channel].m IN
       state' = [state EXCEPT ![m] =
         IF @ # "sending" /\ Has("firstOutcome") THEN @ ELSE IF answer[channel] = "notTyped" THEN "back" ELSE answer[channel]]
  /\ UNCHANGED <<Terminal, keys, loop, used, written, asked, opened, left, text, home, viewed, seen>>

Leaves ==
  /\ channel # 0 /\ channel' = 0 /\ answer' = [answer EXCEPT ![channel] = "none"] /\ left' = TRUE
  /\ state' = [m \in Messages |->
       IF state[m] = "sending" THEN IF Has("noRetry") THEN "unknown" ELSE "waiting" ELSE state[m]]
  /\ UNCHANGED <<Terminal, keys, loop, used, written, asked, opened, text, home, viewed, seen>>

\* A row goes to the oldest message with its text that is still open, so an unknown one or one the person
\* sent from the terminal becomes "shown" too.
SeesRow ==
  /\ seen[viewed] < Len(rows[viewed]) /\ seen' = [seen EXCEPT ![viewed] = @ + 1]
  /\ LET row == rows[viewed][seen[viewed] + 1]
         fits == {m \in Messages : row # 0 /\ state[m] \in Open /\ home[m] = viewed /\ text[m] = text[row]}
         takes == IF Has("onceEach") THEN {m \in fits : \A n \in fits : m <= n} ELSE fits IN
       state' = [m \in Messages |-> IF m \in takes THEN "shown" ELSE state[m]]
  /\ UNCHANGED <<Terminal, keys, loop, used, written, asked, answer, channel, opened, left, text, home, viewed>>

Follows ==
  /\ viewed # current /\ viewed' = current
  /\ UNCHANGED <<Terminal, keys, loop, used, written, asked, answer, channel, opened, left, state, text, home, seen>>

\* The Return was written but the conversation doesn't show the message: after a while the app says that it may have
\* arrived. Nothing it can see rules a late row out, so this can come at any time; the row still counts then.
GivesUp ==
  /\ \E m \in Messages : state[m] = "returned" /\ state' = [state EXCEPT ![m] = "unknown"]
  /\ UNCHANGED <<Terminal, keys, loop, used, written, asked, answer, channel, opened, left, text, home, viewed, seen>>

Device == Sends \/ GoesOut \/ HeldBack \/ Hears \/ Leaves \/ SeesRow \/ Follows \/ GivesUp

\* A late screen shows one state of the prompt after the other, and may leave some out.
Draws ==
  /\ \E i \in DOMAIN coming : drawn' = coming[i] /\ coming' = SubSeq(coming, i + 1, Len(coming))
  /\ UNCHANGED <<Terminal, keys, loop, used, written, asked, answer, App>>

Next ==
  \/ /\ Environment \/ Takes \/ Gate \/ Device
     /\ IF "lags" \in Extras
        THEN drawn' = drawn /\ coming' = IF Now' = Now THEN coming ELSE Append(coming, Now')
        ELSE drawn' = Now' /\ coming' = coming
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
NothingIsTypedAgainstASign == \A i \in DOMAIN keys : keys[i].known \subseteq {"unsaid", "old"}

\* Harm: Claude reads two messages, or a draft from the Mac and a message, as one.
NothingJoinsAMessage ==
  (keys # <<>> /\ Returning(Head(keys)) /\ has = "claude" /\ prompt.stage \in {"none", "reported"})
    => box = Whole(Head(keys).m)

TakenByThePrompt == keys # <<>> /\ has = "claude" /\ prompt.stage \in {"none", "reported"}

\* Harm: the person at the Mac loses a draft that they had set aside.
NoDraftIsLost == TakenByThePrompt /\ Head(keys).sets => Without(box, Head(keys).backs) = <<>> \/ stash = <<>>

\* Harm: a Backspace takes a letter of a draft, or of a message that stands there.
OnlyMarksAreTakenAway == TakenByThePrompt => EndsInMarks(box, Head(keys).backs)

\* Harm: a draft is lost or cut short because the screen was older than the keys an earlier message left. Every key
\* but a mark alone is chosen from a screen that is later than all keys written before the gate's last mark.
NothingIsDecidedOnAnOldScreen ==
  \A i \in DOMAIN keys : keys[i].part > 0 \/ keys[i].backs > 0 \/ keys[i].sets => "old" \notin keys[i].known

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
  /\ keys = <<>> /\ queued = <<>> /\ coming = <<>> /\ ~ENABLED Gate /\ channel = 0 /\ OnTheWay = {}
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

(* Three messages whose gates end early, for the letter of the marks (Marks.cfg): only the keys before the first words,
   and nothing is sent at the Mac meanwhile. *)
OnlyTheFirstKeys == queued = <<>> /\ \A m \in Messages : written[m] = 0 /\ text[m] = m

=============================================================================
