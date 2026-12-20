---- MODULE Video ----
(* The iPhone or iPad plays a video a message of Claude names. The player asks
   for ranges of the file; the feed asks the Mac for pieces and hands them over.
   Made before the code: contract ios-named-video, R1; its design.md has the rest.
   Playing, pausing, jumping and the end of the file show here only in which
   ranges the player wants and gives up, and when.
   The Mac:
     file     the version that is at each path now
     allowed  the conversation is the one given, its Claude runs, the place is open
     older    Kage on the Mac was replaced by one that doesn't know pieces: it
              answers from the beginning of the file and names no version
     mac      requests being answered: opened, then read, then looked at again.
              sees is the version behind the open descriptor: a file changed in
              place changes there too, a replaced one doesn't
   Between them:
     wire     requests on their way
     back     answers on their way. They outlive their connection: a piece that
              has arrived can be taken after the next connection is there
   The app:
     feed     the one video that is open. no tells apart videos opened one after
              the other; ver is the version playing began with; asked is the one
              request whose answer is awaited; waiting is the pause after a
              request that failed while its connection lives; link is the
              connection, 0: none
     wants    ranges of the player. at is the next place to hand over. Closing
              doesn't take them back, because the player does that itself, later
     given    what each range got, byte by byte: file, version, place *)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS Size, Longest, Ranges, Files, MaxVersions, MaxFeeds, MaxWants, MaxAsks, MaxLinks, MaxFails, Guards

VARIABLES file, allowed, older, mac, wire, back, feed, wants, given, links, wrong

theMac == <<file, allowed, older>>
between == <<mac, wire, back>>
vars == <<theMac, between, feed, wants, given, links, wrong>>

\* The beginning, all from a place on, and what is left after a jump.
PlayerRanges == {<<0, 1>>, <<0, Size>>, <<1, Size>>}

Has(g) == g \in Guards
None == [no |-> 0]
NoVersion == <<0, 0>>
Version(f) == <<f, file[f]>>

NewFeed(no, f, link) ==
  [no |-> no, file |-> f, ver |-> Version(f), state |-> "open", reason |-> "", link |-> link,
   asked |-> None, asks |-> 0, waiting |-> FALSE, fails |-> 0]

Init ==
  /\ file = [f \in Files |-> 1] /\ allowed = TRUE /\ older = FALSE
  /\ mac = {} /\ wire = {} /\ back = {}
  /\ feed = [no |-> 1, file |-> 1, ver |-> <<1, 1>>, state |-> "open", reason |-> "", link |-> 1,
             asked |-> None, asks |-> 0, waiting |-> FALSE, fails |-> 0]
  /\ wants = <<>> /\ given = <<>> /\ links = 1 /\ wrong = {}

(* The player *)

Want ==
  /\ feed.state = "open" /\ Len(wants) < MaxWants
  /\ \E range \in Ranges :
       wants' = Append(wants, [feed |-> feed.no, from |-> range[1], to |-> range[2], at |-> range[1], on |-> TRUE])
  /\ given' = Append(given, <<>>)
  /\ UNCHANGED <<theMac, between, feed, links, wrong>>

GiveUp(r) ==
  /\ wants[r].on
  /\ wants' = [wants EXCEPT ![r].on = FALSE]
  /\ UNCHANGED <<theMac, between, feed, given, links, wrong>>

(* The feed *)

Ask ==
  /\ feed.state = "open" \/ ~Has("theEndIsTheEnd")
  /\ feed.link # 0 /\ ~feed.waiting /\ feed.asks < MaxAsks
  /\ feed.asked = None \/ ~Has("oneAtATime")
  /\ \E r \in DOMAIN wants :
       /\ wants[r].on /\ wants[r].feed = feed.no
       /\ LET no == feed.asks + 1
              left == wants[r].to - wants[r].at
              len == IF left < Longest THEN left ELSE Longest
          IN /\ feed' = [feed EXCEPT !.asks = no,
                                     !.asked = [no |-> no, want |-> r, at |-> wants[r].at, len |-> len]]
             /\ wire' = wire \cup {[no |-> no, feed |-> feed.no, link |-> feed.link, file |-> feed.file,
                                    ver |-> feed.ver, at |-> wants[r].at, len |-> len]}
  /\ wrong' = IF feed.state = "open" THEN wrong ELSE wrong \cup {"asked after the end"}
  /\ UNCHANGED <<theMac, mac, back, wants, given, links>>

Ended(reason) == [feed EXCEPT !.state = "ended", !.reason = reason, !.asked = None, !.waiting = FALSE]

IsAwaited(a) ==
  /\ feed.state = "open" /\ feed.asked # None
  /\ a.feed = feed.no \/ ~Has("ownFeed")
  /\ a.no = feed.asked.no \/ ~Has("numbered")

Fits(a) ==
  \/ ~Has("answerChecked")
  \/ a.ver = feed.ver /\ a.at = feed.asked.at /\ Len(a.data) \in 1..feed.asked.len

Why(a) == IF a.ver = NoVersion THEN "older" ELSE "changed"

HandsOver(a) ==
  LET r == feed.asked.want
      takes == wants[r].on \/ ~Has("givenUpIsGivenUp")
      at == wants[r].at + Len(a.data)
  IN /\ given' = IF takes THEN [given EXCEPT ![r] = @ \o a.data] ELSE given
     /\ wants' = IF takes THEN [wants EXCEPT ![r].at = at, ![r].on = @ /\ at < wants[r].to] ELSE wants
     /\ wrong' = IF takes /\ ~wants[r].on THEN wrong \cup {"given up"} ELSE wrong
     /\ feed' = [feed EXCEPT !.asked = None, !.fails = 0]

Fails ==
  IF feed.fails < MaxFails
  THEN [feed EXCEPT !.asked = None, !.waiting = TRUE, !.fails = @ + 1]
  ELSE Ended("no answer")

Arrives(a) ==
  /\ a \in back /\ back' = back \ {a}
  /\ IF ~IsAwaited(a) THEN UNCHANGED <<feed, wants, given, wrong>>
     ELSE IF a.kind = "piece" /\ Fits(a) THEN HandsOver(a)
     ELSE /\ feed' = CASE a.kind = "piece" -> Ended(Why(a))
                       [] a.kind = "failed" -> Fails
                       [] OTHER -> Ended(a.kind)
          /\ UNCHANGED <<wants, given, wrong>>
  /\ UNCHANGED <<theMac, mac, wire, links>>

PauseIsOver ==
  /\ feed.waiting /\ feed' = [feed EXCEPT !.waiting = FALSE]
  /\ UNCHANGED <<theMac, between, wants, given, links, wrong>>

Close ==
  /\ feed.state # "closed"
  /\ feed' = [feed EXCEPT !.state = "closed", !.asked = None, !.waiting = FALSE]
  /\ UNCHANGED <<theMac, between, wants, given, links, wrong>>

OpensAnother(f) ==
  /\ feed.state = "closed" /\ feed.no < MaxFeeds /\ feed.link # 0 /\ allowed /\ ~older
  /\ feed' = NewFeed(feed.no + 1, f, feed.link)
  /\ UNCHANGED <<theMac, between, wants, given, links, wrong>>

(* The connection. Leaving the app and coming back drops it and makes another. *)

Failed(x) == [no |-> x.no, feed |-> x.feed, link |-> x.link, kind |-> "failed"]

Drops ==
  /\ feed.link # 0
  /\ \E lost \in SUBSET (wire \cup mac) :
       back' = back \cup {Failed(x) : x \in (wire \cup mac) \ lost}
  /\ wire' = {} /\ mac' = {}
  /\ feed' = IF Has("dropFrees") THEN [feed EXCEPT !.link = 0, !.asked = None, !.waiting = FALSE]
             ELSE [feed EXCEPT !.link = 0]
  /\ UNCHANGED <<theMac, wants, given, links, wrong>>

Connects ==
  /\ feed.link = 0 /\ links < MaxLinks
  /\ links' = links + 1
  /\ feed' = IF feed.state # "open" THEN [feed EXCEPT !.link = links + 1]
             ELSE [feed EXCEPT !.link = links + 1, !.fails = 0,
                               !.ver = IF Has("keepsVersion") THEN @ ELSE Version(feed.file)]
  /\ UNCHANGED <<theMac, between, wants, given, wrong>>

FailsAlone(x) ==
  /\ x \in wire \cup mac
  /\ wire' = wire \ {x} /\ mac' = mac \ {x} /\ back' = back \cup {Failed(x)}
  /\ UNCHANGED <<theMac, feed, wants, given, links, wrong>>

(* The Mac *)

Bytes(v, at, len) == [i \in 1..len |-> <<v[1], v[2], at + i - 1>>]
Answer(x, kind) == [no |-> x.no, feed |-> x.feed, link |-> x.link, kind |-> kind]
Piece(x, ver, at, data) ==
  [no |-> x.no, feed |-> x.feed, link |-> x.link, kind |-> "piece", ver |-> ver, at |-> at, data |-> data]

\* Permission and place are checked, and the file is opened, once for each request.
Opens(x) ==
  /\ x \in wire /\ wire' = wire \ {x}
  /\ IF older THEN back' = back \cup {Piece(x, NoVersion, 0, Bytes(Version(x.file), 0, Size))} /\ mac' = mac
     ELSE IF ~allowed THEN back' = back \cup {Answer(x, "refused")} /\ mac' = mac
     ELSE IF Version(x.file) # x.ver THEN back' = back \cup {Answer(x, "changed")} /\ mac' = mac
     ELSE back' = back /\ mac' = mac \cup {[no |-> x.no, feed |-> x.feed, link |-> x.link, file |-> x.file,
            ver |-> x.ver, at |-> x.at, len |-> x.len, sees |-> Version(x.file), data |-> <<>>]}
  /\ UNCHANGED <<theMac, feed, wants, given, links, wrong>>

Reads(x) ==
  /\ x \in mac /\ x.data = <<>>
  /\ mac' = (mac \ {x}) \cup {[x EXCEPT !.data = Bytes(x.sees, x.at, x.len)]}
  /\ UNCHANGED <<theMac, wire, back, feed, wants, given, links, wrong>>

Answers(x) ==
  /\ x \in mac /\ x.data # <<>> /\ mac' = mac \ {x}
  /\ back' = back \cup {IF x.sees = x.ver \/ ~Has("looksAgain") THEN Piece(x, x.ver, x.at, x.data)
                        ELSE Answer(x, "changed")}
  /\ UNCHANGED <<theMac, wire, feed, wants, given, links, wrong>>

Changes(f, inPlace) ==
  /\ file[f] < MaxVersions
  /\ file' = [file EXCEPT ![f] = @ + 1]
  /\ mac' = IF inPlace
            THEN {IF x.sees = Version(f) THEN [x EXCEPT !.sees = <<f, file[f] + 1>>] ELSE x : x \in mac}
            ELSE mac
  /\ UNCHANGED <<allowed, older, wire, back, feed, wants, given, links, wrong>>

IsOver ==
  /\ allowed /\ allowed' = FALSE
  /\ UNCHANGED <<file, older, between, feed, wants, given, links, wrong>>

GetsOlder ==
  /\ ~older /\ older' = TRUE
  /\ UNCHANGED <<file, allowed, between, feed, wants, given, links, wrong>>

Happens ==
  \/ Want \/ Ask \/ PauseIsOver \/ Close \/ Drops \/ Connects \/ IsOver \/ GetsOlder
  \/ \E r \in DOMAIN wants : GiveUp(r)
  \/ \E a \in back : Arrives(a)
  \/ \E f \in Files : OpensAnother(f)
  \/ Changes(feed.file, TRUE) \/ Changes(feed.file, FALSE)
  \/ \E x \in wire \cup mac : FailsAlone(x)
  \/ \E x \in wire : Opens(x)
  \/ \E x \in mac : Reads(x) \/ Answers(x)

\* Nothing can go wrong any more once the last video is closed, so the search stops there.
Next ==
  /\ feed.state # "closed" \/ feed.no < MaxFeeds
  /\ Happens

Spec == Init /\ [][Next]_vars

(* What has to hold *)

\* The version a video began with, by the first byte any of its ranges got.
RightBytes ==
  \A r, s \in DOMAIN wants :
    /\ \A i \in DOMAIN given[r] : given[r][i][3] = wants[r].from + i - 1
    /\ wants[r].feed = feed.no => \A i \in DOMAIN given[r] : given[r][i][1] = feed.file
    /\ wants[r].feed = wants[s].feed =>
         \A i \in DOMAIN given[r], j \in DOMAIN given[s] : given[r][i][2] = given[s][j][2]

NoMoreThanAsked == \A r \in DOMAIN wants : Len(given[r]) <= wants[r].to - wants[r].from

NothingForWhatWasGivenUp == "given up" \notin wrong
NothingIsAskedAfterTheEnd == "asked after the end" \notin wrong

Underway(a) == a.feed = feed.no /\ a.link = feed.link
OnePieceAtATime == Cardinality({a \in wire \cup mac \cup back : Underway(a)}) <= 1

NothingIsForgotten ==
  feed.state = "open" /\ feed.asked # None =>
    \E a \in wire \cup mac \cup back : a.feed = feed.no /\ a.no = feed.asked.no

EndsOnlyForAReason ==
  feed.state = "ended" =>
    \/ feed.reason = "changed" /\ Version(feed.file) # feed.ver
    \/ feed.reason = "refused" /\ ~allowed
    \/ feed.reason = "older" /\ older
    \/ feed.reason = "no answer" /\ feed.fails = MaxFails
====
