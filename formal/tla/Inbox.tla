------------------------------ MODULE Inbox ------------------------------
EXTENDS Naturals, Sequences, FiniteSets

CONSTANT Mutation
Senders == {1, 2}
Native == 1
VARIABLES phase, registry, box, pc, queue, bell, pipe, batch, owner
vars == <<phase, registry, box, pc, queue, bell, pipe, batch, owner>>

Init == /\ phase = "new" /\ registry = 0 /\ box = 0
        /\ pc = [s \in Senders |-> "start"]
        /\ queue = <<>> /\ bell = FALSE /\ pipe = 0 /\ batch = <<>>
        /\ owner = [s \in Senders |-> "sender"]

Register == /\ phase = "new" /\ phase' = "open"
            /\ UNCHANGED <<registry, box, pc, queue, bell, pipe, batch, owner>>

Lookup(s) ==
  /\ pc[s] = "start" /\ phase # "new" /\ registry = 0
  /\ IF phase = "open"
     THEN /\ registry' = s /\ pc' = [pc EXCEPT ![s] = "admitted"]
          /\ UNCHANGED owner
     ELSE /\ UNCHANGED registry /\ pc' = [pc EXCEPT ![s] = "done"]
          /\ owner' = [owner EXCEPT ![s] = "returned"]
  /\ UNCHANGED <<phase, box, queue, bell, pipe, batch>>

Take(s) ==
  /\ pc[s] = IF Mutation = "lockOrder" /\ s # Native THEN "gap" ELSE "admitted"
  /\ box = 0 /\ box' = s /\ pc' = [pc EXCEPT ![s] = "locked"]
  /\ UNCHANGED <<phase, registry, queue, bell, pipe, batch, owner>>

UnlockRegistry(s) ==
  /\ registry = s
  /\ CASE s = Native -> /\ pc[s] = "posted" /\ pc' = [pc EXCEPT ![s] = "done"]
       [] Mutation = "lockOrder" /\ s # Native ->
            /\ pc[s] = "admitted" /\ pc' = [pc EXCEPT ![s] = "gap"]
       [] OTHER -> /\ pc[s] = "locked" /\ UNCHANGED pc
  /\ registry' = 0 /\ UNCHANGED <<phase, box, queue, bell, pipe, batch, owner>>

Enqueue(s) ==
  /\ pc[s] = "locked" /\ (registry = s) = (s = Native) /\ box = s
  /\ queue' = Append(queue, s)
  /\ IF bell THEN UNCHANGED <<bell, pipe>>
     ELSE \/ /\ bell' = TRUE /\ pipe' = pipe + 1
          \/ /\ bell' = (Mutation = "failedWake") /\ pipe' = pipe
  /\ owner' = [owner EXCEPT ![s] = "queue"]
  /\ box' = 0 /\ pc' = [pc EXCEPT ![s] = IF s = Native THEN "posted" ELSE "done"]
  /\ UNCHANGED <<phase, registry, batch>>

Send(s) == Lookup(s) \/ Take(s) \/ UnlockRegistry(s) \/ Enqueue(s)
In(q) == {q[i] : i \in 1..Len(q)}

Receive ==
  /\ phase = "open" /\ box = 0 /\ queue # <<>>
  /\ owner' = [s \in Senders |-> IF s \in In(queue) THEN "receiver" ELSE owner[s]]
  /\ queue' = <<>> /\ bell' = FALSE /\ pipe' = IF bell THEN pipe - 1 ELSE pipe
  /\ UNCHANGED <<phase, registry, box, pc, batch>>

Withdraw == /\ phase = "open" /\ registry = 0 /\ phase' = "withdrawn"
            /\ UNCHANGED <<registry, box, pc, queue, bell, pipe, batch, owner>>

Drain ==
  /\ phase = "withdrawn" /\ box = 0 /\ phase' = "retired"
  /\ batch' = queue /\ queue' = <<>> /\ bell' = FALSE /\ pipe' = 0
  /\ owner' = [s \in Senders |-> IF s \in In(queue) THEN "closer" ELSE owner[s]]
  /\ UNCHANGED <<registry, box, pc>>

Release ==
  /\ phase = "retired" /\ batch # <<>>
  /\ owner' = IF Mutation = "omitRelease" /\ Head(batch) = Native THEN owner
               ELSE [owner EXCEPT ![Head(batch)] = "released"]
  /\ batch' = Tail(batch) /\ UNCHANGED <<phase, registry, box, pc, queue, bell, pipe>>

Finish == /\ phase = "retired" /\ batch = <<>> /\ phase' = "closed"
          /\ UNCHANGED <<registry, box, pc, queue, bell, pipe, batch, owner>>

Close == Withdraw \/ Drain \/ Release \/ Finish
Terminal == phase = "closed" /\ \A s \in Senders : pc[s] = "done"
Next == Register \/ (\E s \in Senders : Send(s)) \/ Receive \/ Close
        \/ (Terminal /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Register) /\ WF_vars(Drain \/ Release \/ Finish)
        /\ WF_vars(bell /\ Receive) /\ (\A s \in Senders : WF_vars(Send(s)))

Drained == phase \in {"retired", "closed"} =>
           /\ box = 0 /\ registry = 0 /\ \A s \in Senders : pc[s] \in {"start", "done"}
Ownership == /\ Cardinality(In(queue)) = Len(queue)
             /\ Cardinality(In(batch)) = Len(batch)
             /\ \A s \in Senders :
                 /\ (s \in In(queue)) = (owner[s] = "queue")
                 /\ (s \in In(batch)) = (owner[s] = "closer")
                 /\ (pc[s] \notin {"done", "posted"}) = (owner[s] = "sender")
Wake == /\ pipe \in 0..1 /\ bell = (pipe = 1) /\ (queue = <<>> => ~bell)
Progress == /\ (phase = "withdrawn" ~> Terminal)
            /\ \A s \in Senders : (pc[s] = "start" ~> pc[s] = "done")
            /\ \A s \in Senders : ((bell /\ s \in In(queue)) ~> (owner[s] \in {"receiver","released"}))
=============================================================================
