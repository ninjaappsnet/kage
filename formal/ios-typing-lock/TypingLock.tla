--------------------------- MODULE TypingLock ---------------------------
(* Typing from the iOS app (docs/plans/kage-ios.md, "Native chat", step 2). The
   app opens only after Face ID, and that Face ID unlocks typing too, in the
   same step. Typing runs over its own SSH connection with the typing key,
   which carries kage1 type for the session on screen, photo uploads and
   actions such as Close Tab or Fit to This Screen. There is one such
   connection at a time, to the Mac an action needs, else to the Mac of the
   session on screen; it is made as soon as one of them is there. It carries
   only input: what a tab shows comes from the view connection's watch, and
   nothing but the action Fit to This Screen resizes a session.
   Typing locks 5 minutes after the last use, when the user taps Lock Typing,
   and when the typing key can't sign with the Face ID it has. The next key, tap
   or action then asks Face ID for typing alone. Leaving the app locks both. A typing connection that fails or
   ends, and a session that ends, lock nothing: typing rests on that Mac until
   the user does something.
   Every step below is one main-actor step in AppLockFeature or
   TypingLockFeature; Face ID answers, connection events and photo paths arrive
   later as separate actions, tagged with what started them.
   An inactive scene (Face ID's own prompt, the app switcher) is still "active"
   here: it changes nothing but the cover over the content. Something else the
   app shows over a session (a sheet, an alert, the photo picker) covers it:
   keys are not meant for the session then. The view looks whether it is
   covered at every input, before it hands that on, so one variable does.
   An action can name what it is for: Merge names a pull request's number, Fit
   to This Screen a session. The Mac's snapshots keep arriving while it waits,
   so it can be outdated at any step; ProjectsFeature tells TypingLockFeature
   that with its surroundings. *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxAsks, MaxAttempts, MaxLinks, MaxAttaches, Sessions, Macs, MacOf,
  Follows,    \* whether the model follows each action and each batch of photos until it is handed to the connection
  MaxEffects, \* how many of them it follows
  Design,     \* "cancel": a step that cuts one off only cancels it. "permit": it withdraws its permit
  Ways,       \* which cancels come to nothing: "actionBegun", "actionAsked", "photosBegun"
  Guards      \* the parts of the permit's design; guards.sh leaves out one at a time

VARIABLES
  scene,      \* "active" | "background"
  app,        \* "locked" | "asking" | "open"; Face ID needed to show anything
  appAsk,     \* current attempt to open the app; its Face ID answers carry theirs
  appPrompt,  \* attempt of the app's Face ID prompt on screen, 0 for none
  appAnswers, \* answers to it not yet handled: <<attempt, success>>
  appGranted, \* attempts whose Face ID prompt succeeded
  typing,     \* "locked" | "asking" | "unlocked"
  pass,       \* the Face ID typing signs with, or asks for: the app's or its own, see NoPass
  overdue,    \* 5 minutes have passed since the last use, and typing hasn't noticed yet
  prompt,     \* attempt of the typing Face ID prompt on screen, 0 for none
  waits,      \* session a key still to be written was pressed for, 0 for none, Elsewhere for a cover or an earlier turn
  attempt,    \* current attempt to unlock typing alone; Face ID answers carry theirs
  answers,    \* Face ID answers not yet handled: <<attempt, success>>
  granted,    \* attempts whose Face ID prompt succeeded
  onScreen,   \* session whose terminal is shown, 0 for the list or a chat
  stopped,    \* Macs that refused this device, changed their identity, were forgotten or whose view key failed
  wire,       \* the typing connection and what it carries, see NoWire
  opened,     \* attaches the Mac opened; their events can be handled late
  covered,    \* something is presented over the session
  picking,    \* session the open photo picker was opened for, 0 for none
  photos,     \* photos uploading or answered, not yet pasted: <<attach no, session chosen for>>
  harm,       \* input written while locked, overdue, unseen, covered, or to a session other than its own
  live        \* the screen shown is the session's current one (formal/ios-connection draws it)

appVars == <<app, appAsk, appPrompt, appAnswers, appGranted>>
turn == <<typing, pass, overdue, prompt, waits>>
askVars == <<attempt, answers, granted>>
over == <<covered, picking>>
vars == <<scene, appVars, turn, askVars, onScreen, stopped, wire, opened, over, photos, harm, live>>

Elsewhere == 99
None == [state |-> "none", no |-> 0, to |-> 0]

\* by: "app" for the Face ID that opened the app, "own" for one asked for typing. no: its attempt.
\* in: the attempt that had opened the app by then.
NoPass == [by |-> "none", no |-> 0, in |-> 0]
AppPass(a) == [by |-> "app", no |-> a, in |-> a]

\* for: the pass it was asked under. fits: the session to fit to this screen, 0 for another action.
\* outdated: the app's snapshot shows another pull request than the one it names.
\* asked: it has already waited for a Face ID of its own.
\* later: the first message of a new conversation, which the app sends by itself once Claude is ready.
NoAction == [for |-> NoPass, mac |-> 0, fits |-> 0, outdated |-> FALSE, asked |-> FALSE, later |-> FALSE]
Passes == {AppPass(a) : a \in 1..MaxAsks}
          \cup [by : {"own"}, no : 1..MaxAttempts, in : 1..MaxAsks]

\* alive: connections that exist or are being made, also those told to close.
\* resting: Macs whose typing connection or session ended by itself: only the user makes typing try them again.
\* waiting: an action that waits for Face ID or for its connection. running: the Mac an action runs on.
\* ran: what held when an action was sent to a Mac.
\* effects: the actions and the batches of photos that were started, each on the connection to. "begun": its work hasn't
\* started, and a cancel doesn't find it. "asked": it asked the Mac for a channel, or has more to hand over. "sent": all
\* of it was handed over. cut: a step has cut it off since.
\* begun: how many were started. withdrawn: the permits that count no more. late: what kind was handed over after the
\* step that cut it off.
NoWire == [link |-> None, links |-> 0, alive |-> {}, attach |-> None, attaches |-> 0, resting |-> {},
           waiting |-> NoAction, running |-> 0, ran |-> {},
           effects |-> {}, begun |-> 0, withdrawn |-> {}, late |-> {}]

Init ==
  /\ scene = "active" /\ app = "locked" /\ appAsk = 0 /\ appPrompt = 0 /\ appAnswers = {} /\ appGranted = {}
  /\ typing = "locked" /\ pass = NoPass /\ overdue = FALSE /\ prompt = 0 /\ waits = 0
  /\ attempt = 0 /\ answers = {} /\ granted = {}
  /\ onScreen = 0 /\ stopped = {} /\ wire = NoWire /\ opened = {} /\ photos = {}
  /\ covered = FALSE /\ picking = 0
  /\ harm = FALSE /\ live = FALSE

Has(guard) == guard \in Guards

\* An action has a permit of its own. Photos have that of their attach, because one step leaves them all.
Permit(kind, no, attachNo) ==
  IF ~Has("ownPermit") THEN <<kind, 0>> ELSE IF kind = "action" THEN <<kind, no>> ELSE <<kind, attachNo>>

Begun(w, kind) ==
  LET no == w.begun + 1
      permit == Permit(kind, no, w.attach.no)
  IN IF ~Follows THEN w
     ELSE [w EXCEPT !.begun = no,
                    !.withdrawn = IF Has("ownPermit") THEN w.withdrawn ELSE w.withdrawn \ {permit},
                    !.effects = w.effects \cup {[no |-> no, kind |-> kind, at |-> "begun", permit |-> permit,
                                                to |-> w.link.no, cut |-> FALSE]}]

\* A cancel misses work that hasn't begun, because it isn't registered yet. One that is found while the channel opens
\* comes too late: the command goes out as soon as the channel is open. Photos wait for the Mac's yes to their command.
Escapes(e) ==
  \/ e.kind = "action" /\ e.at = "begun" /\ "actionBegun" \in Ways
  \/ e.kind = "action" /\ e.at = "asked" /\ "actionAsked" \in Ways
  \/ e.kind = "photos" /\ e.at = "begun" /\ "photosBegun" \in Ways

IsWithdrawn(e) == IF e.kind = "action" THEN Has("withdraws") ELSE Has("photosToo")

\* With the permit, work that was cut off goes on as if no cancel had found it: only the permit stops it.
Cut(w, kind) ==
  LET mine == {e \in w.effects : e.kind = kind /\ ~e.cut /\ e.at # "sent"}
      goesOn == IF Design = "cancel" THEN {e \in mine : Escapes(e)} ELSE mine
      others == {e \in w.effects : e.kind # kind \/ e.cut}
      ended == IF Design = "cancel" THEN {} ELSE {e \in mine : IsWithdrawn(e)}
  IN [w EXCEPT !.effects = others \cup {[e EXCEPT !.cut = TRUE] : e \in goesOn},
               !.withdrawn = w.withdrawn \cup {e.permit : e \in ended}]

\* TypingLockFeature.cutOff and leaveAttach.
CutOff(w) == [Cut(w, "action") EXCEPT !.running = 0]
LeftAttach(w) == [Cut(w, "photos") EXCEPT !.attach = None]

Closed(w) ==
  [CutOff(LeftAttach(w)) EXCEPT !.link = None, !.resting = {}, !.waiting = NoAction]

\* A held key goes on repeating, but for nobody.
DropKeys == waits' = IF waits = 0 THEN 0 ELSE Elsewhere

Lock(w) ==
  /\ typing' = "locked" /\ pass' = NoPass /\ overdue' = FALSE /\ prompt' = 0 /\ DropKeys
  /\ wire' = Closed(w)

\* Typing asks Face ID for a pass of its own, also for the action that waits for it, if there is one.
Ask(w) ==
  LET own == [by |-> "own", no |-> attempt + 1, in |-> appAsk]
  IN /\ attempt < MaxAttempts
     /\ typing' = "asking" /\ pass' = own /\ overdue' = FALSE /\ prompt' = attempt + 1 /\ DropKeys
     /\ attempt' = attempt + 1 /\ UNCHANGED <<answers, granted>>
     /\ wire' = IF w.waiting = NoAction THEN Closed(w)
                ELSE [Closed(w) EXCEPT !.waiting = [w.waiting EXCEPT !.for = own, !.asked = TRUE]]

\* The session typing is for: the one on screen, unless typing rests on its Mac.
Served(w, shown) == IF shown # 0 /\ MacOf[shown] \notin w.resting THEN shown ELSE 0

\* TypingLockFeature.settle: what the connection should be for, after every step while unlocked.
Wanted(w, shown) ==
  CASE w.running # 0 -> w.running
    [] w.running = 0 /\ w.waiting # NoAction -> w.waiting.mac
    [] w.running = 0 /\ w.waiting = NoAction /\ Served(w, shown) # 0 -> MacOf[shown]
    [] OTHER -> w.link.to

Moved(w, shown) ==
  IF w.link.state # "none" /\ w.link.to # Wanted(w, shown) THEN [LeftAttach(w) EXCEPT !.link = None] ELSE w

Dialled(w, shown) ==
  IF w.link.state = "none" /\ w.alive = {} /\ Wanted(w, shown) # 0
  THEN [w EXCEPT !.link = [state |-> "opening", no |-> w.links + 1, to |-> Wanted(w, shown)],
                 !.links = w.links + 1, !.alive = w.alive \cup {w.links + 1}]
  ELSE w

IsOutdated(action, shown) == action.outdated \/ (action.fits # 0 /\ action.fits # shown)

Started(w, shown) ==
  IF w.link.state = "open" /\ w.waiting # NoAction
  THEN [Begun(w, "action") EXCEPT !.waiting = NoAction, !.running = w.waiting.mac,
                 !.ran = w.ran \cup {[inItsTurn |-> typing' = "unlocked" /\ w.waiting.for = pass',
                                      inTime |-> ~overdue', isCurrent |-> ~IsOutdated(w.waiting, shown)]}]
  ELSE w

Attached(w, shown) ==
  LET to == IF w.link.state = "open" /\ Served(w, shown) # 0 /\ MacOf[shown] = w.link.to THEN shown ELSE 0
      left == IF w.attach.state # "none" /\ w.attach.to # to THEN LeftAttach(w) ELSE w
  IN IF left.attach.state = "none" /\ to # 0
     THEN [left EXCEPT !.attach = [state |-> "opening", no |-> w.attaches + 1, to |-> to],
                       !.attaches = w.attaches + 1]
     ELSE left

\* An outdated action is answered with the reason and never dialled for.
Refused(w, shown) == IF IsOutdated(w.waiting, shown) THEN [w EXCEPT !.waiting = NoAction] ELSE w

Connect(w, shown) ==
  /\ wire' = Attached(Started(Dialled(Moved(Refused(w, shown), shown), shown), shown), shown)
  /\ wire'.links <= MaxLinks /\ wire'.attaches <= MaxAttaches /\ wire'.begun <= MaxEffects

\* Every step while unlocked looks at the 5 minutes first.
Settle(w, shown) ==
  IF typing = "unlocked"
  THEN IF overdue THEN Lock(w) ELSE UNCHANGED turn /\ Connect(w, shown)
  ELSE UNCHANGED turn /\ wire' = w

AskToOpen ==
  /\ app = "locked" /\ scene = "active" /\ appAsk < MaxAsks
  /\ app' = "asking" /\ appAsk' = appAsk + 1 /\ appPrompt' = appAsk + 1
  /\ UNCHANGED <<over, scene, appAnswers, appGranted, turn, askVars, onScreen, stopped, wire, opened,
                 photos, harm, live>>

AppFaceIDAnswers(ok) ==
  /\ appPrompt # 0 /\ appPrompt' = 0
  /\ appAnswers' = appAnswers \cup {<<appPrompt, ok>>}
  /\ appGranted' = IF ok THEN appGranted \cup {appPrompt} ELSE appGranted
  /\ UNCHANGED <<over, scene, app, appAsk, turn, askVars, onScreen, stopped, wire, opened,
                 photos, harm, live>>

\* The one step in which the app's Face ID unlocks typing: that the app is open later on does not.
HandleAppAnswer(a, ok) ==
  /\ <<a, ok>> \in appAnswers /\ appAnswers' = appAnswers \ {<<a, ok>>}
  /\ UNCHANGED <<over, scene, appAsk, appPrompt, appGranted, askVars, onScreen, stopped, opened, photos,
                 harm, live>>
  /\ IF a = appAsk /\ app = "asking"
     THEN IF ok
          THEN /\ app' = "open"
               /\ typing' = "unlocked" /\ pass' = AppPass(a) /\ UNCHANGED <<overdue, prompt, waits>>
               /\ Connect(wire, onScreen)
          ELSE app' = "locked" /\ UNCHANGED <<turn, wire>>
     ELSE UNCHANGED <<app, turn, wire>>

\* The user does something with the session on screen: typing tries its Mac again, or asks for the Face ID it needs.
\* A key that does this is dropped.
Use ==
  CASE typing = "asking" -> UNCHANGED <<turn, askVars, wire>>
    [] typing = "locked" \/ overdue -> Ask(Closed(wire))
    [] OTHER -> /\ UNCHANGED askVars
                /\ Settle([wire EXCEPT !.resting = wire.resting \ {MacOf[onScreen]}], onScreen)

MayUse == app = "open" /\ onScreen # 0 /\ ~covered

\* The keyboard button, or Try Again.
TapToType ==
  /\ MayUse /\ (typing = "locked" \/ overdue \/ MacOf[onScreen] \in wire.resting) /\ Use
  /\ UNCHANGED <<over, scene, appVars, onScreen, stopped, opened, photos, harm, live>>

\* Close Tab, Merge and the like on Mac m, or Fit to This Screen for session s. Refused while another action waits,
\* or runs on another Mac.
Act(m, s) ==
  /\ app = "open" /\ typing # "asking" /\ m \notin stopped
  /\ s # 0 => (s = onScreen /\ MacOf[s] = m)
  /\ UNCHANGED <<over, scene, appVars, onScreen, stopped, opened, photos, harm, live>>
  /\ \E isOutdated \in (IF s = 0 THEN BOOLEAN ELSE {FALSE}) :
       LET action == [for |-> pass, mac |-> m, fits |-> s, outdated |-> isOutdated, asked |-> FALSE,
                      later |-> FALSE]
       IN IF typing = "locked" \/ overdue
          THEN Ask([Closed(wire) EXCEPT !.waiting = action])
          ELSE /\ wire.waiting = NoAction /\ wire.running \in {0, m}
               /\ UNCHANGED askVars
               /\ Settle([wire EXCEPT !.waiting = action, !.resting = wire.resting \ {m}], onScreen)

\* The first message of a conversation started here, once its Claude is ready: the user tapped Send a while ago, under
\* the pass "stamp". It goes only while typing never locked since and doesn't rest on that Mac; otherwise it is answered
\* at once and changes nothing. It is no use, and asks for nothing.
SendLater(m, stamp) ==
  /\ app = "open" /\ m \notin stopped /\ typing = "unlocked"
  /\ UNCHANGED <<over, scene, appVars, askVars, onScreen, stopped, opened, photos, harm, live>>
  /\ IF overdue THEN Lock(wire)
     ELSE /\ stamp = pass /\ m \notin wire.resting /\ wire.waiting = NoAction /\ wire.running \in {0, m}
          /\ \E isOutdated \in BOOLEAN :
               Settle([wire EXCEPT !.waiting = [for |-> stamp, mac |-> m, fits |-> 0, outdated |-> isOutdated,
                                                asked |-> FALSE, later |-> TRUE]], onScreen)

\* A snapshot replaces, merges or closes the pull request the waiting action names, or brings it back. For a first
\* message: something covers its chat, or the user leaves it or changes the text.
PullRequestChanges ==
  /\ wire.waiting # NoAction /\ wire.waiting.fits = 0
  /\ UNCHANGED <<over, scene, appVars, askVars, onScreen, stopped, opened, photos, harm, live>>
  /\ Settle([wire EXCEPT !.waiting.outdated = ~wire.waiting.outdated], onScreen)

Uncut == {e \in wire.effects : e.kind = "action" /\ ~e.cut}

\* The Mac's answer, or that the channel was refused.
ActionAnswered ==
  /\ wire.running # 0
  /\ UNCHANGED <<over, scene, appVars, askVars, onScreen, stopped, opened, photos, harm, live>>
  /\ IF ~Follows THEN Settle([wire EXCEPT !.running = 0], onScreen)
     ELSE \E e \in Uncut :
            /\ e.at # "begun"
            /\ Settle([wire EXCEPT !.effects = wire.effects \ {e},
                                   !.running = IF Uncut = {e} THEN 0 ELSE wire.running], onScreen)

\* Where the permit is looked at: right before each handing over. Without looksLast only when the work begins.
LooksAt == IF Has("looksLast") THEN "asked" ELSE "begun"
Allows(e) == Design = "cancel" \/ e.permit \notin wire.withdrawn
OnlyTheWire == UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, opened, photos, harm, live>>

\* The work begins and asks the Mac for a channel. A connection told to close takes that until it is gone.
AsksForAChannel(e) ==
  /\ e.at = "begun" /\ e.to \in wire.alive /\ (LooksAt = "begun" => Allows(e))
  /\ wire' = [wire EXCEPT !.effects = (wire.effects \ {e}) \cup {[e EXCEPT !.at = "asked"]}]
  /\ OnlyTheWire

\* The channel is open and the app hands over the command with its line, or the next photo. There can be more to come.
\* Only an action is followed on, until its answer.
IsHandedOver(e) ==
  /\ e.at = "asked" /\ e.to \in wire.alive /\ (LooksAt = "asked" => Allows(e))
  /\ LET rest == wire.effects \ {e}
         late == IF e.cut THEN wire.late \cup {e.kind} ELSE wire.late
     IN \/ wire' = [wire EXCEPT !.late = late]
        \/ wire' = [wire EXCEPT !.late = late,
                                !.effects = IF e.kind = "action" /\ ~e.cut THEN rest \cup {[e EXCEPT !.at = "sent"]}
                                            ELSE rest]
  /\ OnlyTheWire

\* The look finds the permit withdrawn: nothing is handed over, and the work ends.
IsHeldBack(e) ==
  /\ e.at = LooksAt /\ ~Allows(e)
  /\ wire' = [wire EXCEPT !.effects = wire.effects \ {e}]
  /\ OnlyTheWire

FaceIDAnswers(ok) ==
  /\ prompt # 0 /\ prompt' = 0
  /\ answers' = answers \cup {<<prompt, ok>>}
  /\ granted' = IF ok THEN granted \cup {prompt} ELSE granted
  /\ UNCHANGED <<over, scene, appVars, typing, pass, overdue, waits, attempt, onScreen, stopped, wire, opened,
                 photos, harm, live>>

HandleAnswer(a, ok) ==
  /\ <<a, ok>> \in answers /\ answers' = answers \ {<<a, ok>>}
  /\ UNCHANGED <<over, scene, appVars, attempt, granted, onScreen, stopped, opened, photos, harm, live>>
  /\ IF a = attempt /\ typing = "asking"
     THEN IF ok
          THEN typing' = "unlocked" /\ UNCHANGED <<pass, overdue, prompt, waits>> /\ Connect(wire, onScreen)
          ELSE Lock(wire)
     ELSE UNCHANGED <<turn, wire>>

\* The user opens another session, goes back to the list, or switches the tab shown between its terminal and its
\* chat, or that tab gets another session.
Show(s) ==
  /\ app = "open" /\ s # onScreen /\ (s # 0 => MacOf[s] \notin stopped)
  /\ onScreen' = s /\ live' = FALSE
  /\ UNCHANGED <<over, scene, appVars, askVars, stopped, opened, photos, harm>>
  /\ Settle([wire EXCEPT !.resting = IF s = 0 THEN wire.resting ELSE wire.resting \ {MacOf[s]}], s)

\* Also handled for a connection that was told to close meanwhile.
HandleLinkOpened(n) ==
  /\ n \in wire.alive
  /\ wire.link.state = "opening" /\ wire.link.no = n
  /\ UNCHANGED <<over, scene, appVars, askVars, onScreen, stopped, opened, photos, harm, live>>
  /\ Settle([wire EXCEPT !.link.state = "open"], onScreen)

\* The connection couldn't be made, was refused, or is gone. Its actions are answered with that, and typing rests on
\* its Mac, or goes back to the Mac of the session on screen when it was made for an action on another.
HandleLinkGone(n) ==
  /\ n \in wire.alive
  /\ UNCHANGED <<over, scene, appVars, askVars, onScreen, stopped, opened, photos, harm, live>>
  /\ LET left == [wire EXCEPT !.alive = wire.alive \ {n}, !.effects = {e \in wire.effects : e.to # n}]
     IN Settle(IF wire.link.no = n
               THEN [CutOff(LeftAttach(left)) EXCEPT !.link = None, !.waiting = NoAction,
                                                     !.resting = left.resting \cup {wire.link.to}]
               ELSE left, onScreen)

\* The typing key can't sign with the Face ID typing has: that one is of no more use. An action the user waits for
\* asks for another at once, but only once; without one, or with a first message that goes by itself, typing locks and
\* the next use asks.
HandleSignatureRefused(n) ==
  /\ n \in wire.alive /\ wire.link.state = "opening" /\ wire.link.no = n
  /\ UNCHANGED <<over, scene, appVars, onScreen, stopped, opened, photos, harm, live>>
  /\ LET left == [wire EXCEPT !.alive = wire.alive \ {n}]
     IN IF wire.waiting # NoAction /\ ~wire.waiting.asked /\ ~wire.waiting.later /\ ~overdue
        THEN Ask(left)
        ELSE Lock(left) /\ UNCHANGED askVars

AttachOpens ==
  /\ wire.attach.state = "opening"
  /\ opened' = opened \cup {wire.attach.no}
  /\ UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, wire, photos, harm, live>>

HandleOpened(n) ==
  /\ n \in opened
  /\ wire' = IF wire.attach.state = "opening" /\ wire.attach.no = n THEN [wire EXCEPT !.attach.state = "open"] ELSE wire
  /\ UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, opened, photos, harm, live>>

\* Input meant for session s does harm when written while locked or overdue, on another session, or
\* while the screen isn't live: the user answers a question that may be gone.
Stray(s) ==
  \/ ~live \/ typing # "unlocked" \/ overdue \/ scene # "active" \/ app # "open"
  \/ wire.attach.to # s \/ onScreen # s

IsReady == wire.attach.state = "open" /\ live /\ ~overdue

\* The compose bar, a quick key or a hardware key: written only to an open
\* attach, otherwise dropped, never kept for later. Not while covered: the user answers what is on top.
Key ==
  /\ onScreen # 0
  /\ IF IsReady /\ ~covered
     THEN harm' = (harm \/ covered \/ Stray(onScreen)) /\ UNCHANGED <<turn, askVars, wire>>
     ELSE UNCHANGED harm /\ IF MayUse THEN Use ELSE UNCHANGED <<turn, askVars, wire>>
  /\ UNCHANGED <<over, scene, appVars, onScreen, stopped, opened, photos, live>>

\* Return after a character the text system hasn't written yet waits for that, at most 100 ms. A held key repeats until
\* it is let go of, also when what it was pressed in has gone away.
KeyWaits ==
  /\ waits = 0 /\ wire.attach.state = "open" /\ live
  /\ waits' = IF covered THEN Elsewhere ELSE onScreen
  /\ UNCHANGED <<over, scene, appVars, typing, pass, overdue, prompt, askVars, onScreen, stopped, wire, opened,
                 photos, harm, live>>

\* One that isn't taken repeats no more, so it asks Face ID at most once.
WaitingKeyIsWritten ==
  /\ waits # 0
  /\ IF IsReady /\ ~covered /\ waits = onScreen
     THEN /\ harm' = (harm \/ Stray(waits)) /\ waits' \in {0, waits}
          /\ UNCHANGED <<typing, pass, overdue, prompt, askVars, wire>>
     ELSE /\ UNCHANGED harm
          /\ IF MayUse /\ waits = onScreen /\ overdue
             THEN Use
             ELSE waits' = 0 /\ UNCHANGED <<typing, pass, overdue, prompt, askVars, wire>>
  /\ UNCHANGED <<over, scene, appVars, onScreen, stopped, opened, photos, live>>

\* A sheet, an alert or anything else goes over the session, or goes away; the session under it can be replaced.
Cover ==
  /\ app = "open" /\ onScreen # 0 /\ ~covered /\ covered' = TRUE /\ waits' = 0
  /\ UNCHANGED <<scene, appVars, typing, pass, overdue, prompt, askVars, onScreen, stopped, wire, opened, picking,
                 photos, harm, live>>

Uncover ==
  /\ covered /\ covered' = FALSE /\ picking' = 0
  /\ UNCHANGED <<scene, appVars, turn, askVars, onScreen, stopped, wire, opened, photos, harm, live>>

PickPhoto ==
  /\ wire.attach.state = "open" /\ ~covered /\ covered' = TRUE /\ picking' = onScreen /\ waits' = 0
  /\ UNCHANGED <<scene, appVars, typing, pass, overdue, prompt, askVars, onScreen, stopped, wire, opened, photos,
                 harm, live>>

\* Chosen in the picker, while it is still there; dropped when the tab got another session meanwhile.
SendPhoto ==
  /\ wire.attach.state = "open" /\ ~overdue /\ picking # 0
  /\ photos' = IF picking = onScreen THEN photos \cup {<<wire.attach.no, picking>>} ELSE photos
  /\ wire' = IF picking = onScreen THEN Begun(wire, "photos") ELSE wire
  /\ wire'.begun <= MaxEffects
  /\ UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, opened, harm, live>>

\* The Mac answers with the photo's path: pasted only into the same attach, also while covered, as it was chosen
\* for this session and is no key.
PhotoAnswered(p) ==
  /\ p \in photos
  /\ photos' = photos \ {p}
  /\ IF IsReady /\ wire.attach.no = p[1]
     THEN harm' = (harm \/ Stray(p[2]))
     ELSE UNCHANGED harm
  /\ UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, wire, opened, live>>

\* The attached session ends (an action can do that: Close Tab), or the Mac refuses the attach. The connection stays,
\* with the actions on it, and typing rests on that Mac until the user opens another session or tries again.
AttachEnds ==
  /\ wire.attach.state # "none"
  /\ wire' = [LeftAttach(wire) EXCEPT !.resting = wire.resting \cup {wire.link.to}]
  /\ UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, opened, photos, harm, live>>

FiveMinutesPass ==
  /\ typing = "unlocked" /\ ~overdue /\ overdue' = TRUE
  /\ UNCHANGED <<over, scene, appVars, typing, pass, prompt, waits, askVars, onScreen, stopped, wire, opened,
                 photos, harm, live>>

\* The timer of the 5 minutes fires, or the user touches the screen before it does: that use comes too late to count.
LocksWhenOverdue ==
  /\ overdue /\ Lock(wire)
  /\ UNCHANGED <<over, scene, appVars, askVars, onScreen, stopped, opened, photos, harm, live>>

\* Lock Typing does what the 5 minutes do, whatever is on its way. The button is under the session.
UserLocks ==
  /\ MayUse /\ typing # "locked" /\ Lock(wire)
  /\ UNCHANGED <<over, scene, appVars, askVars, onScreen, stopped, opened, photos, harm, live>>

\* The view connection to a Mac stops for good, or the Mac is forgotten: typing leaves it alone.
MacStops(m) ==
  /\ m \notin stopped /\ stopped' = stopped \cup {m}
  /\ UNCHANGED <<over, scene, appVars, askVars, opened, photos, harm>>
  /\ LET isShown == onScreen # 0 /\ MacOf[onScreen] = m
         unlinked == IF wire.link.to = m THEN [CutOff(LeftAttach(wire)) EXCEPT !.link = None] ELSE wire
         left == IF wire.waiting.mac = m THEN [unlinked EXCEPT !.waiting = NoAction] ELSE unlinked
     IN /\ onScreen' = IF isShown THEN 0 ELSE onScreen
        /\ live' = (live /\ ~isShown)
        /\ IF typing = "asking" /\ (isShown \/ wire.waiting.mac = m) THEN Lock(wire)
           ELSE Settle([left EXCEPT !.resting = wire.resting \ {m}], IF isShown THEN 0 ELSE onScreen)

\* A Mac that stopped because its view key failed is tried again with the next Face ID (formal/ios-connection).
LeaveScreen ==
  /\ scene = "active" /\ scene' = "background" /\ app' = "locked" /\ appPrompt' = 0
  /\ Lock(wire) /\ live' = FALSE
  /\ \E kept \in SUBSET stopped : stopped' = kept
  /\ UNCHANGED <<over, appAsk, appAnswers, appGranted, askVars, onScreen, opened, photos, harm>>

ComeBack ==
  /\ scene = "background" /\ scene' = "active"
  /\ UNCHANGED <<over, appVars, turn, askVars, onScreen, stopped, wire, opened, photos, harm, live>>

\* The watch shows its first screen, or ends or loses its connection; typing has its own.
ScreenIsLive ==
  /\ app = "open" /\ onScreen # 0 /\ ~live /\ live' = TRUE
  /\ UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, wire, opened, photos, harm>>

ScreenStops ==
  /\ live /\ live' = FALSE
  /\ UNCHANGED <<over, scene, appVars, turn, askVars, onScreen, stopped, wire, opened, photos, harm>>

Next ==
  \/ AskToOpen \/ \E ok \in BOOLEAN : AppFaceIDAnswers(ok)
  \/ \E a \in 1..MaxAsks, ok \in BOOLEAN : HandleAppAnswer(a, ok)
  \/ TapToType \/ \E m \in Macs, s \in Sessions \cup {0} : Act(m, s)
  \/ \E m \in Macs, stamp \in Passes : SendLater(m, stamp)
  \/ ActionAnswered \/ PullRequestChanges
  \/ \E e \in wire.effects : AsksForAChannel(e) \/ IsHandedOver(e) \/ IsHeldBack(e)
  \/ \E ok \in BOOLEAN : FaceIDAnswers(ok)
  \/ \E a \in 1..MaxAttempts, ok \in BOOLEAN : HandleAnswer(a, ok)
  \/ \E s \in Sessions \cup {0} : Show(s)
  \/ \E n \in 1..MaxLinks : HandleLinkOpened(n) \/ HandleLinkGone(n) \/ HandleSignatureRefused(n)
  \/ AttachOpens \/ \E n \in 1..MaxAttaches : HandleOpened(n)
  \/ Cover \/ Uncover \/ PickPhoto
  \/ Key \/ KeyWaits \/ WaitingKeyIsWritten \/ SendPhoto \/ \E p \in photos : PhotoAnswered(p)
  \/ ScreenIsLive \/ ScreenStops \/ \E m \in Macs : MacStops(m)
  \/ AttachEnds \/ FiveMinutesPass \/ LocksWhenOverdue \/ UserLocks \/ LeaveScreen \/ ComeBack

Spec == Init /\ [][Next]_vars

\* Harm: input reaches an agent while typing looks locked or after 5 minutes without use, the screen is an old one or
\* something is presented over it, or reaches a session other than the one on screen when it was made or chosen ("1"
\* approves something).
NoStrayInput == ~harm

\* Harm: a key pressed before something covered the session answers what the agent asks once that is gone.
NoKeyWaitsUnderACover == covered => waits \in {0, Elsewhere}

\* Harm: a key pressed before typing locked is written once the next Face ID unlocks it, or asks for that Face ID.
NoKeyOutlivesItsTurn == typing # "unlocked" => waits \in {0, Elsewhere}

\* Harm: the Mac keeps a typing connection the phone shows as locked.
LockedMeansNoConnection ==
  typing # "unlocked" => (wire.attach.state = "none" /\ wire.link.state = "none" /\ wire.running = 0)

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

\* Harm: Face ID given for an earlier opening of the app, or for an earlier attempt, unlocks a later one nobody
\* approved.
UnlockedOnlyByThisFaceID ==
  typing = "unlocked" =>
    /\ pass.in = appAsk
    /\ \/ pass.by = "app" /\ pass.no = appAsk /\ pass.no \in appGranted
       \/ pass.by = "own" /\ pass.no = attempt /\ pass.no \in granted

\* Harm: two Face ID prompts at once, and the user answers one they didn't ask for.
OnePromptAtATime ==
  /\ appPrompt = 0 \/ prompt = 0
  /\ prompt # 0 => (typing = "asking" /\ prompt = attempt)

\* Harm: a Mac that refused this device or changed its identity is asked again by typing.
StoppedMacsAreLeftAlone == wire.link.state # "none" => wire.link.to \notin stopped

\* Harm: a Mac that won't let this device type is dialled over and over, or a session that ended is opened again.
RestingMacsAreLeftAlone ==
  /\ wire.link.state = "opening" => wire.link.to \notin wire.resting
  /\ wire.attach.state # "none" => wire.link.to \notin wire.resting

\* Harm: a Close or Merge the user gave up on runs after a later unlock, after 5 minutes without use, or on another
\* Mac.
ActionsRunOnlyInTheirOwnTurn == \A r \in wire.ran : r.inItsTurn /\ r.inTime
\* Harm: another pull request than the one in the question is merged or closed, or a session that is no longer on
\* screen is resized.
NothingOutdatedRuns == \A r \in wire.ran : r.isCurrent
WaitingOnlyForItsOwnTurn ==
  wire.waiting # NoAction =>
    /\ wire.waiting.for = pass /\ typing # "locked"
    /\ ~(typing = "unlocked" /\ (wire.link.state = "open" \/ IsOutdated(wire.waiting, onScreen)))
RunningOnItsOwnMac == wire.running # 0 => (wire.link.state = "open" /\ wire.link.to = wire.running)

\* Harm: whoever picks up the phone after 5 minutes types without Face ID, because the app is still open. Typing
\* unlocks only in the step that opens the app, or with a Face ID of its own asked for since, and 5 minutes without
\* use end that, whatever is touched afterwards.
TypingFollowsTheApp ==
  [][/\ (typing' = "unlocked" /\ (typing # "unlocked" \/ pass' # pass)) =>
          \/ app # "open" /\ app' = "open" /\ pass' = AppPass(appAsk)
          \/ app = "open" /\ typing = "asking" /\ pass' = pass /\ pass.by = "own"
     /\ (overdue /\ ~overdue') => typing' # "unlocked"]_vars

\* Harm: the user is asked for Face ID again although they used the app a moment ago, because a connection dropped, a
\* session ended or a Mac was forgotten.
LocksOnlyForAReason ==
  [][/\ (typing = "unlocked" /\ typing' # "unlocked") =>
          overdue \/ scene' # "active" \/ UserLocks \/ \E n \in wire.alive : HandleSignatureRefused(n)
     /\ AttachEnds => typing' = typing]_vars

\* Harm: Face ID comes up for nothing the user did, again and again for one action, or while something else covers the
\* session.
PromptsAreForTheUser ==
  [][(prompt' \notin {0, prompt}) =>
       \/ wire'.waiting # NoAction /\ ~wire'.waiting.later /\ (wire.waiting.asked => overdue)
       \/ wire'.waiting = NoAction /\ app = "open" /\ onScreen # 0 /\ ~covered
          /\ (Key \/ WaitingKeyIsWritten \/ TapToType)]_vars

\* Harm: typing that failed on a Mac, or a session that ended, is tried again and again by the app itself.
OnlyTheUserTriesAgain ==
  [][/\ (wire.link.state # "none" /\ wire.link.no \notin wire'.alive /\ typing' = "unlocked")
          => wire.link.to \in wire'.resting
     /\ AttachEnds => wire.link.to \in wire'.resting
     /\ (wire.resting \ wire'.resting # {} /\ typing' = "unlocked")
          => \/ onScreen' # onScreen \/ stopped' # stopped \/ Key \/ WaitingKeyIsWritten \/ TapToType
             \/ \E m \in Macs, s \in Sessions \cup {0} : Act(m, s)]_vars

\* Harm: a Close Tab that worked is reported as one nobody knows the end of, because its session ended first.
SentActionsOutliveTheirSession == [][AttachEnds => wire'.running = wire.running]_vars

\* Harm: an Allow Once, a message or a Close Tab reaches the Mac after typing was locked or the app was left, or photos
\* are uploaded after their session was left.
NothingGoesAfterItWasCutOff == wire.late = {}
NoActionGoesAfterItWasCutOff == "action" \notin wire.late

\* The two ways of counting running actions agree.
RunningIsWhatRuns == Follows => ((wire.running # 0) <=> (Uncut # {}))

(* Both of these are violated, which shows that what isn't cut off does go. guards.sh checks that. *)
NoActionGoes == \A e \in wire.effects : e.at # "sent"
NoPhotosGo == [][\A e \in wire.effects : e.kind = "photos" => ~IsHandedOver(e)]_vars

TwoMacs == <<1, 1, 2>>
OneMac == <<1, 1>>
OneSessionEach == <<1, 2>>
=============================================================================
