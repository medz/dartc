import dartc.optimize.scalars

/- Independent total calls separated by scalar argument producers and result users. -/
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

def scalar : Op → Bool
  | .lit _ | .add .. => true
  | .other tag _ => (tag % 4 == 0 && tag ≤ 24) || tag % 4 == 1
  | _ => false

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

-- The protocol owns a fresh table of private records. The high limit is
-- zero for an indivisible call. A reduction has an index and optional seed.
structure Job where
  out : Nat
  target : Nat
  args : List Nat
  count : Option Nat
  rangeIndex : Option Nat
  seedIndex : Option Nat

def Job.call (j : Job) := (j.out, direct j.target j.args)

structure Table where
  next : Nat
  width : Nat
  defs : Defs
  reads : Defs

def records (slot : Nat) : List Job → Nat → Nat → Nat → Table
  | [], _, next, width => ⟨next, width, [], []⟩
  | j :: js, i, atJob, width =>
    let args := j.args.zipIdx.filterMap fun (v, k) =>
      if some k == j.rangeIndex || some k == j.seedIndex then none else some v
    let upper := (j.rangeIndex.bind fun k => j.args[k]?).getD (slot + 3)
    let seed := j.seedIndex.bind fun k => j.args[k]?
    let stores := args.zipIdx.map fun (arg, k) => (atJob+4+k, Op.write atJob (4+k) arg)
    let stop := atJob + 4 + args.length
    let guard : Defs := match j.count with
      | none => []
      | some n => [(stop+1, .other 0 [n, slot+2]), (stop+2, .other 8 [width, stop+1])]
    let partialSum := stop+1+guard.length
    let reads : Defs := match seed with
      | none => [(j.out, .read atJob 1)]
      | some v => [(partialSum, .read atJob 1), (j.out, .add v partialSum)]
    let rest := records slot js (i+1) (partialSum + (if seed.isSome then 1 else 0))
      (if j.count.isSome then stop+2 else width)
    { rest with
      defs := [(atJob, .new (4+args.length)), (atJob+1, .other (4*j.target+2) []),
               (atJob+2, .write atJob 0 (atJob+1)), (atJob+3, .write atJob 2 upper)] ++
               stores ++ [(stop, .write slot i atJob)] ++ guard ++ rest.defs
      reads := reads ++ rest.reads }

def emitted (js : List Job) (slot grain : Nat) : Defs :=
  let zero : Defs := if js.all (·.rangeIndex.isSome) then [] else [(slot+3, .lit 0)]
  let t := records slot js 0 (slot+3+zero.length) (slot+1)
  [(slot, .new js.length), (slot+1, .lit (BitVec.ofNat 64 js.length)),
   (slot+2, .lit (BitVec.ofNat 64 grain))] ++ zero ++ t.defs ++
   [(t.next, .other 3 [slot, slot+1, t.width, slot+2])] ++ t.reads

def block (params : List Nat) (ds : Defs) (out : Nat) : Fn := [⟨0, params, ds, .ret out⟩]

-- The only repeat edge must test and decrement the parameter supplied
-- by this argument. An accumulator loop enters its header through a jump.
def counter (fs : List scalars.Fact) (f : scalars.Fact) (entry : Block) (k : Nat) : Bool :=
  f.loop.any fun l =>
    let source := if entry.id == l.header then entry.params[l.index]?
                  else match entry.term with
                    | .jump to args => if to == l.header then args[l.index]? else none
                    | _ => none
    source.isSome && source == entry.params[k]? &&
    (find f.body l.step).any fun step =>
      (scalars.edges fs f step).any fun arc => match arc with
        | .again .. => true
        | _ => false

def eligible (fs : List scalars.Fact) (stack : Nat) (js : List Job) : Bool :=
  scalars.accepts fs && js.all fun j => fs.any fun f =>
    f.name == j.target && f.bound ≤ stack && f.body.head?.any fun entry =>
      entry.params.length == j.args.length && j.rangeIndex.all fun k =>
        counter fs f entry k && j.count.all (fun n => j.args[k]? == some n)

theorem eligible_terminates (ok : eligible fs stack js = true) :
    scalars.Arc.unsafeOp ∉ scalars.graph fs ∧
    WellFounded (scalars.Step (scalars.graph fs)) := by
  have proof := scalars.certified (Bool.and_eq_true _ _ |>.mp ok).1
  exact ⟨proof.1, proof.2.1⟩

def independent (ds : Defs) : Bool :=
  ds.all fun d => ds.all fun e => decide (d.1 ∉ e.2.inputs)

/-- The first split hoists the argument producers. The second defers
    users of a result until all the independent calls have returned. -/
def accepts (fs : List scalars.Fact) (stack : Nat) (js : List Job) (params : List Nat)
    (pre original early rest late post : Defs)
    (out slot grain : Nat) (before after : Fn) : Bool :=
  let calls := js.map Job.call
  split original early rest && split rest calls late && independent calls &&
  bounded slot before && !js.isEmpty && eligible fs stack js &&
  (js.all fun j => (j.rangeIndex.all fun k => k < j.args.length) &&
    (j.seedIndex.all fun k => k < j.args.length && j.rangeIndex.any (· != k)) &&
    j.count.all (fun n => j.args.contains n)) &&
  decide (0 < grain ∧ (defined before).Nodup ∧ (defined after).Nodup ∧
    before = block params (pre ++ original ++ post) out ∧
    after = block params (pre ++ early ++ emitted js slot grain ++ late ++ post) out)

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

/-- All workers read the same input environment. Their results become
    visible in table order, independent of completion order or fallback. -/
def joined (eval : Eval) (snapshot : Env) : Defs → Env → Env
  | [], ρ => ρ
  | (i, op) :: ds, ρ => joined eval snapshot ds (upd ρ i (value eval op snapshot))

theorem simultaneous (eval : Eval) (snapshot ρ : Env)
    (ind : independent ds = true)
    (agree : ∀ d ∈ ds, ∀ i ∈ d.2.inputs, ρ i = snapshot i) :
    run eval ds ρ = joined eval snapshot ds ρ := by
  simp only [independent, List.all_eq_true, decide_eq_true_eq] at ind
  induction ds generalizing ρ with
  | nil => rfl
  | cons d ds ih =>
    obtain ⟨i, op⟩ := d
    have same : value eval op ρ = value eval op snapshot := by
      unfold value
      rw [List.map_congr_left (agree (i, op) (by simp))]
    rw [run, joined, same]
    refine ih _ ?_ (fun e he d hd =>
      ind e (List.mem_cons_of_mem _ he) d (List.mem_cons_of_mem _ hd))
    intro e he x hx
    have ne : x ≠ i := by
      rintro rfl
      exact ind _ (List.mem_cons_self ..) _ (List.mem_cons_of_mem _ he) hx
    rw [upd_other _ ne]
    exact agree _ (List.mem_cons_of_mem _ he) x hx

theorem accepted_group
    (ok : accepts fs stack js params pre original early rest late post out slot grain before after = true)
    (eval : Eval) (ρ : Env) :
    WellFounded (scalars.Step (scalars.graph fs)) ∧
    before = block params (pre ++ original ++ post) out ∧
    after = block params (pre ++ early ++ emitted js slot grain ++ late ++ post) out ∧
    run eval original ρ = run eval late
      (joined eval (run eval early ρ) (js.map Job.call) (run eval early ρ)) := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨⟨⟨⟨⟨⟨⟨h, g⟩, ind⟩, _⟩, _⟩, group⟩, _⟩, _, _, _, old, new⟩ := ok
  refine ⟨(eligible_terminates group).2, old, new, ?_⟩
  rw [split_sound eval _ h, split_sound eval _ g]
  exact congrArg (run eval late) (simultaneous eval _ _ ind (fun _ _ _ _ => rfl))

end parallel
