------------------------------- MODULE Threads ------------------------------
EXTENDS Naturals, Sequences, FiniteSets, Traces

\* A mutex protects claim and commit. Computation happens between them.
\* Explore every distribution of the observed claims, including delayed
\* workers and the caller taking all the work before a worker wakes.
VARIABLES run, next, working, pending, results, waiting, read, stopped, joined, aborted

Team == 0..run.workers
Jobs == 1..Len(run.claims)
Busy == {t \in Team : working[t] # 0}
InFlight == {working[t] : t \in Busy}
Finished == aborted \/ (read /\ run.failed = 0 /\ joined = run.workers)

Init ==
  /\ run \in Runs
  /\ next = 1 /\ working = [t \in Team |-> 0] /\ pending = 0
  /\ results = {} /\ waiting = FALSE /\ read = FALSE
  /\ stopped = {} /\ joined = 0 /\ aborted = FALSE

Claim(t) ==
  /\ t \notin Busy /\ next \in Jobs /\ (next = 1 => t = 0)
  /\ working' = [working EXCEPT ![t] = next]
  /\ next' = next + 1 /\ pending' = pending + 1
  /\ UNCHANGED <<run, results, waiting, read, stopped, joined, aborted>>

Commit(t) ==
  /\ t \in Busy
  /\ working' = [working EXCEPT ![t] = 0]
  /\ results' = results \cup {working[t]} /\ pending' = pending - 1
  /\ waiting' = (waiting /\ pending' # 0)
  /\ UNCHANGED <<run, next, read, stopped, joined, aborted>>

Check ==
  /\ 0 \notin Busy /\ next \notin Jobs /\ ~waiting /\ ~read
  /\ waiting' = (pending # 0) /\ read' = (pending = 0)
  /\ UNCHANGED <<run, next, working, pending, results, stopped, joined, aborted>>

Retire(t) ==
  /\ read /\ t # 0 /\ t \notin stopped
  /\ stopped' = stopped \cup {t}
  /\ UNCHANGED <<run, next, working, pending, results, waiting, read, joined, aborted>>

Join ==
  /\ read /\ joined < Len(run.joins) /\ run.joins[joined+1] \in stopped
  /\ joined' = joined + 1
  /\ UNCHANGED <<run, next, working, pending, results, waiting, read, stopped, aborted>>

\* A failed join does not guarantee that its worker exited.
Abort ==
  /\ read /\ run.failed # 0 /\ joined = Len(run.joins)
  /\ aborted' = TRUE
  /\ UNCHANGED <<run, next, working, pending, results, waiting, read, stopped, joined>>

Next ==
  IF Finished THEN UNCHANGED <<run, next, working, pending, results, waiting,
                               read, stopped, joined, aborted>>
  ELSE \/ Check \/ Join \/ Abort
       \/ \E t \in Team : Claim(t) \/ Commit(t) \/ Retire(t)

Correct ==
  /\ Head(run.claims) = 0 /\ \A i \in Jobs : run.claims[i] \in Team
  /\ \A i \in 1..Len(run.joins) : run.joins[i] + i = run.workers + 1
  /\ pending = Cardinality(Busy) /\ pending = Cardinality(InFlight)
  /\ results \cap InFlight = {} /\ results \cup InFlight = 1..(next-1)
  /\ (waiting => pending # 0 /\ 0 \notin Busy)
  /\ (read => results = Jobs /\ Busy = {})
  /\ run.failed + Len(run.joins) = run.workers
  /\ (aborted => read /\ run.failed # 0 /\ joined = Len(run.joins))
  /\ (Finished /\ ~aborted => joined = run.workers /\ stopped = Team \ {0})
=============================================================================
