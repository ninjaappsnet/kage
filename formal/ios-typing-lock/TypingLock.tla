--------------------------- MODULE TypingLock ---------------------------
(* Typing from the iOS app (docs/plans/kage-ios.md, slice 4). The app opens
   only after Face ID; typing needs Face ID again and runs over its own SSH
   connection with the typing key, which carries kage1 attach for the session
   on screen, photo uploads and, in slices 5 and 6, actions such as Close Tab.
   Typing locks after 5 idle minutes or when the app leaves the screen, and
   locking closes that connection. What a tab shows always comes from the view
   connection's watch; the attach carries only input and the screen's size. Every step below is one main-actor step in
   TypingLockFeature; Face ID answers, connection events and photo paths arrive
   later as separate actions, tagged with what started them. *)
EXTENDS Naturals

CONSTANTS MaxAttempts, MaxAttaches, MaxKeys, Sessions

VARIABLES
  scene,      \* "active" | "background"
  appLocked,  \* Face ID needed to show anything
  typing,     \* "locked" | "asking" | "unlocked"
  attempt,    \* current unlock attempt; Face ID answers carry theirs
  prompt,     \* attempt of the Face ID prompt on screen, 0 for none
  answers,    \* Face ID answers not yet handled: <<attempt, success>>
  granted,    \* attempts whose Face ID prompt succeeded
  onScreen,   \* session shown, 0 for the list
  attach,     \* [state |-> "none"|"opening"|"open", no, to]; no tags its events
  attaches,   \* attaches started so far
  opened,     \* attaches the Mac opened; their events can be handled late
  photos,     \* photos uploading or answered, not yet pasted: <<attach no, session>>
  action,     \* action waiting for Face ID: the attempt it waits for, 0 for none
  ran,        \* actions sent to the Mac: <<attempt they waited for, typing state>>
  inputs,     \* inputs made so far (bound)
  harm,       \* input written while locked, unseen, or to a session other than its own
  live        \* the screen shown is the session's current one (formal/ios-connection draws it)

vars == <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened,
          photos, action, ran, inputs, harm, live>>

None == [state |-> "none", no |-> 0, to |-> 0]

Init ==
  /\ scene = "active" /\ appLocked = TRUE /\ typing = "locked"
  /\ attempt = 0 /\ prompt = 0 /\ answers = {} /\ granted = {}
  /\ onScreen = 0 /\ attach = None /\ attaches = 0 /\ opened = {} /\ photos = {}
  /\ action = 0 /\ ran = {} /\ inputs = 0 /\ harm = FALSE /\ live = FALSE

Lock ==
  /\ typing' = "locked" /\ attach' = None /\ prompt' = 0 /\ action' = 0

OpenApp ==
  /\ appLocked /\ scene = "active"
  /\ appLocked' = FALSE
  /\ UNCHANGED <<scene, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened, photos,
                 action, ran, inputs, harm, live>>

\* withAction: Close Tab, Merge and the like ask for Face ID first.
AskToType(withAction) ==
  /\ ~appLocked /\ scene = "active" /\ typing = "locked" /\ attempt < MaxAttempts
  /\ typing' = "asking"
  /\ attempt' = attempt + 1
  /\ prompt' = attempt + 1
  /\ action' = IF withAction THEN attempt + 1 ELSE 0
  /\ UNCHANGED <<scene, appLocked, answers, granted, onScreen, attach, attaches, opened, photos, ran, inputs, harm, live>>

FaceIDAnswers(ok) ==
  /\ prompt # 0
  /\ answers' = answers \cup {<<prompt, ok>>}
  /\ prompt' = 0
  /\ granted' = IF ok THEN granted \cup {prompt} ELSE granted
  /\ UNCHANGED <<scene, appLocked, typing, attempt, onScreen, attach, attaches, opened, photos, action, ran,
                 inputs, harm, live>>

StartAttach(s) ==
  IF s = 0
  THEN attach' = None /\ UNCHANGED attaches
  ELSE /\ attaches < MaxAttaches
       /\ attaches' = attaches + 1
       /\ attach' = [state |-> "opening", no |-> attaches + 1, to |-> s]

HandleAnswer(a, ok) ==
  /\ <<a, ok>> \in answers
  /\ answers' = answers \ {<<a, ok>>}
  /\ IF a = attempt /\ typing = "asking"
     THEN IF ok
          THEN /\ typing' = "unlocked"
               /\ StartAttach(onScreen)
               /\ ran' = IF action # 0 THEN ran \cup {<<action, "unlocked", a>>} ELSE ran
               /\ action' = 0
          ELSE typing' = "locked" /\ action' = 0 /\ UNCHANGED <<attach, attaches, ran>>
     ELSE UNCHANGED <<typing, attach, attaches, action, ran>>
  /\ UNCHANGED <<scene, appLocked, attempt, prompt, granted, onScreen, opened, photos, inputs, harm, live>>

\* The user opens another session or goes back to the list.
Show(s) ==
  /\ ~appLocked /\ scene = "active" /\ s # onScreen
  /\ onScreen' = s
  /\ IF typing = "unlocked" THEN StartAttach(s) ELSE UNCHANGED <<attach, attaches>>
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, opened, photos, action, ran,
                 inputs, harm>>
  /\ live' = FALSE

AttachOpens ==
  /\ attach.state = "opening"
  /\ opened' = opened \cup {attach.no}
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, photos,
                 action, ran, inputs, harm, live>>

HandleOpened(n) ==
  /\ n \in opened
  /\ attach' = IF attach.state = "opening" /\ attach.no = n THEN [attach EXCEPT !.state = "open"] ELSE attach
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attaches, opened, photos,
                 action, ran, inputs, harm, live>>

\* Writes input meant for session s; harmful while locked, on another session, or
\* while the screen isn't live: the user answers a question that may be gone.
Written(s) == harm' = (harm \/ ~live \/ typing # "unlocked" \/ scene # "active" \/ appLocked \/ attach.to # s \/ onScreen # s)

\* The compose bar, a quick key or a hardware key: written only to an open
\* attach, otherwise dropped, never kept for later.
Key ==
  /\ inputs < MaxKeys /\ onScreen # 0
  /\ inputs' = inputs + 1
  /\ IF attach.state = "open" /\ live THEN Written(onScreen) ELSE UNCHANGED harm
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened,
                 photos, action, ran, live>>

SendPhoto ==
  /\ inputs < MaxKeys /\ attach.state = "open"
  /\ inputs' = inputs + 1
  /\ photos' = photos \cup {<<attach.no, attach.to>>}
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened,
                 action, ran, harm, live>>

\* The Mac answers with the photo's path: pasted only into the same attach.
PhotoAnswered(p) ==
  /\ p \in photos
  /\ photos' = photos \ {p}
  /\ IF attach.state = "open" /\ attach.no = p[1] /\ live THEN Written(p[2]) ELSE UNCHANGED harm
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened,
                 action, ran, inputs, live>>

IdleFor5Minutes ==
  /\ typing = "unlocked"
  /\ Lock
  /\ UNCHANGED <<scene, appLocked, attempt, answers, granted, onScreen, attaches, opened, photos, ran, inputs, harm, live>>

LeaveScreen ==
  /\ scene = "active" /\ scene' = "background" /\ appLocked' = TRUE
  /\ Lock
  /\ UNCHANGED <<attempt, answers, granted, onScreen, attaches, opened, photos, ran, inputs, harm>>
  /\ live' = FALSE

ComeBack ==
  /\ scene = "background" /\ scene' = "active"
  /\ UNCHANGED <<appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened, photos,
                 action, ran, inputs, harm, live>>

\* The Mac or the network closes the typing connection.
Dropped ==
  /\ typing = "unlocked"
  /\ Lock
  /\ UNCHANGED <<scene, appLocked, attempt, answers, granted, onScreen, attaches, opened, photos, ran, inputs, harm, live>>

\* The watch shows its first screen, or ends or loses its connection; typing has its own.
ScreenIsLive ==
  /\ scene = "active" /\ ~appLocked /\ onScreen # 0 /\ ~live
  /\ live' = TRUE
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened,
                 photos, action, ran, inputs, harm>>

ScreenStops ==
  /\ live /\ live' = FALSE
  /\ UNCHANGED <<scene, appLocked, typing, attempt, prompt, answers, granted, onScreen, attach, attaches, opened,
                 photos, action, ran, inputs, harm>>

Next ==
  \/ OpenApp \/ \E w \in BOOLEAN : AskToType(w) \/ \E ok \in BOOLEAN : FaceIDAnswers(ok)
  \/ \E a \in 1..MaxAttempts, ok \in BOOLEAN : HandleAnswer(a, ok)
  \/ \E s \in Sessions \cup {0} : Show(s)
  \/ AttachOpens \/ \E n \in 1..MaxAttaches : HandleOpened(n)
  \/ Key \/ SendPhoto \/ \E p \in photos : PhotoAnswered(p)
  \/ ScreenIsLive \/ ScreenStops
  \/ IdleFor5Minutes \/ LeaveScreen \/ ComeBack \/ Dropped

Spec == Init /\ [][Next]_vars

\* Harm: input reaches an agent while typing looks locked or the screen is an old one, or reaches a session
\* other than the one on screen when it was made ("1" approves something).
NoStrayInput == ~harm

\* Harm: the Mac keeps a typing connection the phone shows as locked.
LockedMeansNoConnection == typing # "unlocked" => attach.state = "none"

\* Harm: typing goes to a session the user isn't looking at.
AttachedToWhatIsShown == attach.state # "none" => attach.to = onScreen

\* Harm: input is written to a session the Mac has not opened yet and gets lost.
OpenMeansOpened == attach.state = "open" => attach.no \in opened

\* Harm: a late Face ID answer unlocks typing behind a locked app.
UnlockedOnlyOnScreen == typing = "unlocked" => (scene = "active" /\ ~appLocked)

\* Harm: Face ID given for an earlier attempt unlocks a later one nobody approved.
UnlockedOnlyByThisFaceID == typing = "unlocked" => attempt \in granted

\* Harm: a Close or Merge the user gave up on runs after a later unlock.
ActionsRunOnlyOnTheirOwnFaceID == \A r \in ran : r[1] = r[3] /\ r[1] \in granted
PendingOnlyWhileAsking == action # 0 => (typing = "asking" /\ action = attempt)

Safety ==
  /\ NoStrayInput /\ LockedMeansNoConnection /\ AttachedToWhatIsShown /\ OpenMeansOpened /\ UnlockedOnlyOnScreen
  /\ UnlockedOnlyByThisFaceID /\ ActionsRunOnlyOnTheirOwnFaceID /\ PendingOnlyWhileAsking
=============================================================================