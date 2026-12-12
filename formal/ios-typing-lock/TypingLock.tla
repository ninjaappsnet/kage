--------------------------- MODULE TypingLock ---------------------------
(* Typing from the iOS app (docs/plans/kage-ios.md, slice 4). The app opens
   only after Face ID; typing needs Face ID again and runs over its own SSH
   connection with the typing key (kage1 attach). Typing locks after 5 idle
   minutes or when the app leaves the screen, and locking closes that
   connection. Every step below is one main-actor step in TypingLockFeature;
   Face ID answers and connection events arrive later as separate actions,
   tagged with the attempt that started them. *)
EXTENDS Naturals

CONSTANTS MaxAttempts, MaxKeys

VARIABLES
  scene,      \* "active" | "background"
  appLocked,  \* Face ID needed to show anything
  typing,     \* "locked" | "asking" | "unlocked"
  attempt,    \* current unlock attempt; Face ID answers and connections carry theirs
  prompt,     \* attempt of the Face ID prompt on screen, 0 for none
  conn,       \* typing connection: [state |-> "none"|"opening"|"open", of |-> attempt]
  answers,    \* Face ID answers not yet handled: set of <<attempt, success>>
  opened,     \* connection-open events not yet handled: set of attempts
  keys,       \* keystrokes made so far (bound)
  sentLocked, \* a keystroke was written to the session while typing was not unlocked
  granted     \* attempts whose Face ID prompt succeeded

vars == <<scene, appLocked, typing, attempt, prompt, conn, answers, opened, keys, sentLocked, granted>>

None == [state |-> "none", of |-> 0]

Init ==
  /\ scene = "active" /\ appLocked = TRUE /\ typing = "locked"
  /\ attempt = 0 /\ prompt = 0 /\ conn = None
  /\ answers = {} /\ opened = {} /\ keys = 0 /\ sentLocked = FALSE /\ granted = {}

Lock ==
  /\ typing' = "locked"
  /\ conn' = None
  /\ prompt' = 0

OpenApp ==
  /\ appLocked /\ scene = "active"
  /\ appLocked' = FALSE
  /\ UNCHANGED <<scene, typing, attempt, prompt, conn, answers, opened, keys, sentLocked, granted>>

AskToType ==
  /\ ~appLocked /\ scene = "active" /\ typing = "locked" /\ attempt < MaxAttempts
  /\ typing' = "asking"
  /\ attempt' = attempt + 1
  /\ prompt' = attempt + 1
  /\ UNCHANGED <<scene, appLocked, conn, answers, opened, keys, sentLocked, granted>>

FaceIDAnswers(ok) ==
  /\ prompt # 0
  /\ answers' = answers \cup {<<prompt, ok>>}
  /\ prompt' = 0
  /\ granted' = IF ok THEN granted \cup {prompt} ELSE granted
  /\ UNCHANGED <<scene, appLocked, typing, attempt, conn, opened, keys, sentLocked>>

HandleAnswer(a, ok) ==
  /\ <<a, ok>> \in answers
  /\ answers' = answers \ {<<a, ok>>}
  /\ IF a = attempt /\ typing = "asking" /\ scene = "active" /\ ~appLocked
     THEN IF ok
          THEN /\ typing' = "unlocked"
               /\ conn' = [state |-> "opening", of |-> a]
          ELSE /\ typing' = "locked" /\ UNCHANGED conn
     ELSE UNCHANGED <<typing, conn>>
  /\ UNCHANGED <<scene, appLocked, attempt, prompt, opened, keys, sentLocked, granted>>

ConnectionOpens ==
  /\ conn.state = "opening"
  /\ opened' = opened \cup {conn.of}
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, conn, answers, keys, sentLocked, granted>>

HandleOpened(a) ==
  /\ a \in opened
  /\ opened' = opened \ {a}
  /\ IF conn.state = "opening" /\ conn.of = a
     THEN conn' = [state |-> "open", of |-> a]
     ELSE UNCHANGED conn
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, keys, sentLocked, granted>>

\* A key from the compose bar, a quick key or a hardware keyboard: written only
\* to an open typing connection, otherwise dropped.
Key ==
  /\ keys < MaxKeys
  /\ keys' = keys + 1
  /\ IF conn.state = "open"
     THEN sentLocked' = (sentLocked \/ typing # "unlocked" \/ scene # "active" \/ appLocked)
     ELSE UNCHANGED sentLocked
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, conn, answers, opened, granted>>

IdleFor5Minutes ==
  /\ typing = "unlocked"
  /\ Lock
  /\ UNCHANGED <<scene, appLocked, attempt, answers, opened, keys, sentLocked, granted>>

LeaveScreen ==
  /\ scene = "active"
  /\ scene' = "background"
  /\ appLocked' = TRUE
  /\ Lock
  /\ UNCHANGED <<attempt, answers, opened, keys, sentLocked, granted>>

ComeBack ==
  /\ scene = "background"
  /\ scene' = "active"
  /\ UNCHANGED <<appLocked, typing, attempt, prompt, conn, answers, opened, keys, sentLocked, granted>>

\* The Mac or the network closes the typing connection.
Dropped ==
  /\ conn.state # "none"
  /\ conn' = None
  /\ typing' = IF typing = "unlocked" THEN "locked" ELSE typing
  /\ UNCHANGED <<scene, appLocked, attempt, prompt, answers, opened, keys, sentLocked, granted>>

Next ==
  \/ OpenApp \/ AskToType \/ FaceIDAnswers(TRUE) \/ FaceIDAnswers(FALSE)
  \/ \E a \in 1..MaxAttempts, ok \in BOOLEAN : HandleAnswer(a, ok)
  \/ ConnectionOpens \/ \E a \in 1..MaxAttempts : HandleOpened(a)
  \/ Key \/ IdleFor5Minutes \/ LeaveScreen \/ ComeBack \/ Dropped

Spec == Init /\ [][Next]_vars

\* Harm: someone holding an unlocked-looking phone types into an agent.
NothingSentWhileLocked == ~sentLocked

\* Harm: the Mac keeps a typing connection the phone shows as locked.
LockedMeansNoConnection == typing # "unlocked" => conn.state = "none"

\* Harm: a late Face ID answer unlocks typing behind a locked app.
UnlockedOnlyOnScreen == typing = "unlocked" => (scene = "active" /\ ~appLocked)

\* Harm: Face ID given for an earlier attempt unlocks a later one nobody approved.
UnlockedOnlyByThisFaceID == typing = "unlocked" => attempt \in granted

Safety == NothingSentWhileLocked /\ LockedMeansNoConnection /\ UnlockedOnlyOnScreen /\ UnlockedOnlyByThisFaceID
=============================================================================
