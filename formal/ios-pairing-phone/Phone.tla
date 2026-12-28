----------------------------- MODULE Phone -----------------------------
(* The phone's half of pairing (docs/plans/kage-ios.md). formal/ios-pairing has
   the Mac's half, formal/ios-dial how one connection is opened.
   A scanned code starts a request, whose answer shows six digits. Then an
   attempt of its own asks the Mac until the pairing window is closed, and tries
   the device's key: when the Mac takes it, somebody typed the digits. Leaving
   the app, closing the sheet and Start Over cut the attempt off. A cancel alone
   can miss it, so every attempt has a SendPermit, which the step that cuts it
   off withdraws and which it looks at before it does anything.
   A step of the reducers is one step of the main actor. An attempt runs beside
   them, so a cut-off may come between any two of its steps. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
  MaxFaces,   \* how often the app is opened
  MaxScans, MaxSheets,
  Fails,      \* whether the network, the Mac, a key or the Keychain may fail, and a window may end by itself
  Guards      \* the parts of the design; guards.sh leaves out one at a time

VARIABLES
  open,       \* AppLockFeature.State.isOpen
  faces,      \* how often it was opened
  scans,
  sheets,     \* how many pairings there were: the app's only screen while no Mac is listed, else a sheet
  pairing,    \* AppFeature.State.pairing, see NoPairing
  effects,    \* the attempts on their way, see Attempt
  begun,      \* how many were started
  withdrawn,  \* permits
  keys,       \* the number of the keys the device has, 0 for none
  turn,       \* the attempt that has DeviceKeyStore's turn to replace them, 0 for none
  window,     \* per invite, the Mac's pairing window: "open" | "used" | "gone"
  heard,      \* requests the Mac has heard: the invite and the keys in them
  seen,       \* the codes the person saw
  added,      \* the keys each Mac lets in
  stores,     \* confirmed Macs AppFeature is storing
  chain,      \* the Macs in the Keychain
  list,       \* the Macs the projects show
  harm        \* what should never have happened, by name

person == <<open, faces, scans, sheets>>
work == <<effects, begun, withdrawn>>
macSide == <<window, heard, added>>
stored == <<stores, chain, list>>
vars == <<person, pairing, work, keys, turn, macSide, seen, stored, harm>>

Invites == {1, 2}
MacOf(invite) == invite    \* Mac 1 may be listed from the start, so invite 1 may pair it again
Earlier == 9               \* the id of a Mac that was listed from the start
MaxAttempts == 2 * MaxScans + MaxFaces

Has(guard) == guard \in Guards

\* code: the digits on the screen, by what they are made of. keyStep: State.stepTheKeyFailedAt.
\* attempt: the permit the state holds, 0 for none.
NoCode == [invite |-> 0, keys |-> 0]
NoPairing == [no |-> 0, step |-> "none", invite |-> 0, code |-> NoCode, keyStep |-> "none", attempt |-> 0]
NewPairing(no) == [NoPairing EXCEPT !.no = no, !.step = "scanning"]

\* at, of both kinds: "begun": its task hasn't started, and a cancel doesn't find it. "ready". "opening": logged in, the
\* channel opens. "answered", "failing", "keyFailing": what it is about to say.
\* Of a request: "wantsTurn", "turn", "keyed". Of a wait: "windowClosed".
\* cut: a step has cut it off since. stopped: and its cancel was found.
Attempt(no, kind, p) ==
  [no |-> no, kind |-> kind, sheet |-> p.no, invite |-> p.invite, at |-> "begun", keys |-> 0, cut |-> FALSE,
   stopped |-> FALSE]

Init ==
  /\ open = FALSE /\ faces = 0 /\ scans = 0
  /\ effects = {} /\ begun = 0 /\ withdrawn = {} /\ turn = 0
  /\ window = [i \in Invites |-> "open"] /\ heard = {} /\ seen = {} /\ stores = {} /\ harm = {}
  /\ \/ /\ list = {} /\ chain = {} /\ added = {} /\ keys = 0
        /\ pairing = NewPairing(1) /\ sheets = 1
     \/ /\ list = {1} /\ chain = {[mac |-> 1, id |-> Earlier, invite |-> 0]}
        /\ added = {[mac |-> 1, keys |-> 1]} /\ keys = 1
        /\ pairing = NoPairing /\ sheets = 0

---------------------------------------------------------------------------
\* What the reducers do to a pairing and its attempts. w: [p, effects, begun, withdrawn, harm]

Work == [p |-> pairing, effects |-> effects, begun |-> begun, withdrawn |-> withdrawn, harm |-> harm]

Becomes(w) ==
  /\ pairing' = w.p /\ effects' = w.effects /\ begun' = w.begun /\ withdrawn' = w.withdrawn /\ harm' = w.harm

\* PairingFeature.cutOff and State.cutOff: the permit is withdrawn, and a cancel finds what has begun.
CutOff(w, guard) ==
  LET mine == {e \in w.effects : e.no = w.p.attempt}
  IN [w EXCEPT !.effects = (w.effects \ mine) \cup {[e EXCEPT !.cut = TRUE, !.stopped = e.at # "begun"] : e \in mine},
               !.withdrawn = IF Has(guard) /\ w.p.attempt # 0 THEN @ \cup {w.p.attempt} ELSE @,
               !.p.attempt = 0]

\* State.beginAttempt, which withdraws the permit of an attempt before without cancelling it.
Begin(w, kind) ==
  LET no == w.begun + 1
  IN [w EXCEPT !.begun = no,
               !.withdrawn = IF w.p.attempt # 0 THEN @ \cup {w.p.attempt} ELSE @,
               !.harm = IF w.p.attempt # 0 THEN @ \cup {"attemptReplaced"} ELSE @,
               !.p.attempt = no,
               !.effects = @ \cup {Attempt(no, kind, w.p)}]

GoOn(w, isAllowed) ==
  IF ~isAllowed \/ w.p.invite = 0 THEN w
  ELSE CASE w.p.step = "sending" -> Begin(w, "request")
         [] w.p.step = "code" -> Begin(w, "wait")
         [] OTHER -> w

\* AppFeature.closePairing.
Closed(w) == [CutOff(w, "withdrawsWhenClosed") EXCEPT !.p = NoPairing]

\* Storing is AppFeature's effect. Without the guard it is pairing's, as it was, and ends with it.
StoresAfterACut == IF Has("storesOutsidePairing") THEN stores ELSE {s \in stores : s.sheet # pairing.no}

---------------------------------------------------------------------------
\* The person.

Unlock ==
  /\ ~open /\ faces < MaxFaces
  /\ open' = TRUE /\ faces' = faces + 1
  /\ Becomes(GoOn(Work, TRUE))
  /\ UNCHANGED <<scans, sheets, keys, turn, macSide, seen, stored>>

\* PairingFeature.pause: a key that failed may have failed only because its Face ID went with the lock.
Leave ==
  /\ open
  /\ open' = FALSE
  /\ LET back == IF pairing.keyStep = "none" THEN pairing
                 ELSE [pairing EXCEPT !.step = pairing.keyStep, !.keyStep = "none"]
     IN Becomes(CutOff([Work EXCEPT !.p = back], "withdrawsWhenLeft"))
  /\ stores' = StoresAfterACut
  /\ UNCHANGED <<faces, scans, sheets, keys, turn, macSide, seen, chain, list>>

Scan(i) ==
  /\ open /\ pairing.step = "scanning" /\ scans < MaxScans
  /\ scans' = scans + 1
  /\ Becomes(GoOn([Work EXCEPT !.p.invite = i, !.p.step = "sending"], TRUE))
  /\ UNCHANGED <<open, faces, sheets, keys, turn, macSide, seen, stored>>

\* PairingView draws Start Over only with the digits and with a failure.
StartOver ==
  /\ open /\ pairing.step \in {"code", "failed"}
  /\ LET w == CutOff(Work, "withdrawsOnStartOver")
     IN Becomes([w EXCEPT !.p = NewPairing(pairing.no)])
  /\ UNCHANGED <<person, keys, turn, macSide, seen, stored>>

OpenSheet ==
  /\ open /\ list # {} /\ pairing.no = 0 /\ sheets < MaxSheets
  /\ sheets' = sheets + 1 /\ pairing' = NewPairing(sheets + 1)
  /\ UNCHANGED <<open, faces, scans, work, keys, turn, macSide, seen, stored, harm>>

\* While no Mac is listed pairing is the app's only screen and can't be closed.
CloseSheet ==
  /\ open /\ list # {} /\ pairing.no # 0
  /\ Becomes(Closed(Work))
  /\ stores' = StoresAfterACut
  /\ UNCHANGED <<person, keys, turn, macSide, seen, chain, list>>

\* Digits the person saw, also ones no longer on the screen. The Mac takes them once, for a request it has heard.
Types(code) ==
  /\ code \in heard /\ window[code.invite] = "open"
  /\ window' = [window EXCEPT ![code.invite] = "used"]
  /\ added' = added \cup {[mac |-> MacOf(code.invite), keys |-> code.keys]}
  /\ UNCHANGED <<person, pairing, work, keys, turn, heard, seen, stored, harm>>

WindowEnds(i) ==
  /\ Fails /\ window[i] = "open"
  /\ window' = [window EXCEPT ![i] = "gone"]
  /\ UNCHANGED <<person, pairing, work, keys, turn, heard, added, seen, stored, harm>>

---------------------------------------------------------------------------
\* An attempt.

Goes(e) == effects' = (effects \ {e})
MovesTo(e, at) == effects' = (effects \ {e}) \cup {[e EXCEPT !.at = at]}
Looks(guard, e) == ~Has(guard) \/ e.no \notin withdrawn
Noted(e) == IF e.cut THEN harm \cup {"late"} ELSE harm

UntouchedByAttempts == <<person, pairing, begun, withdrawn, stored, seen>>

\* TCA registers the effect, then its first look. With one id for all, and cancelInFlight, that ended the others.
Begins(e) ==
  /\ e.at = "begun"
  /\ LET others == {o \in effects \ {e} : ~Has("ownCancelId") /\ o.at # "begun"}
         rest == ((effects \ {e}) \ others) \cup {[o EXCEPT !.stopped = TRUE] : o \in others}
     IN effects' = IF Looks("looksFirst", e) THEN rest \cup {[e EXCEPT !.at = "ready"]} ELSE rest
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide, harm>>

\* A cancel that was found ends it without a word, but nobody knows when. Not while it replaces the keys.
Stops(e) ==
  /\ e.stopped /\ e.at # "turn"
  /\ Goes(e)
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide, harm>>

\* PairingFeature.keysToPairWith: only a device without a Mac gets new keys.
ReadsTheList(e) ==
  /\ e.kind = "request" /\ e.at = "ready"
  /\ IF chain = {} \/ ~Has("keepsKeys")
     THEN MovesTo(e, "wantsTurn")
     ELSE /\ turn = 0
          /\ effects' = (effects \ {e}) \cup {[e EXCEPT !.at = "keyed", !.keys = keys]}
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide, harm>>

\* DeviceKeyStore.freshKeys: the look is at the cancel, inside the turn. The keys may go after a cut-off that comes
\* between the look and the end of the turn.
TakesTheTurn(e) ==
  /\ e.at = "wantsTurn" /\ turn = 0
  /\ IF Has("looksInTheTurn") /\ e.stopped
     THEN Goes(e) /\ UNCHANGED <<turn, harm>>
     ELSE MovesTo(e, "turn") /\ turn' = e.no /\ harm' = Noted(e)
  /\ UNCHANGED <<UntouchedByAttempts, keys, macSide>>

MakesKeys(e) ==
  /\ e.at = "turn"
  /\ keys' = keys + 1 /\ turn' = 0
  /\ effects' = (effects \ {e}) \cup {[e EXCEPT !.at = "keyed", !.keys = keys + 1]}
  /\ UNCHANGED <<UntouchedByAttempts, macSide, harm>>

\* KageSSH.run: the look, then the connection. The pairing key logs in only while the window is open.
DialsForTheRequest(e) ==
  /\ e.kind = "request" /\ e.at = "keyed"
  /\ IF Looks("looksBeforeDialling", e)
     THEN MovesTo(e, IF window[e.invite] = "open" THEN "opening" ELSE "failing") /\ harm' = Noted(e)
     ELSE Goes(e) /\ UNCHANGED harm
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide>>

\* KageSSH.authenticate, every 2 seconds, until the pairing key is refused.
AsksWhetherTheWindowIsClosed(e) ==
  /\ e.kind = "wait" /\ e.at = "ready"
  /\ IF Looks("looksBeforeDialling", e)
     THEN MovesTo(e, IF window[e.invite] = "open" THEN "ready" ELSE "windowClosed") /\ harm' = Noted(e)
     ELSE Goes(e) /\ UNCHANGED harm
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide>>

DialsForTheSnapshot(e) ==
  /\ e.at = "windowClosed" /\ turn = 0
  /\ IF Looks("looksBeforeDialling", e)
     THEN /\ MovesTo(e, IF [mac |-> MacOf(e.invite), keys |-> keys] \in added THEN "opening" ELSE "failing")
          /\ harm' = Noted(e)
     ELSE Goes(e) /\ UNCHANGED harm
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide>>

\* ExecHandler.channelActive: looks and hands the command over under the permit's lock.
HandsOver(e) ==
  /\ e.at = "opening"
  /\ IF Looks("looksLast", e)
     THEN /\ harm' = Noted(e)
          /\ IF e.kind = "wait" THEN MovesTo(e, "answered") /\ UNCHANGED heard
             ELSE /\ MovesTo(e, IF window[e.invite] = "open" THEN "answered" ELSE "failing")
                  /\ heard' = heard \cup {[invite |-> e.invite, keys |-> e.keys]}
     ELSE Goes(e) /\ UNCHANGED <<harm, heard>>
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, window, added>>

Breaks(e) ==
  /\ Fails
  /\ \/ e.at \in {"ready", "wantsTurn", "keyed", "opening", "answered", "windowClosed"} /\ MovesTo(e, "failing")
     \/ e.at \in {"ready", "windowClosed"} /\ MovesTo(e, "keyFailing")
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide, harm>>

\* The Face ID it was given went with the lock.
CannotSign(e) ==
  /\ e.at = "windowClosed" /\ e.cut
  /\ MovesTo(e, "keyFailing")
  /\ UNCHANGED <<UntouchedByAttempts, keys, turn, macSide, harm>>

\* The step in which an answer counts: PairingFeature.say, the reducer's compare and what follows, all in one turn of
\* the main actor.
Answered(w, e) ==
  LET old == e.cut \/ e.sheet # pairing.no
      ended == [w EXCEPT !.p.attempt = IF Has("endsBeforeTheNext") THEN 0 ELSE @, !.harm = IF old THEN @ \cup {"old"} ELSE @]
  IN CASE e.at \in {"failing", "keyFailing"} ->
            [ended EXCEPT !.p.step = "failed", !.p.code = IF e.at = "keyFailing" THEN @ ELSE NoCode,
                          !.p.keyStep = IF e.at = "keyFailing" THEN w.p.step ELSE "none"]
       [] e.kind = "request" ->
            GoOn([ended EXCEPT !.p.step = "code", !.p.code = [invite |-> e.invite, keys |-> e.keys]], open)
       [] w.p.invite = 0 -> ended
       [] OTHER ->
            [ended EXCEPT !.p.step = "paired", !.p.code = NoCode,
                          !.harm = IF e.invite # w.p.invite \/ ~open THEN @ \cup {"notAsConfirmed"} ELSE @]

Says(e) ==
  /\ e.at \in {"answered", "failing", "keyFailing"}
  /\ LET counts == /\ Looks("looksBeforeAnswering", e) /\ pairing.no # 0
                   /\ ~Has("answersCompared") \/ pairing.attempt = e.no
         gone == [Work EXCEPT !.effects = effects \ {e}]
     IN /\ Becomes(IF counts THEN Answered(gone, e) ELSE gone)
        /\ stores' = IF counts /\ e.at = "answered" /\ e.kind = "wait" /\ pairing.invite # 0
                     THEN stores \cup {[invite |-> pairing.invite, sheet |-> pairing.no, at |-> "begun", id |-> 0]}
                     ELSE stores
        /\ seen' = IF counts /\ e.at = "answered" /\ e.kind = "request"
                   THEN seen \cup {[invite |-> e.invite, keys |-> e.keys]} ELSE seen
  /\ UNCHANGED <<person, keys, turn, macSide, chain, list>>

---------------------------------------------------------------------------
\* AppFeature stores the Mac.

\* PairedMacList.add: a Mac that is paired again keeps its id.
Stores(s) ==
  /\ s.at = "begun"
  /\ LET mac == MacOf(s.invite)
         before == {c \in chain : c.mac = mac}
         id == IF before = {} THEN s.invite ELSE (CHOOSE c \in before : TRUE).id
     IN /\ stores' = (stores \ {s}) \cup {[s EXCEPT !.at = "stored", !.id = id]}
        /\ chain' = (chain \ before) \cup {[mac |-> mac, id |-> id, invite |-> s.invite]}
  /\ UNCHANGED <<person, pairing, work, keys, turn, macSide, seen, list, harm>>

KeychainRefuses(s) ==
  /\ Fails /\ s.at = "begun"
  /\ stores' = (stores \ {s}) \cup {[s EXCEPT !.at = "refused"]}
  /\ UNCHANGED <<person, pairing, work, keys, turn, macSide, seen, chain, list, harm>>

\* macStored finds the pairing by the invite's id.
Found(s) ==
  /\ pairing.no # 0
  /\ \/ ~Has("findsItsPairing")
     \/ pairing.invite = IF Has("byInvite") \/ s.at = "refused" THEN s.invite ELSE s.id

AboutOther(s) ==
  (IF Found(s) /\ pairing.invite # s.invite THEN {"otherPairing"} ELSE {})
  \cup (IF Found(s) /\ pairing.no # s.sheet /\ pairing.invite = s.invite THEN {"sameCodeAgain"} ELSE {})
  \cup (IF Found(s) /\ s.at = "refused" /\ pairing.step # "paired" THEN {"failedWhileNotPaired"} ELSE {})

\* Closes the sheet and lists the Mac in one step.
Listed(s) ==
  /\ s.at = "stored"
  /\ LET left == IF ~Found(s) /\ pairing.no = s.sheet THEN {"ownSheetLeft"} ELSE {}
         w == [Work EXCEPT !.harm = @ \cup AboutOther(s) \cup left]
     IN Becomes(IF Found(s) THEN Closed(w) ELSE w)
  /\ stores' = stores \ {s} /\ list' = list \cup {MacOf(s.invite)}
  /\ UNCHANGED <<person, keys, turn, macSide, seen, chain>>

NotStored(s) ==
  /\ s.at = "refused"
  /\ LET w == [Work EXCEPT !.harm = @ \cup AboutOther(s)]
     IN Becomes(IF Found(s) THEN [w EXCEPT !.p.step = "failed", !.p.code = NoCode] ELSE w)
  /\ stores' = stores \ {s}
  /\ UNCHANGED <<person, keys, turn, macSide, seen, chain, list>>

---------------------------------------------------------------------------

AttemptGoesOn(e) ==
  \/ Begins(e) \/ ReadsTheList(e) \/ TakesTheTurn(e) \/ MakesKeys(e) \/ DialsForTheRequest(e)
  \/ AsksWhetherTheWindowIsClosed(e) \/ DialsForTheSnapshot(e) \/ HandsOver(e) \/ Says(e)

StoringGoesOn(s) == Stores(s) \/ Listed(s) \/ NotStored(s)

Next ==
  \/ Unlock \/ Leave \/ StartOver \/ OpenSheet \/ CloseSheet
  \/ \E i \in Invites : Scan(i) \/ WindowEnds(i)
  \/ \E code \in seen : Types(code)
  \/ \E e \in effects : AttemptGoesOn(e) \/ Stops(e) \/ Breaks(e) \/ CannotSign(e)
  \/ \E s \in stores : StoringGoesOn(s) \/ KeychainRefuses(s)

Fairness ==
  /\ \A n \in 1..MaxAttempts : WF_vars(\E e \in effects : e.no = n /\ AttemptGoesOn(e))
  /\ WF_vars(\E s \in stores : StoringGoesOn(s))

Spec == Init /\ [][Next]_vars /\ Fairness

---------------------------------------------------------------------------

Steps == {"scanning", "sending", "code", "paired", "failed"}

TypeOK ==
  /\ pairing.no \in 0..MaxSheets /\ pairing.step \in Steps \cup {"none"} /\ (pairing.no = 0 <=> pairing.step = "none")
  /\ pairing.keyStep \in {"none", "sending", "code", "failed"} /\ begun <= MaxAttempts /\ pairing.attempt \in 0..begun
  /\ (list = {} => pairing.no # 0) /\ list \subseteq {c.mac : c \in chain}
  /\ turn # 0 => \E e \in effects : e.no = turn /\ e.at = "turn"

\* Harm: this device's name and keys leave it behind the lock, or its keys are replaced there.
NothingGoesAfterItWasCutOff == "late" \notin harm

\* Harm: the digits are typed, the Mac lists a device that can't connect, and the phone says it failed.
TheCodeIsOfTheKeysTheDeviceHas ==
  open /\ pairing.step = "code" => pairing.code = [invite |-> pairing.invite, keys |-> keys]

\* Harm: a failure over a pairing that is all right, or digits that belong to nothing any more.
NothingOldOnTheScreen == "old" \notin harm

\* Harm: a Mac is added behind the lock, or with another Mac's address.
StoredAsConfirmed == "notAsConfirmed" \notin harm

\* Harm: the end of storing one Mac closes the sheet another is being paired in, or writes a failure over it.
ANewSheetIsLeftAlone == "otherPairing" \notin harm

\* Harm: the Mac is paired and listed, and its sheet stays open over the list.
ItsOwnSheetCloses == "ownSheetLeft" \notin harm

\* Harm: a Mac in the list no longer lets this device in, because pairing another one replaced the keys.
ListedMacsKeepTheirKeys == \A c \in chain : [mac |-> c.mac, keys |-> keys] \in added

\* beginAttempt never finds an attempt before it, so that it only withdraws that one's permit does no harm.
NoAttemptIsReplaced == "attemptReplaced" \notin harm

\* Harm: the Mac has added this device, and the phone doesn't show it. Without failures.
ConfirmedIsListed ==
  \A i \in Invites : (\E s \in stores : s.invite = i) ~> (MacOf(i) \in list /\ \E c \in chain : c.mac = MacOf(i))

\* Harm: pairing stands still until the app is left. Without failures, with the app open and the sheet left alone:
\* a request leads to a code, and the digits on the screen, once typed, to a Mac in the list.
WaitsForACode(n) ==
  open /\ pairing.no = n /\ pairing.step \in {"sending", "failed"} /\ pairing.invite # 0 /\ window[pairing.invite] = "open"
ACodeComes == \A n \in 1..MaxSheets : WaitsForACode(n) ~> ~WaitsForACode(n)

WereTyped(n) ==
  /\ open /\ pairing.no = n /\ pairing.step = "code" /\ window[pairing.invite] = "used"
  /\ [mac |-> MacOf(pairing.invite), keys |-> pairing.code.keys] \in added
StandsStill(n) == open /\ pairing.no = n /\ pairing.step \in {"code", "paired", "failed"}
TypedDigitsPair == \A n \in 1..MaxSheets : WereTyped(n) ~> ~StandsStill(n)

(* Violated on purpose: that what isn't cut off does go, and what is left as it is. guards.sh checks that. *)
NoMacIsEverListed == list \subseteq {1}
NoNewKeysAreEverUsed == \A c \in heard : c.keys < 2
TheSameCodeAgainIsLeftAlone == "sameCodeAgain" \notin harm
NotStoredFindsOnlyThePaired == "failedWhileNotPaired" \notin harm
=============================================================================
