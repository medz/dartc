import dartc.optimize.blocks

namespace scopes
open mir

/-- A site records the two words captured at attach, even if they equal
the words captured at another site. -/
structure Claim where
  site : Nat
  callback : Nat
  token : Nat
  keyed : Bool
  deriving DecidableEq, Repr

-- All keyed entries here have one owner and the same fresh key. A detach
-- cannot affect registrations from outside the current invocation.
inductive Action where
  | publish (item : Claim)
  | detach
  deriving DecidableEq, Repr

def unkeyed (items : List Claim) := items.filter fun c => !c.keyed

/-- A registry processes one request at a time, in program order. -/
def live : List Action → List Claim → List Claim
  | [], old => old
  | .publish item :: es, old => live es (old ++ [item])
  | .detach :: es, old => live es (unkeyed old)

/-- Determine the obligations at the exit by walking backwards. -/
def plan : List Action → Bool × List Claim
  | [] => (false, [])
  | .detach :: es => (true, (plan es).2)
  | .publish c :: es =>
    let (cancel, tail) := plan es
    (cancel, if cancel && c.keyed then tail else c :: tail)

theorem exact_plan (es : List Action) (old : List Claim) :
    live es old =
      (if (plan es).1 then unkeyed old else old) ++ (plan es).2 := by
  induction es generalizing old with
  | nil => simp [live, plan]
  | cons x xs ih =>
    cases x with
    | detach =>
      rw [live, ih]
      cases (plan xs).1 <;> simp [plan, unkeyed, List.filter_filter]
    | publish c =>
      rw [live, ih]
      cases h : plan xs with
      | mk cancels tail =>
        cases cancels <;> cases k : c.keyed <;>
          simp [plan, h, unkeyed, k, List.filter_append]

abbrev D := Nat × Op
def release (c : Claim) : D := (c.site, .other 7 [c.callback, c.token])

theorem deliveries (es : List Action) :
    (plan es).2.map release = (live es []).map release := by
  rw [exact_plan]
  simp [unkeyed]

-- The target is kept alive at each safepoint in the scope. There cannot
-- be a delivery from this registration set before the ordinary exit.
def reclaim (reachable : Bool) (pending : List Claim) : List D :=
  if reachable then [] else pending.map release

theorem no_early (es : List Action) (incoming : List Claim) :
    reclaim true (live es incoming) = [] := rfl

/- In MIR, 1 is null, 2 a lexical use, 3 the constructor supplied below,
   4 publication, 5 accounting, 6 detach, 7 an indirect call, 8 an exit,
   9 a fresh six-word registration. Scalar stores start at 10. Reference
   stores are .write and must retain their barrier. -/
def atId (ds : List D) (id : Nat) := (ds.find? (·.1 == id)).map (·.2)
def isOp (ds : List D) (id : Nat) (op : Op) := decide (atId ds id = some op)

def freshFields (ds : List D) (id : Nat) : Option Nat := do
  let .new fields ← atId ds id | none
  return fields

def constructor (fields : Nat) : Fn → Bool
  | [⟨_, self::_, ds, .ret r⟩] =>
    isOp ds r (.other 1 []) && ds.all fun (_, op) => match op with
      | .other 1 [] | .other 2 [_] => true
      | .other tag [x,v] => x == self && v != self && 10 ≤ tag && tag < 10 + fields
      | _ => false
  | _ => false

structure Edit where
  event : Action
  removed : List Nat

def publication (ds : List D) (target owner site record : Nat) : Option Edit := do
  let (l,r) := ds.span fun d => d.1 != site
  let (w5,.other 15 [r5,bytes])::(w4,.other 14 [r4,addr])::
      (w3,.other 13 [r3,cb])::(w2,.write r2 2 o)::(w1,.write r1 1 k)::
      (w0,.write r0 0 t)::(fresh,.other 9 [])::_ := l.reverse | none
  guard ([fresh,r0,r1,r2,r3,r4,r5].all (· == record))
  guard (t == target && o == owner && isOp ds cb (.read owner 0))
  guard (k == target || isOp ds k (.other 1 []))
  let some (.lit amount) := atId ds bytes | none
  guard (amount.toInt ≥ 0)
  let charged ← match r with
    | _::(id,.other 5 [n])::_ => if bytes == n then some [id] else none
    | _ => if amount == 0 then some [] else none
  return ⟨.publish ⟨site, cb, addr, k == target⟩, [fresh,w0,w1,w2,w3,w4,w5,site] ++ charged⟩

def edit (ds : List D) (t o : Nat) : D → Option Edit
  | (id,.other 4 [r]) => publication ds t o id r
  | (id,.other 6 [owner,key,mode]) =>
    if owner == o && key == t && isOp ds mode (.lit 0) then
      some ⟨.detach,[id]⟩
    else none
  | _ => none

def relevant : D → Bool
  | (_,.other 4 _) | (_,.other 6 _) => true
  | _ => false

def onlyPrivate (t fields : Nat) (op : Op) : Bool :=
  !op.inputs.contains t || match op with
  | .read _ index => index < fields
  | .other 2 [_] => true
  | .other 3 (x::args) => x == t && !args.contains t
  | _ => false

def avoids (entry : Nat) : End → Bool
  | .ret _ => true
  | .jump b _ => b != entry
  | .branch _ y _ n _ => y != entry && n != entry

def lexical (t : Nat) : List D → Bool
  | (_, .other 1 []) :: rest => lexical t rest
  | (_, .other 2 [x]) :: rest => (t == x) || lexical t rest
  | _ => false

def keeps (t : Nat) (b : Block) : Bool :=
  match b.term with
  | .ret _ => lexical t b.defs.reverse
  | _ => false

def ordinary (t fields entry : Nat) (hidden : List Nat) (b : Block) : Bool :=
  avoids entry b.term && !b.term.inputs.contains t &&
  !(b.term.inputs.any hidden.contains) && b.defs.all fun (_, op) =>
    onlyPrivate t fields op && !(op.inputs.any hidden.contains) &&
      match op with
      | .other 8 _ => false
      | _ => true

def inspect (f ctor : Fn) (t o : Nat) : Option (Fn × List Action) := do
  let entry::tail := f | none
  let fields ← freshFields entry.defs t
  guard (o != t && constructor fields ctor && (defined ctor).Nodup)
  guard ((defined f).Nodup && (f.map (·.id)).Nodup)
  let edits ← (entry.defs.filter relevant).mapM (edit entry.defs t o)
  let hidden := edits.flatMap (·.removed)
  let log := edits.map (·.event)
  guard (log.any fun a => match a with | .publish _ => true | _ => false)
  let plain := {entry with defs := entry.defs.filter fun d => !hidden.contains d.1} :: tail
  guard (plain.all (ordinary t fields entry.id hidden))
  let [exit] := plain.filter (fun b => match b.term with | .ret _ => true | _ => false) | none
  guard (keeps t exit)
  guard (log.all fun a => match a with
    | .detach => true
    | .publish c => !(release c).2.inputs.any fun x => x == t || hidden.contains x)
  return (plain, log)

def finishAt (scheduled : List D) (b : Block) : Block :=
  match b.term with
  | .ret _ => {b with defs := b.defs ++ scheduled}
  | _ => b

def safe (x : Nat) (claims : List Claim) : Bool :=
  claims.all fun c => x != c.site &&
    claims.all fun d => c.callback != d.site && c.token != d.site

def protects (plain : Fn) (due : List Claim) : Bool :=
  plain.all fun b => match b.term with
  | .ret r => safe r due
  | _ => true

def accepts (f g ctor : Fn) (t o : Nat) : Bool :=
  match inspect f ctor t o with
  | none => false
  | some (plain, log) =>
    let due := (plan log).2
    decide ((defined g).Nodup ∧ g = plain.map (finishAt (due.map release))) &&
      protects plain due

/-- An arbitrary effect of each callback with exactly the captured operands.
Each step starts in the final environment of the body, with the previous
callback's state. No assumption of commutativity or idempotence. -/
inductive Calls (step : Semantics S) (ρ : Env) : List Claim → S → S → Prop
  | nil : Calls step ρ [] s s
  | cons (invoke : step (release c).2 ρ s v s₁)
         (next : Calls step ρ cs s₁ s') : Calls step ρ (c :: cs) s s'

def untouched (x : Nat) (cs : List Claim) (ρ η : Env) : Prop :=
  η x = ρ x ∧ ∀ c ∈ cs, η c.callback = ρ c.callback ∧ η c.token = ρ c.token

theorem drain {step : Semantics S} (loc : Local step)
    (ok : safe x cs = true) (same : untouched x cs ρ η) (calls : Calls step ρ cs s s') :
    Run g step η (cs.map release) (.ret x) s (ρ x) s' := by
  induction calls generalizing η with
  | nil => simpa only [List.map_nil, ← same.1] using
      (Run.ret (f := g) (step := step) (ρ := η) (v := x))
  | @cons c s v mid cs out step₁ _ ih =>
    have h := ok
    simp only [safe, List.all_eq_true, Bool.and_eq_true, bne_iff_ne] at h
    have head := same.2 c (by simp)
    apply Run.op (o := (release c).2) (v := v) (s₁ := mid) rfl
    · apply loc _ _ _ _ _ _ rfl step₁
      intro y hy
      simp only [release, Op.inputs, List.mem_cons, List.not_mem_nil, or_false] at hy
      rcases hy with rfl | rfl
      · exact head.1.symm
      · exact head.2.symm
    · apply ih
      · simp only [safe, List.all_eq_true, Bool.and_eq_true, bne_iff_ne]
        intro d hd
        have v := h d (by simp [hd])
        exact ⟨v.1, fun e he => v.2 e (by simp [he])⟩
      · constructor
        · rw [upd_other _ (h c (by simp)).1, same.1]
        · intro d hd
          have q := (h d (by simp [hd])).2 c (by simp)
          rw [upd_other _ q.1, upd_other _ q.2]
          exact same.2 d (by simp [hd])

theorem due_eq (log : List Action) : (plan log).2 = live log [] := by
  rw [exact_plan]
  simp [unkeyed]

theorem sound (ok : accepts f g ctor t o = true) :
    ∃ plain log, inspect f ctor t o = some (plain,log) ∧ (defined g).Nodup ∧
      g = plain.map (finishAt (reclaim false (live log []))) ∧
      protects plain (live log []) = true := by
  unfold accepts at ok
  split at ok
  · contradiction
  · rename_i plain log eq
    simp only [Bool.and_eq_true, decide_eq_true_eq, due_eq] at ok
    exact ⟨plain, log, eq, ok.1.1, ok.1.2, ok.2⟩

end scopes
