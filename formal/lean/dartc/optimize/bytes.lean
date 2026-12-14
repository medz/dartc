import dartc.optimize.blocks

namespace bytes
open mir

def ones : Word := 0x0101010101010101
def binary (w : Word) := w &&& ~~~ones = 0
def markers (bits : Bool) (w : Word) :=
  if bits then ones - w
  else (w - ones) &&& (-1 - w) &&& 0x8080808080808080

def lane (w j : Word) : Word := (w >>> (j <<< 3)) &&& 255

-- Borrow through a following byte may set more than one marker. Only
-- the first one matters. With no set bits trailing zeros returns 64.
theorem first (bits : Bool) (w j : Word) (safe : bits = true → binary w) :
    let k := (markers bits w).ctz >>> 3
    k ≤ 8 ∧ (j < k → lane w j ≠ 0) ∧ (k < 8 → lane w k = 0) ∧
    (k = 8 ↔ markers bits w = 0) := by
  unfold binary ones at safe
  unfold markers lane ones
  bv_decide

theorem flags (w j : Word) (ok : binary w) (i : j < 8) :
    lane w j = 0 ∨ lane w j = 1 := by
  unfold binary ones at ok
  unfold lane
  bv_decide

theorem flagWord (w : Word) (ok : ∀ j, j < 8 → lane w j = 0 ∨ lane w j = 1) :
    binary w := by
  have h0 := ok 0 (by decide)
  have h1 := ok 1 (by decide)
  have h2 := ok 2 (by decide)
  have h3 := ok 3 (by decide)
  have h4 := ok 4 (by decide)
  have h5 := ok 5 (by decide)
  have h6 := ok 6 (by decide)
  have h7 := ok 7 (by decide)
  clear ok
  unfold lane at h0 h1 h2 h3 h4 h5 h6 h7
  unfold binary ones
  bv_decide

-- The original loop can increment only after observing a nonzero byte.
-- All other loop parameters are unchanged on that edge.
inductive Steps (data : Nat → Word) (n i : Nat) : Nat → Prop
  | start : Steps data n i i
  | next : Steps data n i j → j < n → data j ≠ 0 → Steps data n i (j+1)

def Stop (data : Nat → Word) (n j : Nat) := n ≤ j ∨ data j = 0

theorem run (h : Steps data n i j) (k : Nat) (fits : j + k ≤ n)
    (nz : ∀ x < k, data (j+x) ≠ 0) : Steps data n i (j+k) := by
  induction k with
  | zero => exact h
  | succ k ih =>
    exact Steps.next (j := j+k) (ih (by omega) (fun x hx => nz x (by omega))) (by omega) (nz k (by omega))

theorem indexBound (j : Word) (h : j ≤ 8) : j.toNat ≤ 8 := by
  exact BitVec.le_def.mp h

-- A complete word is in bounds on entry. Either we have the serial
-- stopping point or the distance to the end strictly decreases.
theorem batch (h : Steps data n i j) (fits : j+8 ≤ n) (bits : Bool) (w : Word)
    (value : ∀ x < 8, data (j+x) = lane w (BitVec.ofNat 64 x))
    (binaryBytes : bits = true → ∀ x < 8, data (j+x) = 0 ∨ data (j+x) = 1) :
    let k := ((markers bits w).ctz >>> 3).toNat
    j+k ≤ n ∧ Steps data n i (j+k) ∧
      (Stop data n (j+k) ∨ k = 8 ∧ n-(j+k) < n-j) := by
  have valid (b : bits = true) : binary w := by
    apply flagWord
    intro x hx
    have bound : x.toNat < 8 := BitVec.lt_def.mp hx
    have eq := value _ bound
    simp [BitVec.ofNat_toNat] at eq
    rw [← eq]
    exact binaryBytes b _ bound
  let k := (markers bits w).ctz >>> 3
  have bound := indexBound k (first bits w 0 valid).1
  change j+k.toNat ≤ n ∧ Steps data n i (j+k.toNat) ∧ _
  have nz (x : Nat) (hx : x < k.toNat) : data (j+x) ≠ 0 := by
    rw [value _ (by omega)]
    apply (first bits w _ valid).2.1
    rw [BitVec.lt_def, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
    exact hx
  refine ⟨by omega, run h _ (by omega) nz, ?_⟩
  by_cases full : k.toNat = 8
  · exact .inr ⟨full, show n-(j+k.toNat) < n-j by omega⟩
  have small : k.toNat < 8 := by omega
  have eq := value _ small
  simp [BitVec.ofNat_toNat] at eq
  exact .inl (.inr (eq.trans ((first bits w 0 valid).2.2.1 (BitVec.lt_def.mpr small))))

-- The trace records the start and width of every load in the actual LIR.
def loads (n result : Nat) : Nat → List (Nat × Nat) → Bool
  | i, [] => decide (result = i ∧ n ≤ i)
  | i, (atByte, size) :: rest =>
    decide (i = atByte ∧ size = (if i+8 ≤ n then 8 else 1) ∧ i+size ≤ n) &&
    if result < i+size then decide (i ≤ result ∧ rest = [])
    else loads n result (i+size) rest

theorem valid_loads (h : loads n result start reads = true) :
    ∀ pair ∈ reads, pair.1 + pair.2 ≤ n := by
  induction reads generalizing start with
  | nil => simp
  | cons pair rest ih =>
    rcases pair with ⟨i, w⟩
    simp only [loads, Bool.and_eq_true, decide_eq_true_eq] at h
    rcases h with ⟨⟨rfl, _, bound⟩, h⟩
    intro p hp
    rcases List.mem_cons.mp hp with rfl | tail
    · exact bound
    split at h
    · simp [(of_decide_eq_true h).2] at tail
    · exact ih h p tail

def get (xs : List Word) (i : Nat) : Word := xs[i]?.getD 0

def check (xs : List Word) (i j : Nat) (reads : List (Nat × Nat)) : Bool :=
  decide (i ≤ j ∧ j ≤ max i xs.length ∧ (xs.length ≤ j ∨ get xs j = 0)) &&
  (List.range (j-i)).all (fun x => get xs (i+x) != 0) && loads xs.length j i reads

theorem checked (h : check xs i j reads = true) :
    Steps (get xs) xs.length i j ∧ Stop (get xs) xs.length j ∧
    ∀ pair ∈ reads, pair.1+pair.2 ≤ xs.length := by
  simp only [check, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨⟨⟨lo, hi, stop⟩, before⟩, seen⟩ := h
  refine ⟨?_, stop, valid_loads seen⟩
  by_cases empty : i = j
  · subst j; exact .start
  have nz (x : Nat) (hx : x < j-i) : get xs (i+x) ≠ 0 :=
    bne_iff_ne.mp (List.all_eq_true.mp before x (List.mem_range.mpr hx))
  simpa [Nat.add_sub_of_le lo] using
    run (Steps.start (data := get xs) (n := xs.length) (i := i)) (j-i) (by omega) nz

end bytes
