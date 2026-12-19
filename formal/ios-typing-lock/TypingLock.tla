--------------------------- MODULE TypingLock ---------------------------
(* Typing from the iOS app (docs/plans/kage-ios.md, slice 4). The app opens
   only after Face ID; typing needs Face ID again and runs over its own SSH
   connection with the typing key, which carries kage1 attach for the session
   on screen, photo uploads and, in slices 5 and 6, actions such as Close Tab.
   There is one such connection at a time, to the Mac an action needs, else to
   the Mac of the session on screen. Typing locks after 5 idle minutes or when
   the app leaves the screen, and locking closes that connection. What a tab
   shows always comes from the view connection's watch; the attach carries only
   input and the screen's size. Every step below is one main-actor step in
   AppLockFeature or TypingLockFeature; Face ID answers, connection events and
   photo paths arrive later as separate actions, tagged with what started them.
   An inactive scene (Face ID's own prompt, the app switcher) is still "active"
   here: it changes nothing but the cover over the content. Something else the
   app shows over a session (a sheet, an alert, the photo picker) covers it:
   keys are not meant for the session then. The view looks whether it is
   covered at every input, before it hands that on, so one variable does.
   An action can name what it is for: Merge names a pull request's number. The
   Mac's snapshots keep arriving while it waits, so it can be outdated at any
   step; ProjectsFeature tells TypingLockFeature that with its surroundings. *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxAsks, MaxAttempts, MaxLinks, MaxAttaches, MaxKeys, Sessions, Macs, MacOf

VARIABLES
  scene,      \* "active" | "background"
  app,        \* "locked" | "asking" | "open"; Face ID needed to show anything
  appAsk,     \* current attempt to open the app; its Face ID answers carry theirs
  appPrompt,  \* attempt of the app's Face ID prompt on screen, 0 for none
  appAnswers, \* answers to it not yet handled: <<attempt, success>>
  appGranted, \* attempts whose Face ID prompt succeeded
  typing,     \* "locked" | "asking" | "unlocked"
  attempt,    \* current unlock attempt; Face ID answers carry theirs
  prompt,     \* attempt of the typing Face ID prompt on screen, 0 for none
  answers,    \* Face ID answers not yet handled: <<attempt, success>>
  granted,    \* attempts whose Face ID prompt succeeded
  onScreen,   \* session whose terminal is shown, 0 for the list or a chat
  stopped,    \* Macs that refused this device, changed their identity, were forgotten or whose view key failed
  wire,       \* the typing connection and what it carries, see NoWire
  opened,     \* attaches the Mac opened; their events can be handled late
  covered,    \* something is presented over the session
  picking,    \* session the open photo picker was opened for, 0 for none
  waits,      \* session a key still to be written was pressed for, 0 for none, Elsewhere for a cover
  photos,     \* photos uploading or answered, not yet pasted: <<attach no, session chosen for>>
  inputs,     \* inputs made so far (bound)
  harm,       \* input written while locked, unseen, covered, or to a session other than its own
  live        \* the screen shown is the session's current one (formal/ios-connection draws it)

appVars == <<app, appAsk, appPrompt, appAnswers, appGranted>>
askVars == <<attempt, prompt, answers, granted>>
over == <<covered, picking, waits>>
vars == <<scene, appVars, typing, askVars, onScreen, stopped, wire, opened, over, photos, inputs, harm, live>>

None == [state |-> "none", no |-> 0, to |-> 0]
NoAction == [for |-> 0, mac |-> 0, outdated |-> FALSE]
Elsewhere == 99

\* alive: connections that exist or are being made, also those told to close.
\* waiting: an action that waits for Face ID or for its connection. running: the Mac an action runs on.
\* outdated: the app's snapshot shows another pull request than the one it names.
\* ran: actions sent to a Mac: <<attempt they waited for, typing state, attempt then, outdated>>.
NoWire == [link |-> None, links |-> 0, alive |-> {}, attach |-> None, attaches |-> 0,
           waiting |-> NoAction, running |-> 0, ran |-> {}]

Init ==
  /\ scene = "active" /\ app = "locked" /\ appAsk = 0 /\ appPrompt = 0 /\ appAnswers = {} /\ appGranted = {}
  /\ typing = "locked" /\ attempt = 0 /\ prompt = 0 /\ answers = {} /\ granted = {}
  /\ onScreen = 0 /\ stopped = {} /\ wire = NoWire /\ opened = {} /\ photos = {}
  /\ covered = FALSE /\ picking = 0 /\ waits = 0
  /\ inputs = 0 /\ harm = FALSE /\ live = FALSE

Closed(w) == [w EXCEPT !.link = None, !.attach = None, !.waiting = NoAction, !.running = 0]

Lock == typing' = "locked" /\ prompt' = 0 /\ wire' = Closed(wire)

\* Cuts off the actions on their way, and the connection with them.
CutOff(w) == [w EXCEPT !.link = None, !.running = 0]

\* TypingLockFeature.settle: what the connection should be for, after every step while unlocked.
Wanted(w, shown) ==
  CASE w.running # 0 -> w.running
    [] w.running = 0 /\ w.waiting # NoAction -> w.waiting.mac
    [] w.running = 0 /\ w.waiting = NoAction /\ shown # 0 -> MacOf[shown]
    [] OTHER -> w.link.to

Moved(w, shown) ==
  IF w.link.state # "none" /\ w.link.to # Wanted(w, shown) THEN [w EXCEPT !.link = None, !.attach = None] ELSE w

Dialled(w, shown) ==
  IF w.link.state = "none" /\ w.alive = {} /\ Wanted(w, shown) # 0
  THEN [w EXCEPT !.link = [state |-> "opening", no |-> w.links + 1, to |-> Wanted(w, shown)],
                 !.links = w.links + 1, !.alive = w.alive \cup {w.links + 1}]
  ELSE w

Started(w) ==
  IF w.link.state = "open" /\ w.waiting # NoAction
  THEN [w EXCEPT !.waiting = NoAction, !.running = w.waiting.mac,
                 !.ran = w.ran \cup {<<w.waiting.for, typing', attempt', w.waiting.outdated>>}]
  ELSE w

Attached(w, shown) ==
  LET to == IF w.link.state = "open" /\ shown # 0 /\ MacOf[shown] = w.link.to THEN shown ELSE 0
      left == IF w.attach.state # "none" /\ w.attach.to # to THEN [w EXCEPT !.attach = None] ELSE w
  IN IF left.attach.state = "none" /\ to # 0
     THEN [left EXCEPT !.attach = [state |-> "opening", no |-> w.attaches + 1, to |-> to],
                       !.attaches = w.attaches + 1]
     ELSE left

\* An outdated action is answered with the reason and never dialled for.
Refused(w) == IF w.waiting.outdated THEN [w EXCEPT !.waiting = NoAction] ELSE w

Settle(w, shown) ==
  /\ wire' = Attached(Started(Dialled(Moved(Refused(w), shown), shown)), shown)
  /\ wire'.links <= MaxLinks /\ wire'.attaches <= MaxAttaches

AskToOpen ==
  /\ app = "locked" /\ scene = "active" /\ appAsk < MaxAsks
  /\ app' = "asking" /\ appAsk' = appAsk + 1 /\ appPrompt' = appAsk + 1
  /\ UNCHANGED <<over, scene, appAnswers, appGranted, typing, askVars, onScreen, stopped, wire, opened,
                 photos, inputs, harm, live>>

AppFaceIDAnswers(ok) ==
  /\ appPrompt # 0 /\ appPrompt' = 0
  /\ appAnswers' = appAnswers \cup {<<appPrompt, ok>>}
  /\ appGranted' = IF ok THEN appGranted \cup {appPrompt} ELSE appGranted
  /\ UNCHANGED <<over, scene, app, appAsk, typing, askVars, onScreen, stopped, wire, opened,
                 photos, inputs, harm, live>>

HandleAppAnswer(a, ok) ==
  /\ <<a, ok>> \in appAnswers /\ appAnswers' = appAnswers \ {<<a, ok>>}
  /\ app' = IF a = appAsk /\ app = "asking" THEN (IF ok THEN "open" ELSE "locked") ELSE app
  /\ UNCHANGED <<over, scene, appAsk, appPrompt, appGranted, typing, askVars, onScreen, stopped, wire, opened, photos,
                 inputs, harm, live>>

\* m: 0 to type into the session on screen, else the Mac Close Tab, Merge and the like run on. An action whose
\* session ended can still be waiting for its answer; its connection is used again when Face ID succeeds.
AskToType(m) ==
  /\ app = "open" /\ typing = "locked" /\ attempt < MaxAttempts
  /\ IF m = 0 THEN onScreen # 0 ELSE m \notin stopped /\ wire.running \in {0, m}
  /\ typing' = "asking" /\ attempt' = attempt + 1 /\ prompt' = attempt + 1
  /\ \E isOutdated \in (IF m = 0 THEN {FALSE} ELSE BOOLEAN) :
       wire' = IF m = 0 THEN wire ELSE [wire EXCEPT !.waiting = [for |-> attempt + 1, mac |-> m, outdated |-> isOutdated]]
  /\ UNCHANGED <<over, scene, appVars, answers, granted, onScreen, stopped, opened, photos, inputs, harm, live>>

\* Refused while another action waits, or runs on another Mac.
ActWhileUnlocked(m) ==
  /\ typing = "unlocked" /\ m \notin stopped /\ inputs < MaxKeys
  /\ wire.waiting = NoAction /\ wire.running \in {0, m}
  /\ inputs' = inputs + 1
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, opened, photos, harm, live>>
  /\ \E isOutdated \in BOOLEAN :
       Settle([wire EXCEPT !.waiting = [for |-> attempt, mac |-> m, outdated |-> isOutdated]], onScreen)

\* A snapshot replaces, merges or closes the pull request the waiting action names, or brings it back.
PullRequestChanges ==
  /\ wire.waiting # NoAction
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, opened, photos, inputs, harm, live>>
  /\ LET changed == [wire EXCEPT !.waiting.outdated = ~wire.waiting.outdated]
     IN IF typing = "unlocked" THEN Settle(changed, onScreen) ELSE wire' = changed

ActionAnswered ==
  /\ wire.running # 0
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, opened, photos, inputs, harm, live>>
  /\ IF typing = "unlocked" THEN Settle([wire EXCEPT !.running = 0], onScreen) ELSE wire' = CutOff(wire)

FaceIDAnswers(ok) ==
  /\ prompt # 0 /\ prompt' = 0
  /\ answers' = answers \cup {<<prompt, ok>>}
  /\ granted' = IF ok THEN granted \cup {prompt} ELSE granted
  /\ UNCHANGED <<over, scene, appVars, typing, attempt, onScreen, stopped, wire, opened, photos, inputs, harm, live>>

HandleAnswer(a, ok) ==
  /\ <<a, ok>> \in answers /\ answers' = answers \ {<<a, ok>>}
  /\ UNCHANGED <<over, scene, appVars, attempt, prompt, granted, onScreen, stopped, opened, photos, inputs, harm, live>>
  /\ IF a = attempt /\ typing = "asking"
     THEN IF ok
          THEN typing' = "unlocked" /\ Settle(wire, onScreen)
          ELSE typing' = "locked" /\ wire' = Closed(wire)
     ELSE UNCHANGED <<typing, wire>>

\* The user opens another session, goes back to the list, or switches the tab shown between its terminal and its
\* chat, or that tab gets another session.
Show(s) ==
  /\ app = "open" /\ s # onScreen /\ (s # 0 => MacOf[s] \notin stopped)
  /\ onScreen' = s /\ live' = FALSE
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, stopped, opened, photos, inputs, harm>>
  /\ IF typing = "unlocked" THEN Settle(wire, s) ELSE UNCHANGED wire

\* Also handled for a connection that was told to close meanwhile.
HandleLinkOpened(n) ==
  /\ n \in wire.alive
  /\ wire.link.state = "opening" /\ wire.link.no = n
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, opened, photos, inputs, harm, live>>
  /\ Settle([wire EXCEPT !.link.state = "open"], onScreen)

\* The connection couldn't be made or is gone; the one in use locks typing, one kept for an action only ends that.
HandleLinkGone(n) ==
  /\ n \in wire.alive
  /\ UNCHANGED <<over, scene, appVars, attempt, answers, granted, onScreen, stopped, opened,
                 photos, inputs, harm, live>>
  /\ LET left == [wire EXCEPT !.alive = wire.alive \ {n}]
     IN CASE wire.link.no = n /\ typing = "unlocked" -> typing' = "locked" /\ prompt' = 0 /\ wire' = Closed(left)
          [] wire.link.no = n /\ typing # "unlocked" -> UNCHANGED <<typing, prompt>> /\ wire' = CutOff(left)
          [] wire.link.no # n /\ typing = "unlocked" -> UNCHANGED <<typing, prompt>> /\ Settle(left, onScreen)
          [] OTHER -> UNCHANGED <<typing, prompt>> /\ wire' = left

AttachOpens ==
  /\ wire.attach.state = "opening"
  /\ opened' = opened \cup {wire.attach.no}
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, wire, photos, inputs, harm, live>>

HandleOpened(n) ==
  /\ n \in opened
  /\ wire' = IF wire.attach.state = "opening" /\ wire.attach.no = n THEN [wire EXCEPT !.attach.state = "open"] ELSE wire
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, opened, photos, inputs, harm, live>>

\* Input meant for session s does harm when written while locked, on another session, or
\* while the screen isn't live: the user answers a question that may be gone.
Stray(s) == ~live \/ typing # "unlocked" \/ scene # "active" \/ app # "open" \/ wire.attach.to # s \/ onScreen # s

\* The compose bar, a quick key or a hardware key: written only to an open
\* attach, otherwise dropped, never kept for later. Not while covered: the user answers what is on top.
Key ==
  /\ inputs < MaxKeys /\ onScreen # 0
  /\ inputs' = inputs + 1
  /\ IF wire.attach.state = "open" /\ live /\ ~covered
     THEN harm' = (harm \/ covered \/ Stray(onScreen))
     ELSE UNCHANGED harm
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, wire, opened, photos, live>>

\* Return after a character the text system hasn't written yet waits for that, at most 100 ms. A held key repeats until
\* it is let go of, also when what it was pressed in has gone away.
KeyWaits ==
  /\ inputs < MaxKeys /\ waits = 0 /\ wire.attach.state = "open" /\ live
  /\ inputs' = inputs + 1 /\ waits' = IF covered THEN Elsewhere ELSE onScreen
  /\ UNCHANGED <<covered, picking, scene, appVars, typing, askVars, onScreen, stopped, wire, opened,
                 photos, harm, live>>

WaitingKeyIsWritten ==
  /\ waits # 0
  /\ IF wire.attach.state = "open" /\ live /\ ~covered /\ waits = onScreen
     THEN harm' = (harm \/ Stray(waits)) /\ waits' \in {0, waits}
     ELSE waits' = 0 /\ UNCHANGED harm
  /\ UNCHANGED <<covered, picking, scene, appVars, typing, askVars, onScreen, stopped, wire, opened,
                 photos, inputs, live>>

\* A sheet, an alert or anything else goes over the session, or goes away; the session under it can be replaced.
Cover ==
  /\ app = "open" /\ onScreen # 0 /\ ~covered /\ covered' = TRUE /\ waits' = 0
  /\ UNCHANGED <<scene, appVars, typing, askVars, onScreen, stopped, wire, opened, picking, photos, inputs, harm, live>>

Uncover ==
  /\ covered /\ covered' = FALSE /\ picking' = 0 /\ UNCHANGED waits
  /\ UNCHANGED <<scene, appVars, typing, askVars, onScreen, stopped, wire, opened, photos, inputs, harm, live>>

PickPhoto ==
  /\ wire.attach.state = "open" /\ ~covered /\ covered' = TRUE /\ picking' = onScreen /\ waits' = 0
  /\ UNCHANGED <<scene, appVars, typing, askVars, onScreen, stopped, wire, opened, photos, inputs, harm, live>>

\* Chosen in the picker, while it is still there; dropped when the tab got another session meanwhile.
SendPhoto ==
  /\ inputs < MaxKeys /\ wire.attach.state = "open" /\ picking # 0
  /\ inputs' = inputs + 1
  /\ photos' = IF picking = onScreen THEN photos \cup {<<wire.attach.no, picking>>} ELSE photos
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, wire, opened, harm, live>>

\* The Mac answers with the photo's path: pasted only into the same attach, also while covered, as it was chosen
\* for this session and is no key.
PhotoAnswered(p) ==
  /\ p \in photos
  /\ photos' = photos \ {p}
  /\ IF wire.attach.state = "open" /\ wire.attach.no = p[1] /\ live
     THEN harm' = (harm \/ Stray(p[2]))
     ELSE UNCHANGED harm
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, wire, opened, inputs, live>>

\* The attached session ends (an action can do that: Close Tab), or the Mac refuses the attach. Typing locks, and
\* the connection is kept until the actions sent over it are answered.
AttachEnds ==
  /\ typing = "unlocked" /\ wire.attach.state # "none"
  /\ typing' = "locked" /\ prompt' = 0
  /\ wire' = IF wire.running # 0 THEN [wire EXCEPT !.attach = None] ELSE Closed(wire)
  /\ UNCHANGED <<over, scene, appVars, attempt, answers, granted, onScreen, stopped, opened,
                 photos, inputs, harm, live>>

\* 5 minutes without input, or the Lock button.
LocksByItself ==
  /\ (typing # "locked" \/ wire.link.state # "none") /\ Lock
  /\ UNCHANGED <<over, scene, appVars, attempt, answers, granted, onScreen, stopped, opened,
                 photos, inputs, harm, live>>

\* The same 5 minutes are over while Face ID is asked again: the new question stays.
IdleWhileAsking ==
  /\ typing = "asking" /\ wire.link.state # "none" /\ wire' = CutOff(wire)
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, opened, photos, inputs, harm, live>>

\* The view connection to a Mac stops for good, or the Mac is forgotten: typing that has to do with it locks.
MacStops(m) ==
  /\ m \notin stopped /\ stopped' = stopped \cup {m}
  /\ LET isShown == onScreen # 0 /\ MacOf[onScreen] = m
     IN /\ onScreen' = IF isShown THEN 0 ELSE onScreen
        /\ live' = (live /\ ~isShown)
        /\ IF wire.link.to = m \/ (typing # "locked" /\ (isShown \/ wire.waiting.mac = m)) THEN Lock
           ELSE UNCHANGED <<typing, prompt, wire>>
  /\ UNCHANGED <<over, scene, appVars, attempt, answers, granted, opened, photos, inputs, harm>>

\* A Mac that stopped because its view key failed is tried again with the next Face ID (formal/ios-connection).
LeaveScreen ==
  /\ scene = "active" /\ scene' = "background" /\ app' = "locked" /\ appPrompt' = 0
  /\ Lock /\ live' = FALSE
  /\ \E kept \in SUBSET stopped : stopped' = kept
  /\ UNCHANGED <<over, appAsk, appAnswers, appGranted, attempt, answers, granted, onScreen, opened,
                 photos, inputs, harm>>

ComeBack ==
  /\ scene = "background" /\ scene' = "active"
  /\ UNCHANGED <<over, appVars, typing, askVars, onScreen, stopped, wire, opened, photos, inputs, harm, live>>

\* The watch shows its first screen, or ends or loses its connection; typing has its own.
ScreenIsLive ==
  /\ app = "open" /\ onScreen # 0 /\ ~live /\ live' = TRUE
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, wire, opened, photos, inputs, harm>>

ScreenStops ==
  /\ live /\ live' = FALSE
  /\ UNCHANGED <<over, scene, appVars, typing, askVars, onScreen, stopped, wire, opened, photos, inputs, harm>>

Next ==
  \/ AskToOpen \/ \E ok \in BOOLEAN : AppFaceIDAnswers(ok)
  \/ \E a \in 1..MaxAsks, ok \in BOOLEAN : HandleAppAnswer(a, ok)
  \/ \E m \in Macs \cup {0} : AskToType(m)
  \/ \E m \in Macs : ActWhileUnlocked(m)
  \/ ActionAnswered \/ PullRequestChanges
  \/ \E ok \in BOOLEAN : FaceIDAnswers(ok)
  \/ \E a \in 1..MaxAttempts, ok \in BOOLEAN : HandleAnswer(a, ok)
  \/ \E s \in Sessions \cup {0} : Show(s)
  \/ \E n \in 1..MaxLinks : HandleLinkOpened(n) \/ HandleLinkGone(n)
  \/ AttachOpens \/ \E n \in 1..MaxAttaches : HandleOpened(n)
  \/ Cover \/ Uncover \/ PickPhoto
  \/ Key \/ KeyWaits \/ WaitingKeyIsWritten \/ SendPhoto \/ \E p \in photos : PhotoAnswered(p)
  \/ ScreenIsLive \/ ScreenStops \/ \E m \in Macs : MacStops(m)
  \/ AttachEnds \/ LocksByItself \/ IdleWhileAsking \/ LeaveScreen \/ ComeBack

Spec == Init /\ [][Next]_vars

\* Harm: input reaches an agent while typing looks locked, the screen is an old one or something is presented over
\* it, or reaches a session other than the one on screen when it was made or chosen ("1" approves something).
NoStrayInput == ~harm

\* Harm: a key pressed before something covered the session answers what the agent asks once that is gone.
NoKeyWaitsUnderACover == covered => waits \in {0, Elsewhere}

\* Harm: the Mac keeps a typing connection the phone shows as locked. One is kept only for actions on their way.
LockedMeansNoConnection ==
  typing # "unlocked" => (wire.attach.state = "none" /\ (wire.link.state = "none" \/ wire.running # 0))

\* Harm: leaving the app leaves a typing connection behind.
LeftMeansNoConnection == (scene # "active" \/ app # "open") => wire.link.state = "none"

\* Harm: typing connections pile up on the Macs, or one lives on that nothing closes.
OneConnectionAtATime ==
  /\ Cardinality(wire.alive) <= 1
  /\ wire.link.state # "none" => wire.alive = {wire.link.no}

\* Harm: typing goes to a session the user isn't looking at, or through another Mac's connection.
AttachedToWhatIsShown ==
  wire.attach.state # "none" =>
    (wire.attach.to = onScreen /\ wire.link.state = "open" /\ wire.link.to = MacOf[onScreen])

\* Harm: input is written to a session the Mac has not opened yet and gets lost.
OpenMeansOpened == wire.attach.state = "open" => wire.attach.no \in opened

\* Harm: a late Face ID answer opens the app behind the user's back, or unlocks typing behind a locked app.
AppOpenOnlyOnScreen == app = "open" => (scene = "active" /\ appAsk \in appGranted)
UnlockedOnlyOnScreen == typing = "unlocked" => (scene = "active" /\ app = "open")

\* Harm: Face ID given for an earlier attempt unlocks a later one nobody approved.
UnlockedOnlyByThisFaceID == typing = "unlocked" => attempt \in granted

\* Harm: two Face ID prompts at once, and the user answers one they didn't ask for.
OnePromptAtATime == appPrompt = 0 \/ prompt = 0

\* Harm: a Mac that refused this device or changed its identity is asked again by typing.
StoppedMacsAreLeftAlone == wire.link.state # "none" => wire.link.to \notin stopped

\* Harm: a Close or Merge the user gave up on runs after a later unlock, or on another Mac.
ActionsRunOnlyOnTheirOwnFaceID ==
  \A r \in wire.ran : r[1] = r[3] /\ r[2] = "unlocked" /\ r[1] \in granted
\* Harm: another pull request than the one in the question is merged or closed.
NothingOutdatedRuns == \A r \in wire.ran : ~r[4]
WaitingOnlyForItsOwnTurn ==
  wire.waiting # NoAction =>
    /\ wire.waiting.for = attempt /\ typing # "locked"
    /\ ~(typing = "unlocked" /\ (wire.link.state = "open" \/ wire.waiting.outdated))
RunningOnItsOwnMac == wire.running # 0 => (wire.link.state = "open" /\ wire.link.to = wire.running)

Safety ==
  /\ NoStrayInput /\ NoKeyWaitsUnderACover /\ LockedMeansNoConnection /\ LeftMeansNoConnection /\ OneConnectionAtATime
  /\ AttachedToWhatIsShown /\ OpenMeansOpened
  /\ AppOpenOnlyOnScreen /\ UnlockedOnlyOnScreen /\ UnlockedOnlyByThisFaceID /\ OnePromptAtATime
  /\ StoppedMacsAreLeftAlone /\ ActionsRunOnlyOnTheirOwnFaceID /\ NothingOutdatedRuns
  /\ WaitingOnlyForItsOwnTurn /\ RunningOnItsOwnMac

\* Harm: a Close Tab that worked is reported as one nobody knows the end of, because its session ended first.
SentActionsOutliveTheirSession == [][AttachEnds => wire'.running = wire.running]_vars

TwoMacs == <<1, 1, 2>>
=============================================================================
