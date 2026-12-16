import dartc.runtime.collection

namespace spans
open collection

def Apart (a b : Span) : Prop := a.2 ≤ b.1 ∨ b.2 ≤ a.1

instance (a b : Span) : Decidable (Apart a b) :=
  inferInstanceAs (Decidable (_ ∨ _))

-- Buckets in increasing order, with each chain in link order. A search
-- consumes one link or an empty bucket per step. The suffix is untouched
-- on success. Shorter runs remain available at their original positions.
def find (n : Nat) : List Span → Option Span × List Span
  | [] => (none, [])
  | s :: ss =>
    if n ≤ s.2 - s.1 then (some s, ss)
    else
      let rest := find n ss
      (rest.1, s :: rest.2)

theorem find_spec (n : Nat) (ss : List Span) :
    match (find n ss).1 with
    | none => (find n ss).2 = ss ∧ ∀ s ∈ ss, s.2 - s.1 < n
    | some p => n ≤ p.2 - p.1 ∧ ss.Perm (p :: (find n ss).2) := by
  induction ss with
  | nil => simp [find]
  | cons x xs ih =>
    by_cases fits : n ≤ x.2 - x.1
    · simp [find, fits]
    simp only [find, fits, ↓reduceIte]
    cases h : (find n xs).1 with
    | none =>
      rw [h] at ih
      exact ⟨congrArg (x :: ·) ih.1, fun s hs => by
        rcases List.mem_cons.mp hs with rfl | mem
        · exact Nat.lt_of_not_ge fits
        · exact ih.2 _ mem⟩
    | some y =>
      rw [h] at ih
      exact ⟨ih.1, (ih.2.cons x).trans (.swap y x _)⟩

-- The direct table has one entry per word below its cutoff. Larger
-- entries are indexed by the exponent of the size in bytes.
def slot (shift bytes : Nat) : Nat :=
  if bytes < 2 ^ shift then bytes / 8
  else 2 ^ shift / 8 + (bytes.log2 - shift)

theorem monotone (shift : Nat) {a b : Nat} (ab : a ≤ b) :
    slot shift a ≤ slot shift b := by
  unfold slot
  split
  · rename_i short
    split <;> omega
  · rename_i wide
    have pos : 0 < 2 ^ shift := Nat.two_pow_pos _
    have ha : a ≠ 0 := by omega
    have hb : b ≠ 0 := by omega
    have order := (Nat.le_log2 hb).mpr (Nat.le_trans
      ((Nat.le_log2 ha).mp (Nat.le_refl _)) ab)
    split <;> omega

theorem bounded {shift n : Nat} (h : n ≤ 2 ^ 33) (line : shift ≤ 33) :
    slot shift n < 2 ^ shift / 8 + (34 - shift) := by
  have hi := monotone shift h
  have bound : (2 ^ 33 : Nat).log2 = 33 := by decide
  have := Nat.pow_le_pow_right (by decide : 0 < 2) line
  apply Nat.lt_of_le_of_lt hi
  simp only [slot, Nat.not_lt_of_ge this, ↓reduceIte, bound]
  omega

-- Recover the single occupancy word from the input lengths. The high
-- bit names the smallest class. Leave room to resume after the last.
def mask : List Nat → Nat
  | [] => 0
  | n :: ns => (1 <<< (63 - n)) ||| mask ns

theorem fits_index (h : n ≤ 2^33) :
    slot 8 n < 58 ∧ slot 8 n + 1 < 64 := by
  have bound := bounded (shift := 8) h (by decide)
  have size : 2^8 / 8 + (34 - 8 : Nat) = 58 := by decide
  omega

def shifted (word start : Nat) := (word <<< start) % 2^64

theorem bit (ids : List Nat) (small : ∀ i ∈ ids, i < 64) (k : Nat) :
    (mask ids).testBit k = true ↔ k < 64 ∧ 63 - k ∈ ids := by
  induction ids with
  | nil => simp [mask]
  | cons i is ih =>
    simp only [List.forall_mem_cons] at small
    simp only [mask, Nat.testBit_or, Bool.or_eq_true, Nat.one_shiftLeft,
      Nat.testBit_two_pow, decide_eq_true_eq, ih small.2, List.mem_cons]
    rw [and_or_left, show 63 - i = k ↔ k < 64 ∧ 63 - k = i by omega]

def nextClass (word start : Nat) : Nat :=
  start + (63 - (shifted word start).log2)

-- CLZ on a nonzero word is 63 minus the exponent of its high bit.
def earliestIn (word start : Nat) : Option Nat :=
  if shifted word start = 0 then none else some (nextClass word start)

def First (ids : List Nat) (start : Nat) : Option Nat → Prop
  | none => ∀ i ∈ ids, i < start
  | some i => i ∈ ids ∧ start ≤ i ∧ ∀ j ∈ ids, start ≤ j → i ≤ j

theorem word_search (small : ∀ i ∈ ids, i < 64) (start : Nat) :
    First ids start (earliestIn (mask ids) start) := by
  let bits := shifted (mask ids) start
  have set (i : Nat) (mem : i ∈ ids) (lo : start ≤ i) :
      bits.testBit (63 - i + start) = true := by
    have bound := small i mem
    simp only [bits, shifted, Nat.testBit_mod_two_pow, Nat.testBit_shiftLeft,
      Bool.and_eq_true, decide_eq_true_eq, bit ids small]
    refine ⟨by omega, by omega, by omega, ?_⟩
    rw [show 63 - (63 - i + start - start) = i by omega]
    exact mem
  unfold earliestIn
  split <;> rw [First]
  · rename_i zero
    intro i mem
    apply Nat.lt_of_not_ge
    intro lo
    have h := set i mem lo
    rw [show bits = 0 from zero] at h
    simp at h
  · rename_i ne
    have hi := Nat.testBit_log2 ne
    generalize eq : (shifted (mask ids) start).log2 = k at hi
    simp only [shifted, Nat.testBit_mod_two_pow, Nat.testBit_shiftLeft,
      Bool.and_eq_true, decide_eq_true_eq, bit ids small] at hi
    unfold nextClass
    rw [eq]
    refine ⟨?_, by omega, ?_⟩
    · rw [show start + (63 - k) = 63 - (k - start) by omega]
      exact hi.2.2.2
    · intro i mem lo
      have h := (Nat.le_log2 ne).mpr (Nat.ge_two_pow_of_testBit (set i mem lo))
      omega

def occupied (sizes : List Nat) := mask (sizes.map (slot 8))

-- Only a wide run has room for the extra link used to skip a group.
-- An aligned request never skips a shorter run in an exact class.
theorem has_link (aligned : request % 8 = 0) (lt : n < request)
    (same : slot 8 n = slot 8 request) : 256 ≤ n := by
  apply Nat.le_of_not_gt
  intro small
  simp only [slot, show 2^8 = (256 : Nat) by decide, ite_eq_left small] at same
  split at same <;> omega

def route (request offset : Nat) (sizes skipped rest : List Nat) (before after : Nat) : Bool :=
  decide (before = occupied sizes ∧ after = occupied rest ∧ request ≤ 2^33 ∧
    (∀ n ∈ sizes, n ≤ 2^33) ∧
    (earliestIn before (slot 8 request)).map (8 * ·) = some offset ∧
    request % 8 = 0 ∧ skipped.Pairwise (· < ·) ∧
    (∀ n ∈ skipped, n ∈ sizes ∧ n < request ∧ slot 8 n = slot 8 request) ∧
    ∀ n ∈ sizes, n < request → slot 8 n = slot 8 request → n ∈ skipped)

theorem route_sound
    (h : route request offset sizes skipped rest before after = true) :
    before = occupied sizes ∧ after = occupied rest ∧
    (∃ s ∈ sizes, offset = 8 * slot 8 s ∧ slot 8 request ≤ slot 8 s) ∧
    (∀ s ∈ sizes, request ≤ s → offset ≤ 8 * slot 8 s) ∧
    skipped.Nodup ∧ (∀ n ∈ skipped, 256 ≤ n ∧ n < request) ∧
    ∀ n ∈ sizes, n < request → slot 8 n = slot 8 request → n ∈ skipped := by
  simp only [route, decide_eq_true_eq] at h
  obtain ⟨rfl, rfl, size, small, found, aligned, increasing, short, allShort⟩ := h
  have bound : ∀ i ∈ sizes.map (slot 8), i < 64 := by
    intro i hi
    obtain ⟨x, hx, rfl⟩ := List.mem_map.mp hi
    exact Nat.lt_trans (fits_index (small x hx)).1 (by decide)
  have first := word_search bound (slot 8 request)
  unfold occupied at found
  cases eq : earliestIn (mask (sizes.map (slot 8))) (slot 8 request) with
  | none => simp [eq] at found
  | some i =>
    rw [eq, First] at first
    simp only [eq, Option.map_some, Option.some.injEq] at found
    obtain ⟨s, mem, rfl⟩ := List.mem_map.mp first.1
    subst offset
    refine ⟨rfl, rfl, ⟨s, mem, rfl, first.2.1⟩, ?_,
      increasing.imp (fun lt => Nat.ne_of_lt lt), ?_, allShort⟩
    intro x hx le
    exact Nat.mul_le_mul_left _ (first.2.2 _ (List.mem_map.mpr ⟨x, hx, rfl⟩) (monotone 8 le))
    intro n h
    obtain ⟨_, lt, same⟩ := short n h
    exact ⟨has_link aligned lt same, lt⟩

-- A link to the last copy skips exactly the short prefix, including
-- a group of size one. It never changes the surviving links.
theorem skip {n : Nat} (group rest : List Span)
    (short : ∀ p ∈ group, p.2 - p.1 < n) :
    find n (group ++ rest) =
      ((find n rest).1, group ++ (find n rest).2) := by
  induction group with
  | nil => simp
  | cons p ps ih =>
    have h := Nat.not_le.mpr (short p (.head _))
    have ih' := ih (fun x hx => short x (.tail _ hx))
    simp only [List.cons_append, find, h, ↓reduceIte, ih']

-- A suffix large enough to hold an object can re-enter a chain. Its
-- allocated prefix and every other free run stay outside it.
theorem split {s : Span} {n : Nat} (fits : n ≤ s.2 - s.1) (valid : s.1 ≤ s.2) :
    Apart (s.1, s.1 + n) (s.1 + n, s.2) ∧
    (∀ b, (s.1 ≤ b ∧ b < s.2) ↔
      (s.1 ≤ b ∧ b < s.1 + n) ∨ (s.1 + n ≤ b ∧ b < s.2)) ∧
    (∀ t, Apart s t → Apart (s.1 + n, s.2) t) := by
  refine ⟨Or.inl (Nat.le_refl _), fun b => by omega, ?_⟩
  intro t h
  simp only [Apart] at *
  omega

-- If the first request leaves a suffix rather than consuming its grant,
-- the remaining allocations must include exactly that suffix as well.
def returned (got used : Span) : List Span :=
  if used.2 < got.2 then [(used.2, got.2)] else []

def accepts (n : Nat) (live free : List Span) (got used : Span) (rest : List Span)
    (sameEpoch : Bool) : Bool :=
  sameEpoch && decide ((live ++ free).Pairwise Apart ∧
    (find n free).1 = some got ∧ used.1 = got.1 ∧
    got.1 + n ≤ used.2 ∧ used.2 ≤ got.2 ∧
    (returned got used ++ (find n free).2).Perm rest ∧ (live ++ used :: rest).Pairwise Apart)

def Covers (ss : List Span) (b : Nat) : Prop := ∃ s ∈ ss, s.1 ≤ b ∧ b < s.2

theorem accepts_sound {n : Nat} {live free : List Span} {got used : Span}
    {rest : List Span} {sameEpoch : Bool}
    (ok : accepts n live free got used rest sameEpoch = true) :
    sameEpoch = true ∧ n ≤ used.2 - used.1 ∧ (live ++ used :: rest).Pairwise Apart ∧
    ∀ b, Covers free b ↔ Covers (used :: rest) b := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  rcases ok with ⟨same, _, selected, lo, enough, hi, drained, apart⟩
  have h := find_spec n free
  rw [selected] at h
  refine ⟨same, by omega, apart, ?_⟩
  intro b
  unfold Covers
  simp only [h.2.mem_iff, List.mem_cons, ← drained.mem_iff, List.mem_append,
    or_and_right, exists_or, exists_eq_left]
  rw [← or_assoc]
  refine or_congr ?_ Iff.rfl
  unfold returned
  split
  · simp only [List.mem_singleton, exists_eq_left]
    omega
  · simp only [List.not_mem_nil, false_and, exists_false, or_false]
    omega

-- Only the same grant can be rewound at exit.
-- No subsequent allocation can overwrite the earlier live prefix, the
-- rooted object at [128,256), or the suffix given back to another chain.
def rewind (bytes : Nat) (stress : Bool) (next limit tail : Nat)
    (sameEpoch : Bool) : Bool :=
  let moved := 80 < bytes
  let first := if moved then 256 else 48
  sameEpoch && decide (next = first + (if stress || moved then bytes else 0) ∧
    next < limit ∧ (if moved then tail = 48 else limit = 128))

theorem rewind_sound {bytes next limit tail : Nat} {stress same : Bool}
    (ok : rewind bytes stress next limit tail same = true) :
    same = true ∧ next < limit ∧ Apart (next,limit) (0,48) ∧
    Apart (next,limit) (128,256) ∧
    (80 < bytes → tail = 48 ∧ Apart (next,limit) (tail,tail+80)) ∧
    ((stress = true ∨ 80 < bytes) → (if 80 < bytes then 256 else 48) + bytes ≤ next) := by
  simp only [rewind, Bool.and_eq_true, decide_eq_true_eq, Apart] at ok ⊢
  rcases ok with ⟨rfl, cursor, bound, suffix⟩
  by_cases h : 80 < bytes <;> cases stress <;> simp [h] at cursor suffix ⊢ <;> omega

-- Leaving a region does not discharge the collector's queued edge.
-- Both objects have fixed independent extents in this construction.
def remembered (prior grant owner child edge result : Nat) (queue : List Nat)
    (cursor next young : Nat) (seen : List Nat) : Bool :=
  decide (prior ≠ grant ∧ queue = [owner] ∧ edge = child ∧ result = 73 ∧
    cursor = child + 16 ∧ next = cursor ∧ young = 1 ∧ seen = [owner,child])

theorem remembered_sound
    (ok : remembered prior grant owner child edge result queue cursor next young seen = true) :
    Apart (edge,edge+16) (next,next+16) ∧ owner ∈ queue ∧ edge ∈ seen := by
  obtain ⟨_,rfl,rfl,_,rfl,rfl,_,rfl⟩ := of_decide_eq_true ok
  simp [Apart]

-- Observe cursor and grant independently on entry and exit of the calls.
abbrev Mark := Nat × Nat

structure Stretch where
  start : Mark
  allocated : Mark
  restored : Mark

def restore (saved : Mark) (s : Stretch) : Mark :=
  (if saved.2 = s.allocated.2 then saved.1 else s.allocated.1, s.allocated.2)

def complete (s : Stretch) : Bool :=
  decide (s.restored = restore s.start s ∧ s.restored.1 ≤ s.allocated.1)

/-- Across an allocation-free interval the reloaded mark would equal
the two words just used by the preceding rewind. -/
def consecutive (reuse : Bool) (a b : Stretch) (loads : List Nat) : Bool :=
  complete a && complete b && decide ((reuse = true → a.restored = b.start) ∧
    loads = [16,32,32,16] ++ (if reuse then [] else [16,32]) ++ [32,16])

theorem consecutive_sound (ok : consecutive reuse a b loads = true) :
    (reuse = true → restore a.restored b = b.restored) ∧
    b.restored.2 = b.allocated.2 ∧
    (b.start.2 = b.allocated.2 → b.restored.1 = b.start.1) ∧
    (b.start.2 ≠ b.allocated.2 → b.restored.1 = b.allocated.1) ∧
    b.restored.1 ≤ b.allocated.1 := by
  simp only [consecutive, complete, Bool.and_eq_true, decide_eq_true_eq] at ok
  obtain ⟨⟨_, saved,bounds⟩, clean,_⟩ := ok
  refine ⟨fun h => by rw [clean h, saved], ?_, ?_, ?_, bounds⟩
  · rw [saved]; rfl
  · intro same; simp [saved, restore, same]
  · intro changed; simp [saved, restore, changed]

end spans
