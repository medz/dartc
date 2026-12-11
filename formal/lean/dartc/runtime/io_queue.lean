import Std

namespace io_queue

-- The model stores the eligible and deferred requests separately.
abbrev Queue := List Nat × List Nat

inductive Action where
  | turn
  | add (id : Nat)
  | cancel (id : Nat)
  | run (index : Nat) (requeue : Bool)

structure Seen where
  ran : Option Nat
  waiting : List Nat
  eligible : Nat
  deriving DecidableEq

def step (q : Queue) : Action → Option Nat × Queue
  | .turn => (none, (q.1 ++ q.2, []))
  | .add id => (none, (q.1, q.2 ++ [id]))
  | .cancel id =>
    if id ∈ q.1 then (none, (q.1.erase id, q.2))
    else (none, (q.1, q.2.erase id))
  | .run i requeue =>
    match q.1[i]? with
    | none => (none, q)
    | some id =>
      (some id, (q.1.eraseIdx i, if requeue then q.2 ++ [id] else q.2))

def observe (next : Option Nat × Queue) : Seen :=
  ⟨next.1, next.2.1 ++ next.2.2, next.2.1.length⟩

def agrees (q : Queue) : List (Action × Seen) → Prop
  | [] => True
  | (action, seen) :: rest =>
    seen = observe (step q action) ∧ agrees (step q action).2 rest

def accepts (q : Queue) : List (Action × Seen) → Bool
  | [] => true
  | (action, seen) :: rest =>
    decide (seen = observe (step q action)) && accepts (step q action).2 rest

theorem accepts_sound (q : Queue) (trace : List (Action × Seen))
    (ok : accepts q trace = true) : agrees q trace := by
  induction trace generalizing q with
  | nil => trivial
  | cons entry rest ih =>
    rcases entry with ⟨action, seen⟩
    simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
    exact ⟨ok.1, ih _ ok.2⟩

theorem run_beyond_prefix (q : Queue) (i : Nat) (requeue : Bool)
    (outside : q.1.length ≤ i) : step q (.run i requeue) = (none, q) := by
  simp [step, List.getElem?_eq_none_iff.mpr outside]

theorem add_leaves_prefix (q : Queue) (id : Nat) :
    (step q (.add id)).2.1 = q.1 := rfl

theorem cancel_counts (q : Queue) (id : Nat) :
    (step q (.cancel id)).2.1.length =
      if id ∈ q.1 then q.1.length - 1 else q.1.length := by
  by_cases member : id ∈ q.1 <;> simp [step, member]

theorem cancel_deferred_leaves_prefix (q : Queue) (id : Nat)
    (outside : id ∉ q.1) : (step q (.cancel id)).2.1 = q.1 := by
  simp [step, outside]

theorem requeue_goes_to_back (q : Queue) (i id : Nat) (found : q.1[i]? = some id) :
    (step q (.run i true)).2 = (q.1.eraseIdx i, q.2 ++ [id]) := by
  simp [step, found]

end io_queue
