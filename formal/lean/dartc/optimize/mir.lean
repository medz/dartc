/-
A function of MIR as `pub/dartc_ir` defines it: blocks with parameters, definitions and a
transfer. Every operation but a call of the function itself is a step that a semantics
gives, which may change a state and may choose its result, so the proofs over this model
hold for whatever the operations do.
-/
import Std

namespace mir

abbrev Word := BitVec 64
abbrev Env := Nat → Word

def upd (ρ : Env) (x : Nat) (v : Word) : Env := fun y => if y = x then v else ρ y

/-- Binds parameters to arguments in order. -/
def bind (ρ : Env) : List Nat → List Word → Env
  | x :: xs, v :: vs => bind (upd ρ x v) xs vs
  | _, _ => ρ

inductive Op where
  | lit (bits : Word)
  | add (left right : Nat)
  | call (args : List Nat)
  | new (shape : Nat)
  | write (receiver field value : Nat)
  | read (receiver field : Nat)
  | other (kind : Nat) (args : List Nat)
  /-- Storage in the function's frame, which each activation makes anew. -/
  | frame (args : List Nat)
  deriving DecidableEq, Repr

def Op.inputs : Op → List Nat
  | .lit _ | .new _ => []
  | .add l r => [l, r]
  | .call args | .other _ args | .frame args => args
  | .write o _ v => [o, v]
  | .read o _ => [o]

def Op.isCall : Op → Bool
  | .call _ => true
  | _ => false

def Op.isFrame : Op → Bool
  | .frame _ => true
  | _ => false


inductive End where
  | ret (value : Nat)
  | jump (block : Nat) (args : List Nat)
  | branch (condition yes : Nat) (yesArgs : List Nat) (no : Nat) (noArgs : List Nat)
  deriving DecidableEq, Repr

def End.inputs : End → List Nat
  | .ret v => [v]
  | .jump _ args => args
  | .branch c _ ya _ na => c :: ya ++ na

structure Block where
  id : Nat
  params : List Nat
  defs : List (Nat × Op)
  term : End
  deriving DecidableEq, Repr

/-- The function's blocks; the first is its entry. -/
abbrev Fn := List Block

/-- The function makes no storage in its frame, so that what an operation does depends
on its inputs and the state and not on which activation runs it. -/
def frameless (f : Fn) : Bool := f.all fun blk => blk.defs.all (·.2.isFrame == false)

def find (f : Fn) (b : Nat) : Option Block := f.find? (·.id == b)

/-- What an operation other than a call of the function itself does from an environment
and a state: its result and the state after it. -/
abbrev Semantics (S : Type) := Op → Env → S → Word → S → Prop

/-- An operation that makes no storage in the frame reads only its inputs. -/
def Local (step : Semantics S) : Prop :=
  ∀ o ρ ρ' s v s', o.isFrame = false → step o ρ s v s' → (∀ x ∈ o.inputs, ρ x = ρ' x) →
    step o ρ' s v s'

/-- Running definitions and then a transfer returns a value and a state. A call of the
function itself runs its entry with the caller's environment, which a function whose
values are defined before they are read never observes. -/
inductive Run (f : Fn) (step : Semantics S) : Env → List (Nat × Op) → End → S → Word → S → Prop
  | ret : Run f step ρ [] (.ret v) s (ρ v) s
  | jump (found : find f b = some blk)
      (rest : Run f step (bind ρ blk.params (args.map ρ)) blk.defs blk.term s r s') :
      Run f step ρ [] (.jump b args) s r s'
  | yes (holds : ρ c ≠ 0) (found : find f y = some blk)
      (rest : Run f step (bind ρ blk.params (ya.map ρ)) blk.defs blk.term s r s') :
      Run f step ρ [] (.branch c y ya n na) s r s'
  | no (fails : ρ c = 0) (found : find f n = some blk)
      (rest : Run f step (bind ρ blk.params (na.map ρ)) blk.defs blk.term s r s') :
      Run f step ρ [] (.branch c y ya n na) s r s'
  | op (notCall : o.isCall = false) (does : step o ρ s v s₁)
      (rest : Run f step (upd ρ x v) ds t s₁ r s') :
      Run f step ρ ((x, o) :: ds) t s r s'
  | call (entry : f.head? = some blk)
      (callee : Run f step (bind ρ blk.params (args.map ρ)) blk.defs blk.term s v s₁)
      (rest : Run f step (upd ρ x v) ds t s₁ r s') :
      Run f step ρ ((x, .call args) :: ds) t s r s'

/-- A call with an argument for each parameter returns `r` in state `s'`. -/
def Returns (f : Fn) (step : Semantics S) (args : List Word) (s : S) (r : Word) (s' : S) :
    Prop :=
  ∃ blk, f.head? = some blk ∧ args.length = blk.params.length ∧
    Run f step (bind (fun _ => 0) blk.params args) blk.defs blk.term s r s'

/-- Two environments that agree below `limit`, where a function's own values are. -/
def Agree (limit : Nat) (ρ ρ' : Env) : Prop := ∀ x < limit, ρ x = ρ' x

theorem upd_same (ρ : Env) (x : Nat) (v : Word) : upd ρ x v x = v := by simp [upd]

theorem upd_other (ρ : Env) (h : y ≠ x) : upd ρ x v y = ρ y := by simp [upd, h]

theorem agree_upd (h : Agree limit ρ ρ') : Agree limit (upd ρ x v) (upd ρ' x v) := by
  intro y hy; by_cases e : y = x <;> simp [upd, e, h y hy]

/-- Writing a value at or above `limit` keeps the agreement. -/
theorem agree_upd_above (h : Agree limit ρ ρ') (hx : limit ≤ x) : Agree limit ρ (upd ρ' x v) := by
  intro y hy; rw [upd_other _ (by omega)]; exact h y hy

theorem agree_bind {xs : List Nat} {vs : List Word} (h : Agree limit ρ ρ') : Agree limit (bind ρ xs vs) (bind ρ' xs vs) := by
  induction xs generalizing ρ ρ' vs with
  | nil => exact h
  | cons x xs ih => cases vs with
    | nil => exact h
    | cons v vs => exact ih (agree_upd h)

theorem bind_append {xs : List Nat} {vs : List Word} (ρ : Env) (hl : xs.length = vs.length) :
    bind ρ (xs ++ [y]) (vs ++ [w]) = upd (bind ρ xs vs) y w := by
  induction xs generalizing ρ vs with
  | nil => cases vs <;> simp_all [bind]
  | cons x xs ih => cases vs <;> simp_all [bind]

/-- Binding other parameters leaves a value as it was. -/
theorem bind_absent {xs : List Nat} {ws : List Word} (ρ : Env) (absent : x ∉ xs) :
    bind ρ xs ws x = ρ x := by
  induction xs generalizing ρ ws with
  | nil => simp [bind]
  | cons z zs ih =>
    cases ws with
    | nil => simp [bind]
    | cons w ws =>
      simp only [List.mem_cons, not_or] at absent
      simp only [bind]
      rw [ih _ absent.2, upd_other _ absent.1]

/-- Distinct parameters bound to as many values read those values back. -/
theorem bind_reads {xs : List Nat} {vs : List Word} (ρ : Env) (nodup : xs.Nodup)
    (hl : xs.length = vs.length) : xs.map (bind ρ xs vs) = vs := by
  induction xs generalizing ρ vs with
  | nil => cases vs <;> simp_all
  | cons x xs ih =>
    cases vs with
    | nil => simp at hl
    | cons v vs =>
      simp only [List.nodup_cons] at nodup
      simp only [List.map_cons, bind, ih _ nodup.2 (by simpa using hl),
        bind_absent _ nodup.1, upd_same]

/-- Mapping inputs that agree below `limit` gives the same values. -/
theorem map_agree {xs : List Nat} (h : Agree limit ρ ρ') (below : ∀ x ∈ xs, x < limit) : xs.map ρ = xs.map ρ' :=
  List.map_congr_left (fun x hx => h x (below x hx))

end mir
