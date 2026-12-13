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

-- The direct table has one entry per word below a line. All larger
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

def route (shift request offset : Nat) (skipped : List Nat) : Bool :=
  decide (offset = 152 + 8 * slot shift request ∧
    skipped.Pairwise (· < ·) ∧ ∀ n ∈ skipped, n < request)

theorem route_sound {shift request offset : Nat} {skipped : List Nat}
    (h : route shift request offset skipped = true) :
    (∀ s, request ≤ s → offset ≤ 152 + 8 * slot shift s) ∧
    skipped.Nodup ∧ ∀ n ∈ skipped, n < request := by
  simp only [route, decide_eq_true_eq] at h
  refine ⟨?_, h.2.1.imp (fun lt => Nat.ne_of_lt lt), h.2.2⟩
  intro s enough
  rw [h.1]
  exact Nat.add_le_add_left (Nat.mul_le_mul_left _ (monotone shift enough)) _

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

-- The last run is returned only as far as allocations that die at exit.
-- No subsequent allocation can overwrite the earlier live prefix, the
-- rooted object at [128,256), or the suffix given back to another chain.
def rewind (bytes : Nat) (stress : Bool) (next limit tail : Nat)
    (sameEpoch : Bool) : Bool :=
  let moved := 80 < bytes
  let first := if moved then 256 else 48
  sameEpoch && decide (next = first + (if stress then bytes else 0) ∧
    next < limit ∧ (if moved then tail = 48 else limit = 128))

theorem rewind_sound {bytes next limit tail : Nat} {stress same : Bool}
    (ok : rewind bytes stress next limit tail same = true) :
    same = true ∧ next < limit ∧ Apart (next,limit) (0,48) ∧
    Apart (next,limit) (128,256) ∧
    (80 < bytes → tail = 48 ∧ Apart (next,limit) (tail,tail+80)) ∧
    (stress = true → (if 80 < bytes then 256 else 48) + bytes ≤ next) := by
  simp only [rewind, Bool.and_eq_true, decide_eq_true_eq, Apart] at ok ⊢
  rcases ok with ⟨rfl, cursor, bound, suffix⟩
  by_cases h : 80 < bytes <;> cases stress <;> simp [h] at cursor suffix ⊢ <;> omega

end spans
