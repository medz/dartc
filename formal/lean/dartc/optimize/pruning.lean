/-
A folded predicate may leave a chain of unused tests and constants.
Read the missing definitions from the emitted MIR. A kept instruction
or transfer must never read one, even across a loop or a recursive call.
-/
import dartc.optimize.bounds

namespace pruning

open mir

abbrev Defs := List (Nat × Op)

def project (k : List Nat) (ds : Defs) :=
  ds.filter fun d => decide (d.1 ∈ k)

def block (k : List Nat) (b : Block) : Block :=
  { b with defs := project k b.defs }

def reads (k xs : List Nat) := xs.all fun i => decide (i ∈ k)

def ready (k : List Nat) (ds : Defs) (t : End) :=
  (ds.all fun (i,o) => if i ∈ k then reads k o.inputs else bounds.pureTest o) &&
    reads k t.inputs

def check (f g : Fn) : Bool :=
  let k := defined g
  decide ((defined f).Nodup ∧ k.Nodup ∧ g = f.map (block k)) &&
    f.all fun b => ready k b.defs b.term

def Same (k : List Nat) (ρ σ : Env) := ∀ x ∈ k, ρ x = σ x

theorem Same.write (h : Same k ρ σ) : Same k (upd ρ x v) (upd σ x v) := by
  intro y m
  simp only [upd, h y m]

theorem Same.enter (h : Same k ρ σ) (ps : List Nat) (vs : List Word) :
    Same k (mir.bind ρ ps vs) (mir.bind σ ps vs) := by
  induction ps generalizing ρ σ vs with
  | nil => exact h
  | cons p ps ih =>
    cases vs with
    | nil => exact h
    | cons v vs => exact ih h.write vs

theorem Same.args (h : Same k ρ σ) (r : reads k xs = true) : xs.map ρ = xs.map σ :=
  List.map_congr_left fun x m => h x (of_decide_eq_true (List.all_eq_true.mp r x m))

theorem lookup {id : Nat} (k : List Nat) (got : find f id = some b) :
    find (f.map (block k)) id = some (block k b) := by
  simp only [find, List.find?_map]
  change Option.map (block k) (find f id) = _
  rw [got]
  rfl

/-- The state includes effects of calls and private storage. A retained
operation can observe only its explicit inputs and that state. -/
structure Effects (step : Semantics S) : Prop where
  uses : ∀ {o ρ σ s v s'}, step o ρ s v s' → o.inputs.map ρ = o.inputs.map σ →
    step o σ s v s'
  pure : ∀ {o ρ s v s'}, bounds.pureTest o = true → step o ρ s v s' → s = s'

theorem simulate (eff : Effects step)
    (all : ∀ b ∈ f, ready k b.defs b.term = true)
    (run : Run f step ρ ds t s r s')
    (ok : ready k ds t = true) (same : Same k ρ σ) :
    Run (f.map (block k)) step σ (project k ds) t s r s' := by
  induction run generalizing σ with
  | @ret ρ v s =>
    have h : ρ v = σ v := same v (by simpa [ready,reads,End.inputs] using ok)
    rw [h]
    exact .ret
  | @jump b blk ρ s r s' args found _ ih =>
    have use := (Bool.and_eq_true_iff.mp ok).2
    have e := same.args (xs := args) use
    apply Run.jump (lookup k found)
    rw [← e]
    exact ih (all blk (find_id found).2) (same.enter _ _)
  | @yes ρ y blk s r s' c ya n na holds found _ ih =>
    simp only [ready,End.inputs,reads,List.all_cons,List.all_append,Bool.and_eq_true,
      decide_eq_true_eq] at ok
    apply Run.yes (by rw [← same c ok.2.1.1]; exact holds) (lookup k found)
    rw [← same.args (xs := ya) ok.2.1.2]
    exact ih (all blk (find_id found).2) (same.enter _ _)
  | @no ρ n blk s r s' c y ya na fails found _ ih =>
    simp only [ready,End.inputs,reads,List.all_cons,List.all_append,Bool.and_eq_true,
      decide_eq_true_eq] at ok
    apply Run.no (by rw [← same c ok.2.1.1]; exact fails) (lookup k found)
    rw [← same.args (xs := na) ok.2.2]
    exact ih (all blk (find_id found).2) (same.enter _ _)
  | @op o ρ s v s₁ x ds t r s' nc does _ ih =>
    simp only [ready,List.all_cons,Bool.and_eq_true] at ok
    have tail : ready k ds t = true := Bool.and_eq_true_iff.mpr ⟨ok.1.2,ok.2⟩
    by_cases h : x ∈ k
    · have use : reads k o.inputs = true := by simpa [h] using ok.1.1
      simp only [project, List.filter_cons, decide_eq_true_eq, h, ↓reduceIte]
      exact .op nc (eff.uses does (same.args use)) (ih tail same.write)
    · have drop : bounds.pureTest o = true := by simpa [h] using ok.1.1
      have eq := eff.pure drop does
      subst s₁
      simp only [project, List.filter_cons, decide_eq_true_eq, h, ↓reduceIte]
      apply ih tail
      intro y m
      rw [upd_other ρ (show y ≠ x from fun e => h (e ▸ m)), same y m]
  | @call blk ρ s v s₁ x ds t r s' args entry _ _ inside rest =>
    simp only [ready,List.all_cons,Bool.and_eq_true] at ok
    have h : x ∈ k := by
      by_cases hx : x ∈ k
      · exact hx
      · simp [hx,bounds.pureTest] at ok
    have use : reads k args = true := by simpa [h,Op.inputs] using ok.1.1
    have head : (f.map (block k)).head? = some (block k blk) := by
      simp [entry]
    simp only [project, List.filter_cons, decide_eq_true_eq, h, ↓reduceIte]
    apply Run.call head _ (rest (Bool.and_eq_true_iff.mpr ⟨ok.1.2,ok.2⟩) same.write)
    rw [← same.args use]
    exact inside (all blk (List.mem_of_mem_head? entry)) (same.enter _ _)

theorem checked (accept : check f g = true) (eff : Effects step)
    (source : Returns f step args s result s') : Returns g step args s result s' := by
  simp only [check, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at accept
  obtain ⟨b, entry, arity, run⟩ := source
  rw [accept.1.2.2]
  refine ⟨block (defined g) b, by simp [entry], arity, ?_⟩
  exact simulate eff accept.2 run (accept.2 b (List.mem_of_mem_head? entry)) (fun _ _ => rfl)

/-- A caller may use zero for an empty context. Independently check the
actual producer and that the target cannot observe the incoming value. -/
def empty (producer : Op) (f : Fn) : Bool :=
  match f.head? with
  | some { params := p :: _, .. } =>
    let k := (defined f).filter (· != p)
    decide (producer = .lit 0 ∧ (defined f).Nodup ∧ f.map (block k) = f) &&
      f.all fun b => ready k b.defs b.term
  | _ => false

theorem empty_checked (ok : empty producer f = true) (eff : Effects step)
    (source : Returns f step (v :: args) s result s') :
    producer = .lit 0 ∧ Returns f step (0 :: args) s result s' := by
  obtain ⟨b, entry, arity, run⟩ := source
  cases b with
  | mk key params ds t =>
    cases params with
    | nil => simp [empty,entry] at ok
    | cons p ps =>
      let k := (defined f).filter (· != p)
      simp only [empty,entry,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true] at ok
      refine ⟨ok.1.1, _, entry, arity, ?_⟩
      have same : Same k (upd (fun _ => 0) p v) (upd (fun _ => 0) p 0) := by
        intro x m
        have ne : x ≠ p := by simpa using (List.mem_filter.mp m).2
        rw [upd_other _ ne, upd_other _ ne]
      have out := simulate eff ok.2 run (ok.2 _ (List.mem_of_mem_head? entry))
        (same.enter ps args)
      have h := congrArg List.head? ok.1.2.2
      rw [List.head?_map,entry,Option.map_some] at h
      have kept := congrArg Block.defs (Option.some.inj h)
      change project k ds = ds at kept
      change Run _ _ _ (project k ds) _ _ _ _ at out
      rw [ok.1.2.2, kept] at out
      exact out

end pruning
