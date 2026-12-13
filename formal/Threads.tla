------------------------------- MODULE Threads ------------------------------
EXTENDS Naturals, Sequences, Traces

\* Caller and worker traces come from the emitted LIR. The only synchronization
\* is publication at create and the wait for thread exit inside a successful join.
VARIABLES mode, arity, caller, worker, seen, safe

Init == \E run \in Runs :
          /\ mode = run.mode /\ arity = run.arity
          /\ caller = run.caller /\ worker = run.worker
          /\ seen = {} /\ safe = TRUE

Spawned == "create" \in seen
Returned == "return" \in seen
Done == caller = <<>> /\ worker = <<>>

Allowed(e, child) ==
  /\ e \notin seen
  /\ CASE e = "create"  -> mode \in {"success", "broken"}
       [] e = "failure" -> mode = "failure"
       [] e = "first"   -> child = Spawned /\ (Spawned \/ "second" \notin seen)
       [] e = "publish" -> "first" \in seen /\ "read" \notin seen
       [] e = "return"  -> "publish" \in seen
       [] e = "second"  -> Spawned \/ Returned
       [] e = "handle"  -> Spawned /\ "second" \in seen
       [] e = "join"    -> "handle" \in seen /\ Returned
       [] e = "broken"  -> "handle" \in seen /\ mode = "broken"
       [] e = "abort"   -> "broken" \in seen
       [] e = "read"    -> /\ "second" \in seen /\ Returned
                            /\ (Spawned => "join" \in seen)
       [] OTHER -> FALSE

Step(e, child) ==
  /\ UNCHANGED <<mode, arity>>
  /\ seen' = seen \cup {e}
  /\ safe' = (safe /\ Allowed(e, child))
  /\ IF child THEN /\ worker' = Tail(worker) /\ UNCHANGED caller
              ELSE /\ caller' = Tail(caller) /\ UNCHANGED worker

Next ==
  \/ /\ caller # <<>> /\ (Head(caller) = "join" => Returned)
     /\ Step(Head(caller), FALSE)
  \/ /\ Spawned /\ worker # <<>> /\ Step(Head(worker), TRUE)
  \/ /\ Done /\ UNCHANGED <<mode, arity, caller, worker, seen, safe>>

Correct == safe /\ (Done =>
    /\ ("failure" \in seen) = (mode = "failure")
    /\ "second" \in seen
    /\ IF mode = "broken" THEN "abort" \in seen /\ "read" \notin seen
                         ELSE "read" \in seen /\ "abort" \notin seen)
=============================================================================
