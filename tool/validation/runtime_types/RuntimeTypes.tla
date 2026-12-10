----------------------------- MODULE RuntimeTypes -----------------------------
EXTENDS Integers, Sequences

CONSTANTS Values, Targets, Observed
VARIABLES v, t

ElementSubtype(a, b) ==
    \/ a = b \/ a = "Never" \/ b = "Object?"
    \/ a = "int" /\ b \in {"num", "int?"}
    \/ a \in {"int", "num", "String", "List<int>"} /\ b = "Object"
    \/ a = "List<int>" /\ b = "List<num>"

Member(value, target) ==
    IF value.kind = "null" THEN target.nullable \/ target.kind = "null"
    ELSE CASE target.kind = "object" -> TRUE
           [] target.kind = "list" ->
                value.kind = "list" /\ ElementSubtype(value.arg, target.arg)
           [] target.kind = "record" ->
                value.kind = "record" /\ value.arg = target.arg
           [] OTHER -> FALSE

Payload(value, target) ==
    IF value.kind = "null" THEN 7
    ELSE IF target.kind \in {"list", "record"} THEN value.n ELSE 42

Expected(value, target) ==
    IF Member(value, target) THEN 1000 + Payload(value, target) ELSE 99

Init == v = 0 /\ t = 0
Next == IF v = 0 THEN v' \in 1..Len(Values) /\ t' \in 1..Len(Targets)
        ELSE UNCHANGED <<v, t>>
Agrees == v = 0 \/ Observed[v][t] = Expected(Values[v], Targets[t])
=============================================================================
