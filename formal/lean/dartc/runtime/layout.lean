import Std

namespace heap_layout

-- The source describes reference fields by index. The collector visits
-- addresses in the object and marks its entire allocation.
structure Shape where
  tag : Nat
  fields : Nat
  refs : List Nat
  stride : Nat
  weak : List Nat
  resources : List Nat

structure Trace where
  bytes : Nat
  offsets : List Nat
  deriving DecidableEq

-- The argument consists of little-endian 32-bit words.
def lookup (table : List Nat) (tag : Nat) : Option Trace := do
  let start ← table[tag]?
  guard (start % 4 = 0)
  let i := start / 4
  let size ← table[i]?
  let count ← table[i+1]?
  let slots := (table.drop (i+2)).take count
  guard (slots.length = count)
  return ⟨size, slots⟩

def Shape.bytes (s : Shape) : Nat :=
  max 16 (max (if s.stride = 0 then 0 else 24) (8 + s.fields * 8))

def extensionAt (table : List Nat) (s : Shape) : List Nat :=
  let start := table[s.tag]?.getD 0 / 4 + 2 + s.refs.length
  (table.drop start).take (2 + s.weak.length + s.resources.length)

def extended (table : List Nat) (s : Shape) : Bool :=
  decide (extensionAt table s = s.stride :: s.weak.length ::
    (s.weak ++ s.resources).map (fun i => 8 + i * 8)) &&
  (s.weak ++ s.resources).all (· < s.fields)

theorem extended_sound (table : List Nat) (s : Shape)
    (ok : extended table s = true) :
    extensionAt table s = s.stride :: s.weak.length ::
      (s.weak ++ s.resources).map (fun i => 8 + i * 8) ∧
    ∀ i ∈ s.weak ++ s.resources, 8 + i * 8 + 8 ≤ s.bytes := by
  simp only [extended, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at ok
  refine ⟨ok.1, ?_⟩
  intro i hi
  have := ok.2 i hi
  unfold Shape.bytes
  omega

-- Constant-length callers pass the smallest whole number of words
-- covering the fixed area and the inline elements.
def aligned (s : Shape) (length bytes : Nat) : Bool :=
  decide (bytes = (s.bytes + s.stride * length + 7) / 8 * 8)

theorem aligned_sound {s length bytes} (ok : aligned s length bytes = true) :
    bytes % 8 = 0 ∧ s.bytes + s.stride * length ≤ bytes ∧
    bytes < s.bytes + s.stride * length + 8 := by
  simp only [aligned, decide_eq_true_eq] at ok
  omega

def accepts (table : List Nat) (shape : Shape) (allocation : Nat)
    (fields : List Nat) : Bool :=
  shape.refs.all (· < shape.fields) &&
  decide (fields = (List.range shape.fields).map (fun n => 8 + n * 8)) &&
  decide (allocation = shape.bytes) &&
  decide (lookup table shape.tag =
    some ⟨allocation, shape.refs.map (fun i => fields[i]?.getD 0)⟩)

theorem accepts_sound (table : List Nat) (shape : Shape) (allocation : Nat)
    (fields : List Nat) (ok : accepts table shape allocation fields = true) :
    16 ≤ allocation ∧
    ∃ t, lookup table shape.tag = some t ∧ t.bytes = allocation ∧
      t.offsets = shape.refs.map (fun i => 8 + i * 8) ∧
      ∀ offset ∈ t.offsets, 8 ≤ offset ∧ offset + 8 ≤ allocation := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true,
    decide_eq_true_eq] at ok
  rcases ok with ⟨⟨⟨bounded, rfl⟩, rfl⟩, read⟩
  have offsets : shape.refs.map (fun i =>
      ((List.range shape.fields).map (fun n => 8 + n * 8))[i]?.getD 0) =
      shape.refs.map (fun i => 8 + i * 8) := by
    apply List.map_congr_left
    intro i hi
    have h : i < (List.range shape.fields).length := by simpa using bounded i hi
    simp [List.getElem?_eq_getElem h]
  rw [offsets] at read
  refine ⟨by unfold Shape.bytes; omega, _, read, rfl, rfl, ?_⟩
  intro offset present
  rcases List.mem_map.mp present with ⟨i, hi, rfl⟩
  have := bounded i hi
  unfold Shape.bytes
  omega

-- Two successive allocations cannot share a mark byte.
theorem distinct_marks (a b : Nat) (gap : a + 16 ≤ b) :
    a / 16 < b / 16 := by omega

end heap_layout
