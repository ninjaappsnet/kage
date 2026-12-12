---------------------------- MODULE Pairing ----------------------------
(* Pairing an iPhone or iPad with a Mac over SSH (docs/plans/kage-ios.md, slice 2).
   A window is opened by Add Device (DevicePairing.start): it writes a one-time
   key line into authorized_keys (restrict, expiry-time, command="... host gate
   --pairing <id>") and a pairing record. A phone that has the QR code's key
   connects (sshd checks the line exists and is not past expiry-time), and the
   gate (DevicePairing.submit, under the registry lock) records its request.
   Someone at the Mac types the code shown on the real phone
   (DevicePairing.confirm, under the registry lock). The attacker has
   photographed the QR code and can send requests too, but cannot see the
   real phone's screen. A code is a hash of the window and the phone's keys,
   so different phones have different codes. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Windows, MaxRequests, MaxSends, Attackers, Colliding

\* An attacker can make a new key pair for every request. A code is 6 digits, so
\* some attacker key pair (Colliding) can land on the real phone's code.
Phones == {"phone"} \cup Attackers

Code(p) == IF p = "phone" \/ p \in Colliding THEN "phone" ELSE p

VARIABLES
  window,     \* per window: "none" | "open" | "closed"   (pairing record)
  keyLine,    \* per window: its line is in authorized_keys
  expired,    \* per window: 5 minutes have passed since it opened
  requests,   \* per window: phones whose pairing request the record holds
  inFlight,   \* set of <<w, p>>: authenticated connections whose request the gate has not handled
  sends,      \* number of connections opened so far (bound)
  shown,      \* per window: the real phone shows its code for that window
  devices     \* set of <<w, p>>: devices added by window w

vars == <<window, keyLine, expired, requests, inFlight, sends, shown, devices>>

Init ==
  /\ window = [w \in Windows |-> "none"]
  /\ keyLine = [w \in Windows |-> FALSE]
  /\ expired = [w \in Windows |-> FALSE]
  /\ requests = [w \in Windows |-> {}]
  /\ inFlight = {}
  /\ sends = 0
  /\ shown = [w \in Windows |-> FALSE]
  /\ devices = {}

Close(w) ==
  /\ window' = [window EXCEPT ![w] = "closed"]
  /\ keyLine' = [keyLine EXCEPT ![w] = FALSE]

\* DevicePairing.start
Start(w) ==
  /\ window[w] = "none"
  /\ window' = [window EXCEPT ![w] = "open"]
  /\ keyLine' = [keyLine EXCEPT ![w] = TRUE]
  /\ UNCHANGED <<expired, requests, inFlight, sends, shown, devices>>

\* sshd accepts the pairing key only while its line exists and is not past expiry-time.
Connect(w, p) ==
  /\ sends < MaxSends
  /\ keyLine[w] /\ ~expired[w]
  /\ inFlight' = inFlight \cup {<<w, p>>}
  /\ sends' = sends + 1
  /\ UNCHANGED <<window, keyLine, expired, requests, shown, devices>>

\* DevicePairing.submit, one step under the registry lock. A delivered request may
\* stay in flight, which models the same request arriving again.
Submit(w, p) ==
  /\ <<w, p>> \in inFlight
  /\ \/ inFlight' = inFlight \ {<<w, p>>}
     \/ inFlight' = inFlight
  /\ IF /\ window[w] = "open"
        /\ ~expired[w]
        /\ Cardinality(requests[w]) < MaxRequests
        /\ p \notin requests[w]
     THEN /\ requests' = [requests EXCEPT ![w] = @ \cup {p}]
          /\ shown' = IF p = "phone" THEN [shown EXCEPT ![w] = TRUE] ELSE shown
     ELSE UNCHANGED <<requests, shown>>
  /\ UNCHANGED <<window, keyLine, expired, sends, devices>>

Matching(w) == {p \in requests[w] : Code(p) = Code("phone")}

\* DevicePairing.confirm with the code the real phone shows, under the registry lock:
\* it adds the one request with that code; two requests with that code add nothing.
Confirm(w) ==
  /\ shown[w]
  /\ window[w] = "open"
  /\ ~expired[w]
  /\ Cardinality(Matching(w)) = 1
  /\ \A d \in devices : d[2] \notin Matching(w)
  /\ devices' = devices \cup {<<w, p>> : p \in Matching(w)}
  /\ Close(w)
  /\ UNCHANGED <<expired, requests, inFlight, sends, shown>>

\* A wrong code, or a code two requests share, adds nothing and leaves the window open.
Mistype(w) == UNCHANGED vars

Cancel(w) ==
  /\ window[w] = "open"
  /\ Close(w)
  /\ UNCHANGED <<expired, requests, inFlight, sends, shown, devices>>

Expire(w) ==
  /\ window[w] = "open" /\ ~expired[w]
  /\ expired' = [expired EXCEPT ![w] = TRUE]
  /\ UNCHANGED <<window, keyLine, requests, inFlight, sends, shown, devices>>

\* DevicePairing.sweep: on every pairing command and at launch, expired windows close.
Sweep(w) ==
  /\ window[w] = "open" /\ expired[w]
  /\ Close(w)
  /\ UNCHANGED <<expired, requests, inFlight, sends, shown, devices>>

Next ==
  \E w \in Windows :
    \/ Start(w) \/ Confirm(w) \/ Mistype(w) \/ Cancel(w) \/ Expire(w) \/ Sweep(w)
    \/ \E p \in Phones : Connect(w, p) \/ Submit(w, p)

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ window \in [Windows -> {"none", "open", "closed"}]
  /\ devices \subseteq Windows \X Phones

\* Harm: someone who photographed the QR code gets a key into the Mac.
OnlyTheConfirmedPhone == \A d \in devices : d[2] = "phone"

\* Harm: one Add Device lets two keys in.
AtMostOnePerWindow == \A w \in Windows : Cardinality({d \in devices : d[1] = w}) <= 1

\* Harm: a request beyond the cap fills the Mac's list; the cap bounds guessing.
RequestCap == \A w \in Windows : Cardinality(requests[w]) <= MaxRequests

\* Harm: the pairing key keeps a way into the Mac after the window is gone.
NoKeyLineAfterClose == \A w \in Windows : window[w] # "open" => ~keyLine[w]

Safety == TypeOK /\ OnlyTheConfirmedPhone /\ AtMostOnePerWindow /\ RequestCap /\ NoKeyLineAfterClose

\* Harm: a late, repeated or post-close request changes a window's devices or requests.
NothingAfterClose ==
  [][\A w \in Windows :
       (window[w] # "open" \/ expired[w]) =>
         /\ requests'[w] = requests[w]
         /\ {d \in devices' : d[1] = w} = {d \in devices : d[1] = w}]_vars
=============================================================================
