import dartc.optimize.blocks

namespace leaf

open mir

-- Straight-line scalar code with immutable field reads. The heap stays
-- fixed throughout the call and the continuation.
inductive Term where
  | input (i : Nat)
  | read (obj : Term) (field : Nat)
  | add (x y : Term)
  | mul (x y : Term)
  deriving DecidableEq

structure Ops (α : Type) where
  read : α → Nat → α
  add : α → α → α
  mul : α → α → α

def symbolic : Ops Term := ⟨.read, .add, .mul⟩
def concrete (heap : Word → Nat → Word) : Ops Word := ⟨heap, (· + ·), (· * ·)⟩

def eval (heap : Word → Nat → Word) (ρ : Env) : Term → Word
  | .input i => ρ i
  | .read x i => heap (eval heap ρ x) i
  | .add x y => eval heap ρ x + eval heap ρ y
  | .mul x y => eval heap ρ x * eval heap ρ y

abbrev Defs := List (Nat × Op)

def put (σ : Nat → α) (i : Nat) (v : α) := fun j => if j = i then v else σ j

-- A record is an immutable sequence of fields. Under SSA each field's
-- definition is unchanged between construction and projection.
abbrev Records := List (Nat × List Nat)

def execute (ops : Ops α) (ret : Nat) (σ : Nat → α) (records : Records) :
    Defs → Option α
  | [] => some (σ ret)
  | (v, op) :: ds =>
    match op with
    | .frame fields => execute ops ret σ ((v, fields) :: records) ds
    | .other 6 [r, i] =>
      match records.lookup r >>= (fun fs => fs[i]?) with
      | none => none
      | some p => execute ops ret (put σ v (σ p)) records ds
    | .read o f => execute ops ret (put σ v (ops.read (σ o) f)) records ds
    | .add l r => execute ops ret (put σ v (ops.add (σ l) (σ r))) records ds
    | .other 0 [l, r] => execute ops ret (put σ v (ops.mul (σ l) (σ r))) records ds
    | _ => none

def run (ops : Ops α) (ret : Nat) (σ : Nat → α) := execute ops ret σ []

theorem eval_put (heap : Word → Nat → Word) (ρ : Env) (σ : Nat → Term) (i v) :
    eval heap ρ ∘ put σ i v = put (eval heap ρ ∘ σ) i (eval heap ρ v) := by
  funext j
  by_cases h : j = i <;> simp [put, h]

theorem execute_eval (heap : Word → Nat → Word) (ρ : Env) (σ : Nat → Term)
    (records : Records) :
    (execute symbolic ret σ records ds).map (eval heap ρ) =
    execute (concrete heap) ret (eval heap ρ ∘ σ) records ds := by
  induction ds generalizing σ records with
  | nil => rfl
  | cons d ds ih =>
    obtain ⟨v, op⟩ := d
    unfold execute
    split <;> try rfl
    all_goals try (simp only [ih, eval_put] <;> rfl)
    all_goals split <;> first | rfl | (simp only [ih, eval_put] <;> rfl)

theorem run_eval (heap : Word → Nat → Word) (ρ : Env) (σ : Nat → Term) :
    (run symbolic ret σ ds).map (eval heap ρ) =
    run (concrete heap) ret (eval heap ρ ∘ σ) ds :=
  execute_eval heap ρ σ []

-- Arguments are all read before assigning any of the callee's parameters.
def enter (σ : Nat → α) : List Nat → List Nat → (Nat → α)
  | p::ps, x::xs => put (enter σ ps xs) p (σ x)
  | _, _ => σ

theorem eval_enter (heap : Word → Nat → Word) (ρ : Env)
    (σ : Nat → Term) (params args : List Nat) :
    eval heap ρ ∘ enter σ params args = enter (eval heap ρ ∘ σ) params args := by
  induction params generalizing args with
  | nil => rfl
  | cons _ _ ih => cases args <;> simp [enter, eval_put, ih]

-- A single call in the caller followed by a local continuation.
def before (ops : Ops α) (σ : Nat → α) (callee caller : Fn) : Option α := do
  let [⟨_, p, body, .ret r⟩] := callee | none
  let [⟨_, _, (v, .call x) :: rest, .ret y⟩] := caller | none
  if p.length ≠ x.length then return ← none
  let result ← run ops r (enter σ p x) body
  run ops y (put σ v result) rest

def after (ops : Ops α) (σ : Nat → α) (expanded : Fn) : Option α := do
  let [⟨_, _, body, .ret r⟩] := expanded | none
  run ops r σ body

def accepts (callee caller expanded : Fn) : Bool :=
  decide ((defined expanded).Nodup ∧
    (caller.map (·.params)) = (expanded.map (·.params))) &&
  match before symbolic .input callee caller with
  | none => false
  | some t => decide (after symbolic .input expanded = some t)

theorem before_eval (heap : Word → Nat → Word) (ρ : Env) (callee caller : Fn) :
    (before symbolic .input callee caller).map (eval heap ρ) =
    before (concrete heap) ρ callee caller := by
  unfold before
  split <;> try rfl
  split <;> try rfl
  rename_i _ _ p body r _ _ _ v x rest y
  split <;> try rfl
  have call := run_eval (ret := r) (ds := body) heap ρ (enter Term.input p x)
  rw [eval_enter] at call
  change _ = run (concrete heap) r (enter ρ p x) body at call
  simp only [← call]
  cases run symbolic r (enter Term.input p x) body <;> simp [run_eval, eval_put] <;> rfl

theorem after_eval (heap : Word → Nat → Word) (ρ : Env) (expanded : Fn) :
    (after symbolic .input expanded).map (eval heap ρ) =
    after (concrete heap) ρ expanded := by
  unfold after
  split <;> try rfl
  exact run_eval heap ρ Term.input

theorem accepts_sound (h : accepts callee caller expanded = true)
    (heap : Word → Nat → Word) (ρ : Env) :
    before (concrete heap) ρ callee caller = after (concrete heap) ρ expanded := by
  obtain ⟨_, h⟩ := (Bool.and_eq_true _ _).mp h
  cases b : before symbolic .input callee caller with
  | none => simp [b] at h
  | some t =>
    simp only [b, decide_eq_true_eq] at h
    rw [← before_eval, ← after_eval, b, h]

end leaf
