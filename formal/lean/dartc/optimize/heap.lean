/-
Objects on a heap: what the operations that make, write and read them do, and how a heap
with objects added that an operation does not name runs it.
-/
import dartc.optimize.mir

namespace mir

/-- An object's fields. -/
abbrev Fields := Nat → Word

def setField (fs : Fields) (i : Nat) (w : Word) : Fields := fun j => if j = i then w else fs j

/-- The object at each address. -/
abbrev Heap := Word → Option Fields

def put (h : Heap) (a : Word) (fs : Fields) : Heap := fun b => if b = a then some fs else h b

/-- `h` with field `i` of the object at `a` set to `w`. -/
def setAt (h : Heap) (a : Word) (i : Nat) (w : Word) : Heap :=
  fun b => if b = a then (h a).map (setField · i w) else h b

def fieldAt (h : Heap) (a : Word) (i : Nat) : Word := ((h a).map (· i)).getD 0

/-- The objects of `h`, then those of `x` at addresses `h` does not use. -/
def join (h x : Heap) : Heap := fun a => (h a).or (x a)

/-- No address of `x` is in `h`. -/
def Apart (x h : Heap) : Prop := ∀ a, x a ≠ none → h a = none

/-- What operations do to the heap: making an object takes a free address, fields are
written and read in place, nothing leaves the heap, and an operation that makes no
storage in the frame runs the same with objects added that it does not leave. -/
structure Objects (init : Nat → Fields) (step : Semantics (T × Heap)) : Prop where
  lit : ∀ c ρ s v s', step (.lit c) ρ s v s' ↔ v = c ∧ s' = s
  new : ∀ k ρ t h v s', step (.new k) ρ (t, h) v s' ↔ h v = none ∧ s' = (t, put h v (init k))
  write : ∀ o i x ρ t h v s', step (.write o i x) ρ (t, h) v s' ↔
    ∃ fs, h (ρ o) = some fs ∧ s' = (t, put h (ρ o) (setField fs i (ρ x)))
  read : ∀ o i ρ t h v s', step (.read o i) ρ (t, h) v s' ↔
    ∃ fs, h (ρ o) = some fs ∧ v = fs i ∧ s' = (t, h)
  grows : ∀ o ρ t h v t' h' a, step o ρ (t, h) v (t', h') → h a ≠ none → h' a ≠ none
  frame : ∀ o ρ t h v t' h' x, o.isFrame = false → step o ρ (t, h) v (t', h') → Apart x h' →
    step o ρ (t, join h x) v (t', join h' x)

theorem put_join (h : hh a = none) : put (join hh x) a fs = join hh (put x a fs) := by
  funext b; simp only [put, join]; split <;> simp_all

theorem join_at (h : hh a = none) : join hh x a = x a := by simp [join, h]

theorem put_some (h : x b ≠ none) : put x a fs b ≠ none := by
  simp only [put]; split <;> simp_all

theorem put_put : put (put hh a fs) a gs = put hh a gs := by
  funext b; simp only [put]; split <;> simp_all

theorem setAt_some (h : x b ≠ none) : setAt x a i w b ≠ none := by
  simp only [setAt]; split <;> simp_all

theorem put_self : put x a fs a ≠ none := by simp [put]

theorem put_set (hP : x a = some fs) (ha : hh a = none) :
    put (join hh x) a (setField fs i w) = join hh (setAt x a i w) := by
  funext b; simp only [put, join, setAt]; split <;> simp_all

theorem some_of (h : o ≠ none) : ∃ v, o = some v := Option.ne_none_iff_exists'.mp h

theorem apart_mono (apart : Apart x h') (grows : ∀ a, hh a ≠ none → h' a ≠ none) : Apart x hh :=
  fun a ha => by
    cases e : hh a with
    | none => rfl
    | some _ => exact absurd (apart a ha) (grows a (by simp [e]))

end mir
