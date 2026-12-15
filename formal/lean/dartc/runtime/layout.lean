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
  (table.drop start).take (2 + s.weak.length)

def extended (table : List Nat) (s : Shape) : Bool :=
  decide (extensionAt table s = s.stride :: s.weak.length ::
    s.weak.map (fun i => 8 + i * 8)) &&
  s.weak.all (· < s.fields)

theorem extended_sound (table : List Nat) (s : Shape)
    (ok : extended table s = true) :
    extensionAt table s = s.stride :: s.weak.length ::
      s.weak.map (fun i => 8 + i * 8) ∧
    ∀ i ∈ s.weak, 8 + i * 8 + 8 ≤ s.bytes := by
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

-- A constructor that fills every field may keep the old contents private.
-- The other entry must clear every field before handing the object out.
def grant (clear : Bool) (tag base result cursor : Nat) (prior words : List Nat) : Bool :=
  decide (tag < 2^32 ∧ result = base ∧ cursor = base + 8 * (prior.length + 1) ∧
    words = tag :: (if clear then List.replicate prior.length 0 else prior))

theorem grant_sound {clear tag base result cursor prior words}
    (ok : grant clear tag base result cursor prior words = true) :
    result = base ∧ cursor = result + 8 * words.length ∧
    words.head? = some tag ∧ tag / 2^32 = 0 ∧
    ∀ i < prior.length, words[i+1]? = if clear then some 0 else prior[i]? := by
  simp only [grant, decide_eq_true_eq] at ok
  rcases ok with ⟨small, rfl, rfl, rfl⟩
  cases clear <;> simp [Nat.div_eq_of_lt small]
  intro i hi
  simp [hi]

-- Stored counts are element counts. The allocation includes all padding.
def arrayGrant (tag stride count base result cursor : Nat) (words : List Nat)
    (before after : Nat) : Bool :=
  let n := (count * stride + 7) / 8
  decide (tag < 2^32 ∧ (stride = 1 ∨ stride = 8) ∧ result = base ∧
    cursor = base + 24 + 8 * n ∧ words = tag :: 0 :: count :: List.replicate n 0 ∧
    before = 531 ∧ after = 719)

theorem arrayGrant_sound {tag stride count base result cursor words before after}
    (ok : arrayGrant tag stride count base result cursor words before after = true) :
    result = base ∧ result + 24 + count * stride ≤ cursor ∧
    cursor < result + 32 + count * stride ∧ words[2]? = some count ∧
    before = 531 ∧ after = 719 ∧
    ∀ i, 8*i < count * stride → words[i+3]? = some 0 := by
  obtain ⟨_, _, rfl, rfl, rfl, rfl, rfl⟩ := of_decide_eq_true ok
  refine ⟨rfl, by omega, by omega, by simp, rfl, rfl, ?_⟩
  intro i hi
  have small : i < (count * stride + 7) / 8 := by omega
  simp [small]

-- A byte count must not wrap on the way to a grant. The frontend
-- establishes nonnegative counts before the runtime entry is called.
def capacity (stride threshold : Nat) (aborted : List Nat) : Bool :=
  decide ((stride = 1 ∨ stride = 8) ∧ threshold = (2^33-24)/stride ∧
    threshold+1 ∈ aborted ∧ 2^63-1 ∈ aborted ∧ ∀ c ∈ aborted, threshold < c)

theorem fits (ok : capacity stride threshold aborted = true) (n : Nat) :
    (n ≤ threshold ↔ 24+8*((stride*n+7)/8) ≤ 2^33) ∧
    (n ≤ threshold → stride*n+31 < 2^63) ∧
    (n ∈ aborted → 2^33 < 24+stride*n) := by
  obtain ⟨width,limit,_,_,stop⟩ := of_decide_eq_true ok
  refine ⟨?_,?_,?_⟩
  · rcases width with rfl | rfl <;> simp at limit ⊢ <;> omega
  · rcases width with rfl | rfl <;> simp at limit ⊢ <;> omega
  intro mem
  have hn := stop n mem
  rcases width with rfl | rfl <;> simp at limit ⊢ <;> omega

-- Compare the complete byte payload and addresses used by the caller.
def access (n i x result : Nat) (reads : List (Nat × Nat)) (payload : List Nat)
    (tag count left right : Nat) : Bool :=
  decide (i < n ∧ reads = [(24+i,1)] ∧ result = x%256 ∧ tag = 7 ∧
    count = n ∧ left = 211 ∧ right = 137 ∧ payload.length = n) &&
    (List.range n).all fun k => decide (payload[k]? = some (if k = i then x%256 else 0))

theorem accessed (h : access n i x result reads payload tag count left right = true) :
    i < n ∧ reads = [(24+i,1)] ∧ payload[i]? = some result ∧ result = x%256 ∧
    (∀ k < n, k ≠ i → payload[k]? = some 0) ∧ left = 211 ∧ right = 137 := by
  simp only [access,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true,List.mem_range] at h
  obtain ⟨⟨hi,load,r,_,_,before,after,_⟩,atByte⟩ := h
  refine ⟨hi,load,by simpa [r] using atByte i hi,r,?_,before,after⟩
  intro k hk diff
  simpa [diff] using atByte k hk

-- Scan order is immaterial. The collector must read every declared
-- reference word once even when no descriptor is present in the image.
def scanned (fields : Nat) (refs reads : List Nat) : Bool :=
  refs.all (· < fields) && decide refs.Nodup &&
  decide (reads.Perm (refs.map (fun i => 8 + 8 * i)))

theorem scanned_sound (ok : scanned fields refs reads = true) :
    reads.Nodup ∧ ∀ off, off ∈ reads ↔
      ∃ i ∈ refs, i < fields ∧ off = 8 + 8 * i := by
  simp only [scanned, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at ok
  obtain ⟨⟨bounded, unique⟩, perm⟩ := ok
  refine ⟨perm.nodup_iff.mpr ?_, ?_⟩
  · exact unique.map (fun i => 8 + 8 * i) (fun i j ne => by dsimp; omega)
  intro off
  rw [perm.mem_iff, List.mem_map]
  exact ⟨fun ⟨i, hi, h⟩ => ⟨i, hi, bounded i hi, h.symm⟩,
    fun ⟨i, hi, _, h⟩ => ⟨i, hi, h.symm⟩⟩

end heap_layout
