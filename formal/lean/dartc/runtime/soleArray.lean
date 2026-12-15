import dartc.runtime.initial

namespace sole_array

-- Only an empty root set permits replacing the preceding object.
-- Even with no roots, an observer of the grant number needs the cursor.
def choice (roots : List Nat) (external stress other localPath : Bool) :=
  localPath == (roots.isEmpty && !external && !stress && !other)

theorem alone (ok : choice roots external stress other true = true) :
    roots = [] ∧ external = false ∧ stress = false ∧ other = false := by
  simp [choice] at ok
  exact ⟨ok.1.1.1,ok.1.1.2,ok.1.2,ok.2⟩

def linked (empty stress arrays general : Bool) :=
  arrays && (general == (!empty || stress))

theorem direct (ok : linked empty stress arrays false = true) :
    arrays = true ∧ empty = true ∧ stress = false := by
  simpa [linked] using ok

def extent (stride n : Nat) := 24 + (stride*n + 7)/8*8

theorem padded (s : stride = 1 ∨ stride = 8) (fits : n ≤ (2^33 - 24)/stride) :
    24 + stride*n ≤ extent stride n ∧ extent stride n ≤ 2^33 ∧
    extent stride n % 8 = 0 ∧ extent stride n < 24 + stride*n + 8 := by
  rcases s with rfl|rfl <;> unfold extent <;> omega

inductive Event where
  | read (addr width : Nat)
  | write (addr width value : Nat)
  | map (args : List Int)
  | clear (args : List Nat)
  | abort
  deriving DecidableEq

abbrev Trace := List Event × Option Nat

def prefixOps (linux fresh : Bool) (state base : Nat) : List Event :=
  .read (state+8) 8 :: (if fresh then
    [.map [0,2^33,3,if linux then 34 else 4098,-1,0],.write (state+8) 8 base] else [])

def success (linux fresh : Bool) (state base stride tag n : Nat) (t : Trace) :=
  decide ((stride = 1 ∨ stride = 8) ∧ n ≤ (2^33 - 24)/stride ∧
    t.1 = prefixOps linux fresh state base ++ [.write base 8 tag,
      .clear [base+8,0,extent stride n - 8],.write (base+16) 8 n] ∧
    t.2 = some base)

theorem cleared (ok : success linux fresh state base stride tag n t = true) :
    t.2 = some base ∧ ∃ bytes,
      t.1 = prefixOps linux fresh state base ++ [.write base 8 tag,
        .clear [base+8,0,bytes],.write (base+16) 8 n] ∧
      24 + stride*n ≤ 8 + bytes ∧ 8 + bytes ≤ 2^33 ∧ 8 + bytes < 24 + stride*n + 8 := by
  obtain ⟨s,fits,events,out⟩ := of_decide_eq_true ok
  have := padded s fits
  exact ⟨out,_,events,by omega,by omega,by omega⟩

def failure (linux : Bool) (state stride n : Nat) (t : Trace) :=
  decide (t.2 = none ∧ t.1 = if (2^33 - 24)/stride < n then [.abort] else
    [.read (state+8) 8,.map [0,2^33,3,if linux then 34 else 4098,-1,0],.abort])

theorem rejected (ok : failure linux state stride n t = true) :
    t.2 = none ∧ ∀ a w v, Event.write a w v ∉ t.1 := by
  obtain ⟨res,h⟩ := of_decide_eq_true ok
  refine ⟨res,?_⟩
  rw [h]
  split <;> simp

end sole_array
