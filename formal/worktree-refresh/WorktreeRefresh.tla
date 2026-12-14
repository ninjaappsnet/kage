---- MODULE WorktreeRefresh ----
(* This Mac's worktree list is re-read by a timer from launch on (every 30 s in
   front, every 60 s otherwise), when Kage comes to the front, when a selected
   or used worktree's folder turns out to be gone, and when the user asks.
   Reading is slow (git per project, then ssh per Remote SSH project) and may
   outlast the interval, and projects are added and removed while it runs.
   Names map to code:
     slot          the effect under CancelID.load in RepositoriesFeature: a new
                   one cancels the one in flight
     FindProjects  loadPersistedRepositories (launch, a Remote SSH project
                   removed) and removeFailedRepository find their projects out
                   themselves; reloadRepositories reads those shown when it
                   starts, so its slot begins with found TRUE
     adding        a read outside the slot that saves a new project first and
                   ends in openRepositoriesFinished (Home Terminal, a nested
                   folder, a host registration)
     removed, added
                   the ProjectChanges RepositoryLoads keeps for a running read:
                   what was removed and added since it began
     Rebased       RepositoryLoads.deliver: a read's result with those changes
                   made to it, before any reducer sees it
     remote        the effect under CancelID.resolveRemoteRepositories, started
                   by repositoriesLoaded, cancelling the one in flight
     endingLists, endingRemotes
                   effects that were cancelled or sent their last action and
                   whose end RepositoryLoads has not counted yet
     Listing       RepositoryLoads.isListing
     Busy          RepositoryLoads.isRunning
     followUp      RepositoryLoads.listsAgain
     loaded        RepositoriesFeature.State.isInitialLoadComplete
     projects      RepositoriesFeature.State.repositoryRoots
     saved         the roots in RepositoryPersistenceClient; Added writes them
                   again (RepositoryLoads.takeOwedSaving) when they changed
     Tick          WorktreeRefreshSchedule ticked
     Ask           WorktreeRefreshSchedule on activation and folderGone; a
                   second folderGone for the same worktree while the listing it
                   asked for runs (needsListing) changes nothing here
     UserRefresh   refreshWorktrees through TrackedRepositoryLoads
     Remove        repositoriesRemoved; it starts no read
     RemoveAndRead removeRemoteRepository (through loadPersistedRepositories)
                   and removeFailedRepository
     EndList, EndRemote
                   RepositoryLoads.endListing (with the refreshWorktrees it
                   answers with) and endRemoteRead, after the effect returned or
                   was cancelled
   wait[v] counts the timer's ticks since change v that no applied listing
   shows yet; gone and kept are the projects the user removed and has. *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxChanges, MaxClicks, MaxAsks, MaxRemovals, MaxAdds, Slow, Old, New

VARIABLES
  world, list, remoteList, wait,
  slot, remote, adding, endingLists, endingRemotes, age,
  followUp, loaded, projects, saved,
  clicks, asks, removals, adds,
  owed, timerCancelled, timerOverlapped, gone, kept

vars == <<world, list, remoteList, wait, slot, remote, adding, endingLists, endingRemotes, age,
          followUp, loaded, projects, saved, clicks, asks, removals, adds, owed, timerCancelled,
          timerOverlapped, gone, kept>>

Changes == 1..MaxChanges
NoLoad == [on |-> FALSE, found |-> FALSE, base |-> {}, removed |-> {}, added |-> {},
           read |-> FALSE, seen |-> 0, fresh |-> FALSE]
NoRemote == [on |-> FALSE, read |-> FALSE, seen |-> 0]
NotAdding == [on |-> FALSE, base |-> {}, removed |-> {}, added |-> {}, seen |-> 0]
Listing == slot.on \/ endingLists > 0
Busy == Listing \/ remote.on \/ endingRemotes > 0

Init ==
  /\ world = 0 /\ list = 0 /\ remoteList = 0 /\ wait = [v \in Changes |-> 0]
  /\ slot = [NoLoad EXCEPT !.on = TRUE]
  /\ remote = NoRemote /\ adding = NotAdding /\ endingLists = 0 /\ endingRemotes = 0 /\ age = 0
  /\ followUp = FALSE /\ loaded = FALSE /\ projects = {} /\ saved = Old
  /\ clicks = 0 /\ asks = 0 /\ removals = 0 /\ adds = 0
  /\ owed = FALSE /\ timerCancelled = FALSE /\ timerOverlapped = FALSE
  /\ gone = {} /\ kept = Old

lists == <<world, list, remoteList, wait>>
ending == <<endingLists, endingRemotes>>
budget == <<clicks, asks, removals, adds>>
shown == <<loaded, projects, saved, gone, kept>>
timerGhosts == <<timerCancelled, timerOverlapped>>

Rebased(read) == (read.base \ read.removed) \cup read.added
WithRemoved(read, p) ==
  IF read.on THEN [read EXCEPT !.removed = @ \cup {p}, !.added = @ \ {p}] ELSE read
WithAdded(read, new) ==
  IF read.on THEN [read EXCEPT !.added = @ \cup new] ELSE read

Replace(read) ==
  /\ slot' = read
  /\ endingLists' = endingLists + (IF slot.on THEN 1 ELSE 0)
  /\ age' = 0
  /\ followUp' = FALSE

\* reloadRepositories; with no project left it starts nothing and cancels nothing.
Reload ==
  IF projects = {}
    THEN /\ endingLists' = endingLists + 1 /\ followUp' = FALSE
         /\ UNCHANGED <<slot, age>>
    ELSE Replace([NoLoad EXCEPT !.on = TRUE, !.found = TRUE, !.base = projects, !.fresh = TRUE])

WorldChange ==
  /\ world < MaxChanges
  /\ world' = world + 1
  /\ UNCHANGED <<list, remoteList, wait, slot, remote, adding, ending, age, followUp, shown, budget,
                 owed, timerGhosts>>

FindProjects ==
  /\ slot.on /\ ~slot.found
  /\ slot' = [slot EXCEPT !.found = TRUE, !.base = saved]
  /\ UNCHANGED <<lists, remote, adding, ending, age, followUp, shown, budget, owed, timerGhosts>>

Read ==
  /\ slot.on /\ slot.found /\ ~slot.read
  /\ slot' = [slot EXCEPT !.read = TRUE, !.seen = world]
  /\ UNCHANGED <<lists, remote, adding, ending, age, followUp, shown, budget, owed, timerGhosts>>

Loaded ==
  /\ slot.on /\ slot.read
  /\ list' = slot.seen /\ projects' = Rebased(slot) /\ loaded' = TRUE
  /\ owed' = (owed /\ ~slot.fresh /\ Rebased(slot) # {})
  /\ slot' = NoLoad
  /\ remote' = [NoRemote EXCEPT !.on = TRUE]
  /\ endingLists' = endingLists + 1
  /\ endingRemotes' = endingRemotes + (IF remote.on THEN 1 ELSE 0)
  /\ UNCHANGED <<world, remoteList, wait, adding, age, followUp, saved, gone, kept, budget, timerGhosts>>

RemoteRead ==
  /\ remote.on /\ ~remote.read
  /\ remote' = [remote EXCEPT !.read = TRUE, !.seen = world]
  /\ UNCHANGED <<lists, slot, adding, ending, age, followUp, shown, budget, owed, timerGhosts>>

RemoteDone ==
  /\ remote.on /\ remote.read
  /\ remoteList' = remote.seen
  /\ remote' = NoRemote
  /\ endingRemotes' = endingRemotes + 1
  /\ UNCHANGED <<world, list, wait, slot, adding, endingLists, age, followUp, shown, budget, owed, timerGhosts>>

EndList ==
  /\ endingLists > 0
  /\ IF endingLists = 1 /\ ~slot.on /\ followUp /\ projects # {}
       THEN /\ slot' = [NoLoad EXCEPT !.on = TRUE, !.found = TRUE, !.base = projects, !.fresh = TRUE]
            /\ endingLists' = 0 /\ age' = 0 /\ followUp' = FALSE
       ELSE /\ endingLists' = endingLists - 1
            /\ followUp' = (followUp /\ ~(endingLists = 1 /\ ~slot.on))
            /\ UNCHANGED <<slot, age>>
  /\ UNCHANGED <<lists, remote, adding, endingRemotes, shown, budget, owed, timerGhosts>>

EndRemote ==
  /\ endingRemotes > 0
  /\ endingRemotes' = endingRemotes - 1
  /\ UNCHANGED <<lists, slot, remote, adding, endingLists, age, followUp, shown, budget, owed, timerGhosts>>

Waited ==
  [v \in Changes |->
    IF v <= world /\ projects # {} /\ (list < v \/ remoteList < v) THEN wait[v] + 1 ELSE wait[v]]

(* A refresh may span up to Slow ticks; that is the model's only bound on how
   slow git and ssh are. *)
Tick ==
  /\ Busy => age < Slow
  /\ wait' = Waited
  /\ IF Busy
       THEN age' = age + 1 /\ UNCHANGED <<slot, endingLists, followUp, timerGhosts>>
       ELSE /\ Reload
            /\ timerCancelled' = (timerCancelled \/ slot.on)
            /\ timerOverlapped' = (timerOverlapped \/ Busy)
  /\ UNCHANGED <<world, list, remoteList, remote, adding, endingRemotes, shown, budget, owed>>

Ask ==
  /\ asks < MaxAsks
  /\ asks' = asks + 1
  /\ IF ~Listing
       THEN Reload /\ owed' = (projects # {})
     ELSE IF loaded
       THEN /\ followUp' = TRUE /\ owed' = (projects # {})
            /\ slot' = [slot EXCEPT !.fresh = FALSE]
            /\ UNCHANGED <<endingLists, age>>
     ELSE UNCHANGED <<slot, endingLists, age, followUp, owed>>
  /\ UNCHANGED <<lists, remote, adding, endingRemotes, shown, clicks, removals, adds, timerGhosts>>

UserRefresh ==
  /\ clicks < MaxClicks
  /\ clicks' = clicks + 1
  /\ IF ~loaded /\ Listing
       THEN /\ followUp' = TRUE
            /\ slot' = [slot EXCEPT !.fresh = FALSE]
            /\ owed' = TRUE
            /\ UNCHANGED <<endingLists, age>>
       ELSE Reload /\ owed' = (projects # {})
  /\ UNCHANGED <<lists, remote, adding, endingRemotes, shown, asks, removals, adds, timerGhosts>>

Remove(p) ==
  /\ loaded /\ p \in projects /\ removals < MaxRemovals
  /\ removals' = removals + 1
  /\ projects' = projects \ {p} /\ saved' = projects \ {p}
  /\ gone' = gone \cup {p} /\ kept' = kept \ {p}
  /\ adding' = WithRemoved(adding, p)
  /\ slot' = WithRemoved(slot, p)
  /\ owed' = (owed /\ projects' # {})
  /\ UNCHANGED <<lists, remote, ending, age, followUp, loaded, clicks, asks, adds, timerGhosts>>

RemoveAndRead(p) ==
  /\ loaded /\ p \in projects /\ removals < MaxRemovals
  /\ removals' = removals + 1
  /\ projects' = projects \ {p} /\ saved' = saved \ {p}
  /\ gone' = gone \cup {p} /\ kept' = kept \ {p}
  /\ adding' = WithRemoved(adding, p)
  /\ Replace([NoLoad EXCEPT !.on = TRUE, !.fresh = TRUE])
  /\ owed' = (owed /\ projects' # {})
  /\ UNCHANGED <<lists, remote, endingRemotes, loaded, clicks, asks, adds, timerGhosts>>

Add(p) ==
  /\ ~adding.on /\ adds < MaxAdds /\ p \notin projects
  /\ adds' = adds + 1
  /\ saved' = saved \cup {p} /\ gone' = gone \ {p}
  /\ adding' = [NotAdding EXCEPT !.on = TRUE, !.base = saved \cup {p}, !.seen = world]
  /\ UNCHANGED <<lists, slot, remote, ending, age, followUp, loaded, projects, kept, clicks, asks, removals,
                 owed, timerGhosts>>

Added ==
  /\ adding.on
  /\ LET result == Rebased(adding)
         new == result \ projects
     IN /\ projects' = result
        /\ kept' = kept \cup new
        /\ slot' = WithAdded(slot, new)
        /\ saved' = IF adding.removed \cup adding.added # {} THEN result ELSE saved
  /\ list' = adding.seen /\ loaded' = TRUE
  /\ adding' = NotAdding
  /\ UNCHANGED <<world, remoteList, wait, remote, ending, age, followUp, gone, budget, owed, timerGhosts>>

Next ==
  \/ WorldChange \/ FindProjects \/ Read \/ Loaded \/ RemoteRead \/ RemoteDone \/ EndList \/ EndRemote
  \/ Tick \/ Ask \/ UserRefresh \/ Added
  \/ \E p \in Old \cup New : Remove(p) \/ RemoveAndRead(p) \/ Add(p)

Spec ==
  /\ Init /\ [][Next]_vars
  /\ WF_vars(FindProjects) /\ WF_vars(Read) /\ WF_vars(Loaded) /\ WF_vars(RemoteRead) /\ WF_vars(RemoteDone)
  /\ WF_vars(EndList) /\ WF_vars(EndRemote) /\ WF_vars(Tick) /\ WF_vars(Added)

\* The timer never cancels a read and never starts one beside another.
TimerWaits == ~timerCancelled /\ ~timerOverlapped

\* A change is shown after at most this many ticks: the rest of a refresh that
\* had already read, the tick that starts the next one, and that one's length.
\* A click, an asked refresh or a removal that reads may restart a read once
\* more; an added project's read may show the list from before the change again.
BoundedWait ==
  \A v \in Changes : wait[v] <= 2 * Slow + 1 + (clicks + asks + removals) * Slow + adds * (2 * Slow + 1)

\* A refresh that was asked for is always still to come, never lost, until no
\* project is left to read (owed ends there).
AskedIsComing == owed => followUp \/ (slot.on /\ slot.fresh)

\* Nothing waits for an end that will not come.
FollowUpIsTriggered == followUp => Listing

\* No read brings a removed project back, whenever it began and whatever is left.
RemovedStaysRemoved == loaded => projects \cap gone = {}

\* No read drops a project that was already shown or added, nor replaces the
\* launch load's projects by the empty list from before it.
KeptStays == loaded => kept \subseteq projects

\* What the next launch reads agrees with both.
SavedAgrees == loaded /\ ~adding.on => saved \cap gone = {} /\ kept \subseteq saved

Safety ==
  /\ TimerWaits /\ BoundedWait /\ AskedIsComing /\ FollowUpIsTriggered
  /\ RemovedStaysRemoved /\ KeptStays /\ SavedAgrees

ChangeIsShown ==
  \A v \in Changes : (world >= v) ~> ((list >= v /\ remoteList >= v) \/ projects = {})
AskedIsAnswered == owed ~> ~owed
====
