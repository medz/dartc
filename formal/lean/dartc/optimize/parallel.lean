import dartc.optimize.scalars

/- Two independent total calls, with a stretch of scalar definitions between them.
   The start and finish services communicate through fresh private cells. Their
   protocol is checked separately on the emitted LIR. -/
namespace parallel
open mir

abbrev Defs := List (Nat × Op)
abbrev Eval := Op → List Word → Word

def value (eval : Eval) (op : Op) (ρ : Env) := eval op (op.inputs.map ρ)

def run (eval : Eval) : Defs → Env → Env
  | [], ρ => ρ
  | (x, op) :: ds, ρ => run eval ds (upd ρ x (value eval op ρ))

-- Calls and entry addresses use disjoint encodings of the callee's identity.
def direct (target : Nat) (args : List Nat) : Op := .other (4 * target + 1) args

structure Pair where
  x : Nat
  f : Nat
  xs : List Nat
  between : Defs
  y : Nat
  g : Nat
  ys : List Nat

def scalar : Op → Bool
  | .lit _ | .add .. => true
  | .other tag _ => (tag % 4 == 0 && tag ≤ 24) || tag % 4 == 1
  | _ => false

def independent (p : Pair) : Bool :=
  decide (p.x ≠ p.y ∧ p.x ∉ p.ys) &&
  p.between.all fun d =>
    scalar d.2 && decide (p.x ∉ d.2.inputs ∧ d.1 ≠ p.x ∧ d.1 ∉ p.xs)

def right (p : Pair) := (p.y, direct p.g p.ys)

def original (p : Pair) (middle : Defs) : Defs :=
  (p.x, direct p.f p.xs) :: (middle ++ [right p])

-- Only a total definition that commutes with everything it crosses can
-- move past the join. In particular the second call cannot consume it.
def free (d : Nat × Op) (early : Defs) : Bool :=
  scalar d.2 && early.all fun e =>
    decide (d.1 ∉ e.2.inputs ∧ e.1 ≠ d.1 ∧ e.1 ∉ d.2.inputs)

def split : Defs → Defs → Defs → Bool
  | [], early, late => early.isEmpty && late.isEmpty
  | d :: ds, early, late =>
      if early.head? == some d then split ds early.tail late
      else late.head? == some d && free d early && split ds early late.tail

-- The guard only chooses the execution order. It cannot supply a result.
def guard (limit i : Nat) : List Nat → Defs
  | [] => [(i, .lit 0)]
  | [n] => [(i, .lit (BitVec.ofNat 64 limit)), (i+1, .other 0 [n, i])]
  | [n, m] => [(i, .lit (BitVec.ofNat 64 limit)), (i+1, .other 0 [n, i]),
               (i+2, .other 0 [m, i]), (i+3, .add (i+1) (i+2))]
  | _ => []

def emitted (p : Pair) (slot limit : Nat) (tests : List Nat) : Defs :=
  let stores := p.xs.zipIdx.map fun (arg, i) => (slot+i+1, Op.write slot (i+1) arg)
  let entry := slot + stores.length + 1
  let check := guard limit (entry+1) tests
  let status := entry + check.length + 1
  p.between ++ [(slot, .new (max 2 (p.xs.length+1)))] ++ stores ++
    [(entry, .other (4*p.f+2) [])] ++ check ++
    [(status, .other 3 [slot, entry, status-1]),
     (p.y, direct p.g p.ys), (p.x, .other 7 [slot, status])]

def block (params : List Nat) (ds : Defs) (out : Nat) : Fn := [⟨0, params, ds, .ret out⟩]

def eligible (fs : List scalars.Fact) (stack : Nat) (p : Pair) : Bool :=
  let fits := fun name arity => fs.any fun f =>
    f.name == name && f.bound ≤ stack && f.body.head?.any (·.params.length == arity)
  scalars.accepts fs && fits p.f p.xs.length && fits p.g p.ys.length

theorem eligible_terminates (ok : eligible fs stack p = true) :
    scalars.Arc.unsafeOp ∉ scalars.graph fs ∧
    WellFounded (scalars.Step (scalars.graph fs)) := by
  simp only [eligible, Bool.and_eq_true] at ok
  have proof := scalars.certified ok.1.1
  exact ⟨proof.1, proof.2.1⟩

def accepts (p : Pair) (params : List Nat) (pre middle late post : Defs) (out slot limit : Nat)
    (tests : List Nat) (before after : Fn) : Bool :=
  independent p && split (middle ++ [right p]) (p.between ++ [right p]) late &&
  bounded slot before &&
  decide (tests.length ≤ 2 ∧ (∀ t ∈ tests, t < slot ∧ t ≠ p.x ∧ t ≠ p.y) ∧
    (defined before).Nodup ∧ (defined after).Nodup ∧
    before = block params (pre ++ original p middle ++ post) out ∧
    after = block params (pre ++ emitted p slot limit tests ++ late ++ post) out)

theorem input (eval : Eval) (h : x ∉ op.inputs) :
    value eval op (upd ρ x v) = value eval op ρ := by
  unfold value
  congr 1
  apply List.map_congr_left
  intro i hi
  exact upd_other ρ (by rintro rfl; contradiction)

theorem commute (ne : x ≠ y) (ρ : Env) (a b : Word) :
    upd (upd ρ x a) y b = upd (upd ρ y b) x a := by
  funext k
  by_cases h : k = x
  · subst k; simp [upd, ne]
  · simp [upd, h]

theorem move (eval : Eval) (ds : Defs) (ρ : Env)
    (h : ∀ d ∈ ds, x ∉ d.2.inputs ∧ d.1 ≠ x) :
    run eval ds (upd ρ x v) = upd (run eval ds ρ) x v := by
  induction ds generalizing ρ with
  | nil => rfl
  | cons d ds ih =>
    obtain ⟨i, op⟩ := d
    obtain ⟨unused, ne⟩ := h (i, op) (by simp)
    simp only [run, input eval unused, commute (Ne.symm ne)]
    exact ih _ (fun d hd => h d (List.mem_cons_of_mem _ hd))

theorem retained (eval : Eval) (ds : Defs) (ρ : Env)
    (h : ∀ d ∈ ds, d.1 ≠ x) : run eval ds ρ x = ρ x := by
  induction ds generalizing ρ with
  | nil => rfl
  | cons d ds ih =>
    obtain ⟨i, op⟩ := d
    rw [run, ih _ (fun d hd => h d (List.mem_cons_of_mem _ hd))]
    exact upd_other ρ (Ne.symm (h (i, op) (by simp)))

theorem defer (eval : Eval) (ρ : Env) (h : free d early = true) :
    run eval early (upd ρ d.1 (value eval d.2 ρ)) =
      upd (run eval early ρ) d.1 (value eval d.2 (run eval early ρ)) := by
  simp only [free, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at h
  rw [move eval early ρ (fun e he => ⟨(h.2 e he).1, (h.2 e he).2.1⟩)]
  congr 1
  unfold value
  congr 1
  apply List.map_congr_left
  intro i hi
  symm
  apply retained
  intro e he eq
  exact (h.2 e he).2.2 (eq.symm ▸ hi)

theorem split_sound (eval : Eval) (ρ : Env) (h : split ds early late = true) :
    run eval ds ρ = run eval late (run eval early ρ) := by
  induction ds generalizing ρ early late with
  | nil =>
    cases early <;> cases late <;> simp_all [split, run]
  | cons d ds ih =>
    rw [split] at h
    split at h
    · rename_i eq
      cases early with
      | nil => contradiction
      | cons e rest =>
        simp only [List.head?_cons, beq_iff_eq, Option.some.injEq] at eq
        subst e
        exact ih _ h
    · simp only [Bool.and_eq_true, beq_iff_eq] at h
      obtain ⟨⟨eq, can⟩, tail⟩ := h
      cases late with
      | nil => contradiction
      | cons e rest =>
        simp only [List.head?_cons, Option.some.injEq] at eq
        subst e
        rw [run, ih _ tail, defer eval ρ can]
        rfl

/-- What the private result and the caller make visible at the join.
    A failed start has already run the first call on the caller. -/
def joined (eval : Eval) (p : Pair) (ρ : Env) (started : Bool) : Env :=
  let σ := run eval p.between ρ
  let a := value eval (direct p.f p.xs) σ
  let b := value eval (direct p.g p.ys) σ
  if started then upd (upd σ p.y b) p.x a else upd (upd σ p.x a) p.y b

theorem accepted_pair
    (ok : accepts p params pre middle late post out slot limit tests before after = true)
    (eval : Eval) (ρ : Env) (started : Bool) :
    before = block params (pre ++ original p middle ++ post) out ∧
    after = block params (pre ++ emitted p slot limit tests ++ late ++ post) out ∧
    run eval (original p middle) ρ = run eval late (joined eval p ρ started) := by
  simp only [accepts, independent, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at ok
  obtain ⟨⟨⟨⟨⟨ne, unusedY⟩, mid⟩, sep⟩, _⟩, _, _, _, _, old, new⟩ := ok
  refine ⟨old, new, ?_⟩
  rw [original, run, split_sound eval _ sep]
  apply congrArg (run eval late)
  have keep : value eval (direct p.f p.xs) (run eval p.between ρ) =
      value eval (direct p.f p.xs) ρ := by
    unfold value
    congr 1
    apply List.map_congr_left
    intro i hi
    apply retained
    intro d hd e
    exact (mid d hd).2.2.2 (e.symm ▸ hi)
  have shift : ∀ d ∈ p.between, p.x ∉ d.2.inputs ∧ d.1 ≠ p.x :=
    fun d hd => ⟨(mid d hd).2.1, (mid d hd).2.2.1⟩
  have app (ds es : Defs) (σ : Env) :
      run eval (ds ++ es) σ = run eval es (run eval ds σ) := by
    induction ds generalizing σ with
    | nil => rfl
    | cons d _ ih => cases d; simp only [List.cons_append, run, ih]
  have unused : p.x ∉ (direct p.g p.ys).inputs := unusedY
  simp only [right, app, run, move eval _ _ shift, input eval unused,
    joined, keep]
  cases started
  · rfl
  · exact commute ne _ _ _

end parallel
