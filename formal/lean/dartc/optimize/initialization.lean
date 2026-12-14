import dartc.optimize.heap
import dartc.optimize.leaf

namespace initialization
open mir

-- The only effects in this prefix are writes of literal words or parameters
-- to a freshly allocated receiver. No read or call can observe a partial value.
abbrev Source := Sum Nat Word
abbrev Store := Nat × Source

def bindArgs (args params : List Nat) : Nat → Source :=
  leaf.enter Sum.inl params args

-- Scalar writes have a separate opcode. A reference write requires the
-- barrier protocol and cannot be certified by this checker.
def stores (n receiver : Nat) (env : Nat → Source) :
    List (Nat × Op) → Option (List Store)
  | [] => some []
  | (k, .lit value) :: xs =>
      stores n receiver (leaf.put env k (.inr value)) xs
  | (_, .other field [obj, value]) :: xs => do
      guard (env obj = .inl receiver ∧ field < n)
      let tail ← stores n receiver env xs
      return (field, env value) :: tail
  | _ => none

def run (ρ : Env) (a : Word) (h : Heap) (xs : List Store) : Heap :=
  xs.foldl (fun heap s => setAt heap a s.1 (Sum.elim ρ id s.2)) h

def original (n receiver : Nat) (args : List Nat) (callee : Fn) :
    Option (List Store) := do
  let [⟨_, params, ops, .ret _⟩] := callee | none
  guard (args.length = params.length ∧ args.head? = some receiver)
  stores n receiver (bindArgs args params) ops

def expanded (n receiver : Nat) (result : Fn) : Option (List Store) := do
  let [⟨_, _, ops, _⟩] := result | none
  stores n receiver Sum.inl ops

def accepts (n receiver : Nat) (args : List Nat) (callee result : Fn) : Bool :=
  match original n receiver args callee with
  | none => false
  | some writes => decide (expanded n receiver result = some writes)

theorem preserves (ok : accepts n receiver args callee result = true)
    (ρ : Env) (h : Heap) :
    (original n receiver args callee).map (run ρ (ρ receiver) h) =
    (expanded n receiver result).map (run ρ (ρ receiver) h) := by
  unfold accepts at ok
  cases old : original n receiver args callee with
  | none => simp [old] at ok
  | some writes =>
    simp [old] at ok
    rw [ok]

-- A dead default store can be omitted exactly when a subsequent store
-- sets that field before the first read, escape or safepoint.
theorem overwrite (ρ : Env) (a : Word) (fs : Fields) (x : Store)
    (tail : List Store) (w : Word) :
    run ρ a (put h a (setField fs x.1 w)) (x :: tail) =
    run ρ a (put h a fs) (x :: tail) := by
  simp only [run, List.foldl_cons]
  congr 1
  funext b
  by_cases eq : b = a
  · subst b
    simp [setAt, put]
    funext i
    by_cases hi : i = x.1 <;> simp [setField, hi]
  · simp [setAt, put, eq]

-- Compare the final LIR stores at byte offsets. On a return the publisher
-- must also clear all holes. Inside a larger block a later write can fill them.
def missing (n : Nat) (writes : List Store) : List Store :=
  ((List.range n).filter fun i => !(writes.map Prod.fst).contains i).map
    fun i => (i, .inr 0)

def offsetOf (s : Store) : Store := (8 + s.1 * 8, s.2)

def plan (n : Nat) (writes : List Store) (publish : Bool) : List Store :=
  (writes ++ if publish then missing n writes else []).map offsetOf

def lowered (n receiver : Nat) (args : List Nat) (callee code : Fn)
    (publish : Bool) : Bool :=
  match original n receiver args callee with
  | none => false
  | some writes =>
    decide (expanded (8 + n * 8) receiver code = some (plan n writes publish))

theorem slot (writes : List Store) (i : Nat) (h : i < n) :
    ∃ value, (8 + i * 8, value) ∈ plan n writes true := by
  simp only [plan, ↓reduceIte]
  by_cases seen : i ∈ writes.map Prod.fst
  · obtain ⟨⟨_,v⟩, m, eq⟩ := List.mem_map.mp seen
    simp only at eq
    subst i
    exact ⟨v, List.mem_map_of_mem (f := offsetOf) (List.mem_append_left _ m)⟩
  · refine ⟨.inr 0, List.mem_map_of_mem (f := offsetOf) (a := (i,.inr 0)) ?_⟩
    apply List.mem_append_right
    simp [missing, h]
    simpa using seen

theorem lowered_sound (ok : lowered n receiver args callee code publish = true) :
    ∃ writes, original n receiver args callee = some writes ∧
      expanded (8 + n * 8) receiver code = some (plan n writes publish) ∧
      (publish = true → ∀ i < n, ∃ value, (8 + i * 8, value) ∈ plan n writes publish) := by
  unfold lowered at ok
  cases old : original n receiver args callee with
  | none => simp [old] at ok
  | some writes =>
    simp [old] at ok
    exact ⟨writes, rfl, ok, by rintro rfl i h; exact slot writes i h⟩

end initialization
