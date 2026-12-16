------------------------------ MODULE Dial ------------------------------
(* Opening one SSH connection to a Mac that has several addresses
   (docs/plans/kage-ios.md, slice 2). The app dials every address at once. An
   address may be the Mac, another machine that now has that address, or
   nothing; the Mac can answer at several. A poser shows the pinned host key but
   can't prove it holds it, so it never gets as far as a login. The first
   connection that proved the pinned key and is ready for a login is claimed and
   gets the user name and the key; the others are closed. Closing is not
   immediate: a connection told to close can still become ready. Finding the Mac
   has 5 seconds; the claimed connection then has its own limit, because Face ID
   can hold up the signature. The signature can fail: Face ID was cancelled or
   didn't recognise the person, or the enrolled faces changed. The caller may give
   up at any moment. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Addresses

Kinds == {"mac", "other", "poser", "silent", "refused"}

VARIABLES
  kind,      \* per address: what is there
  conn,      \* per address: "dialing" | "open" | "pinned" | "signing" | "login" | "closed"
  told,      \* addresses whose connection the app has told to close
  claimed,   \* the address that may authenticate, or 0
  offered,   \* addresses that were sent the user name and key
  changed,   \* a connection showed a host key that isn't pinned
  late,      \* the 5 seconds for finding the Mac have passed
  result     \* "running" | "connected" | "notAccepted" | "identityChanged" | "timedOut" | "unreachable" | "closed" | "keyUnusable" | "cancelled"

vars == <<kind, conn, told, claimed, offered, changed, late, result>>

None == 0

Init ==
  /\ kind \in [Addresses -> Kinds]
  /\ conn = [a \in Addresses |-> "dialing"]
  /\ told = {}
  /\ claimed = None
  /\ offered = {}
  /\ changed = FALSE
  /\ late = FALSE
  /\ result = "running"

Running == result = "running"

\* Ends the attempt; every connection but the kept one is told to close.
Finish(r, kept) ==
  /\ result' = r
  /\ told' = Addresses \ kept

Found == IF changed THEN "identityChanged" ELSE "unreachable"

\* Perhaps a connection already told to close.
Connected(a) ==
  /\ conn[a] = "dialing" /\ kind[a] # "refused"
  /\ conn' = [conn EXCEPT ![a] = "open"]
  /\ UNCHANGED <<kind, told, claimed, offered, changed, late, result>>

PinnedKey(a) ==
  /\ conn[a] = "open" /\ kind[a] \in {"mac", "poser"}
  /\ conn' = [conn EXCEPT ![a] = "pinned"]
  /\ UNCHANGED <<kind, told, claimed, offered, changed, late, result>>

\* The Mac proved its key and asks who is logging in, perhaps on a connection
\* already told to close. Only the first to ask is claimed; any other is closed.
Ask(a) ==
  /\ conn[a] = "pinned" /\ kind[a] = "mac"
  /\ IF Running /\ claimed = None
     THEN /\ conn' = [conn EXCEPT ![a] = "signing"]
          /\ claimed' = a
          /\ told' = told \cup (Addresses \ {a})
     ELSE /\ conn' = [conn EXCEPT ![a] = "closed"]
          /\ UNCHANGED <<claimed, told>>
  /\ UNCHANGED <<kind, offered, changed, late, result>>

\* The signature is made, perhaps long after Face ID was asked for and after the
\* attempt ended. Only then would the user name and the key go out.
Signed(a) ==
  /\ conn[a] = "signing"
  /\ IF Running
     THEN /\ conn' = [conn EXCEPT ![a] = "login"]
          /\ offered' = offered \cup {a}
     ELSE /\ conn' = [conn EXCEPT ![a] = "closed"]
          /\ UNCHANGED offered
  /\ UNCHANGED <<kind, told, claimed, changed, late, result>>

\* The key couldn't sign, so nothing was sent. The signature blocks the connection's
\* thread, so nothing else can fail there meanwhile; every other failure is Closes.
CannotSign(a) ==
  /\ conn[a] = "signing"
  /\ conn' = [conn EXCEPT ![a] = "closed"]
  /\ IF Running THEN Finish("keyUnusable", {}) ELSE UNCHANGED <<told, result>>
  /\ UNCHANGED <<kind, claimed, offered, changed, late>>

Settled(after) == \A b \in Addresses : after[b] = "closed"

\* Another host key, only key types the app doesn't know, or a pinned key without
\* proof. The Mac may still answer at another address, so this ends the attempt
\* only when none is left.
OtherKey(a) ==
  /\ \/ conn[a] = "open" /\ kind[a] = "other"
     \/ conn[a] = "pinned" /\ kind[a] = "poser"
  /\ conn' = [conn EXCEPT ![a] = "closed"]
  /\ changed' = (changed \/ Running)
  /\ IF Running /\ claimed = None /\ Settled(conn')
     THEN Finish("identityChanged", {})
     ELSE UNCHANGED <<told, result>>
  /\ UNCHANGED <<kind, claimed, offered, late>>

\* A connection is refused, is dropped by the other side, or closed because it was told to.
Closes(a) ==
  /\ conn[a] # "closed"
  /\ conn' = [conn EXCEPT ![a] = "closed"]
  /\ IF Running /\ claimed = a THEN Finish("closed", {})
     ELSE IF Running /\ claimed = None /\ Settled(conn') THEN Finish(Found, {})
     ELSE UNCHANGED <<told, result>>
  /\ UNCHANGED <<kind, claimed, offered, changed, late>>

Accepted(a) ==
  /\ Running /\ claimed = a /\ conn[a] = "login"
  /\ Finish("connected", {a})
  /\ UNCHANGED <<kind, conn, claimed, offered, changed, late>>

Refused(a) ==
  /\ Running /\ claimed = a /\ conn[a] = "login"
  /\ Finish("notAccepted", {})
  /\ UNCHANGED <<kind, conn, claimed, offered, changed, late>>

\* 5 seconds after the start with no connection claimed.
Deadline ==
  /\ ~late
  /\ late' = TRUE
  /\ IF Running /\ claimed = None
     THEN Finish(IF changed THEN "identityChanged" ELSE "timedOut", {})
     ELSE UNCHANGED <<told, result>>
  /\ UNCHANGED <<kind, conn, claimed, offered, changed>>

\* The Mac never answers the key it was sent.
NoAnswer ==
  /\ Running /\ claimed # None
  /\ Finish("timedOut", {})
  /\ UNCHANGED <<kind, conn, claimed, offered, changed, late>>

Cancel ==
  /\ Running
  /\ Finish("cancelled", {})
  /\ UNCHANGED <<kind, conn, claimed, offered, changed, late>>

Next ==
  \/ Deadline \/ NoAnswer \/ Cancel
  \/ \E a \in Addresses :
       Connected(a) \/ PinnedKey(a) \/ Ask(a) \/ Signed(a) \/ CannotSign(a) \/ OtherKey(a) \/ Closes(a)
       \/ Accepted(a) \/ Refused(a)

Fairness ==
  /\ WF_vars(Deadline) /\ WF_vars(NoAnswer)
  /\ \A a \in Addresses : WF_vars(a \in told /\ Closes(a))

Spec == Init /\ [][Next]_vars /\ Fairness

\* Harm: the user name and key go to a machine that isn't the paired Mac.
NothingToStrangers == \A a \in offered : kind[a] = "mac"

\* Harm: a machine that can't be the Mac takes the only place and the Mac is dropped.
OnlyTheMacIsClaimed == claimed # None => kind[claimed] = "mac"

\* Harm: one attempt asks for Face ID several times, or logs in twice.
OneOffer == Cardinality(offered) <= 1

\* Harm: the app is told it is connected over a connection that isn't the claimed one.
ConnectedToTheClaimed == result = "connected" => offered = {claimed}

\* Harm: a stranger at one address keeps the app from the Mac at another.
NotMasked == result = "identityChanged" => claimed = None /\ (late \/ Settled(conn))

\* Harm: the app says the Mac is away when something posed as it.
SaysSo == (result \in {"timedOut", "unreachable"} /\ claimed = None) => ~changed

\* Harm: the app blames this device's key, and stops trying, when the network failed, the Mac
\* refused the key, or a stranger answered.
KeyBlamed == result = "keyUnusable" => claimed # None /\ offered = {}

\* Harm: after Face ID was cancelled, the same attempt asks for it again for another address.
OneClaim == [][claimed # None => claimed' = claimed]_vars

\* Harm: a late event changes what the caller was told, or the app decides to send the key after
\* it gave up. A key it decided to send just before can still leave the device just after.
ResultStands == [][result # "running" => result' = result /\ offered' = offered]_vars

\* Harm: the attempt never ends.
Ends == <>(result # "running")

\* Harm: connections that lost, or were given up, stay open.
LosersClose == <>[](\A a \in Addresses : conn[a] = "closed" \/ (result = "connected" /\ a = claimed))
=============================================================================
