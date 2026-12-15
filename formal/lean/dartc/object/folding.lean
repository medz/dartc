import Std

namespace folding

structure Ref where
  pc : Nat
  kind : String
  symbol : String
  addend : Int
  deriving DecidableEq

structure Roots where
  pc : Nat
  slots : List Nat
  regs : List Nat
  saves : List (Nat × Nat)
  deriving DecidableEq

structure Body where
  bytes : List Nat
  refs : List Ref
  points : List Roots
  deriving DecidableEq

-- The bytes, relocations and maps precede placement. Only the position
-- comes from the definition table of the assembled image.
structure Entry where
  name : String
  localOnly : Bool
  input : Body
  pos : Nat

def limit (f : Entry) := f.pos + f.input.bytes.length

-- A relocation names its instruction, a return PC follows the call.
def view (image : Body) (f : Entry) : Body where
  bytes := (image.bytes.drop f.pos).take f.input.bytes.length
  refs := image.refs.filterMap fun r =>
    if f.pos ≤ r.pc ∧ r.pc < limit f then some {r with pc := r.pc - f.pos} else none
  points := image.points.filterMap fun p =>
    if f.pos < p.pc ∧ p.pc ≤ limit f then some {p with pc := p.pc - f.pos} else none

def direct (fs : List Entry) (f : Entry) : Bool :=
  f.localOnly && fs.all fun g => g.input.refs.all fun r =>
    r.symbol != f.name || (r.addend == 0 && (r.kind == "call26" || r.kind == "call32"))

def pair (fs : List Entry) (f g : Entry) : Bool :=
  if f.name = g.name then true
  else if direct fs f && direct fs g && decide (f.input = g.input) then f.pos == g.pos
  else decide (limit f ≤ g.pos ∨ limit g ≤ f.pos)

def accepts (fs : List Entry) (image : Body) : Bool :=
  fs.all fun f => !f.input.bytes.isEmpty && decide (view image f = f.input) &&
    fs.all (pair fs f)

theorem body_sound (h : accepts fs image = true) (hf : f ∈ fs) :
    view image f = f.input := by
  have p := List.all_eq_true.mp h f hf
  exact of_decide_eq_true (Bool.and_eq_true_iff.mp (Bool.and_eq_true_iff.mp p).1).2

theorem separate_or_identical (h : accepts fs image = true) (hf : f ∈ fs) (hg : g ∈ fs)
    (ne : f.name ≠ g.name) :
    (limit f ≤ g.pos ∨ limit g ≤ f.pos) ∨
    (f.pos = g.pos ∧ direct fs f = true ∧ direct fs g = true ∧ f.input = g.input) := by
  have p := List.all_eq_true.mp (Bool.and_eq_true_iff.mp (List.all_eq_true.mp h f hf)).2 g hg
  simp only [pair, ne, ↓reduceIte] at p
  split at p
  · rename_i same
    simp only [Bool.and_eq_true, decide_eq_true_eq] at same
    exact .inr ⟨eq_of_beq p, same.1.1, same.1.2, same.2⟩
  · exact .inl (of_decide_eq_true p)

theorem no_address (h : direct fs f = true) (hg : g ∈ fs)
    (hr : r ∈ g.input.refs) (use : r.symbol = f.name) :
    f.localOnly = true ∧ r.addend = 0 ∧ (r.kind = "call26" ∨ r.kind = "call32") := by
  have a := Bool.and_eq_true_iff.mp h
  have b := List.all_eq_true.mp (List.all_eq_true.mp a.2 g hg) r hr
  simp [use] at b
  exact ⟨a.1, b⟩

end folding
