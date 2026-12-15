import dartc.optimize.counts

namespace packed
open mir

-- Only bulk users may observe the array. In particular its address
-- cannot leave by a return or an argument to another block.
def bulk (a n : Nat) : Op → Bool
  | .other 44 [p,_,m] | .other 52 [p,_,m] => decide (p = a ∧ m = n)
  | .other 53 [p,_,_,_] | .other 54 [p,_,_,_] => p == a
  | _ => false

def privateArray (f : Fn) (a n : Nat) : Bool :=
  decide ((a,Op.other 32 [n]) ∈ f.flatMap Block.defs) &&
    f.all fun b => decide (a ∉ b.term.inputs) &&
      b.defs.all fun (_,op) => decide (a ∉ op.inputs) || bulk a n op

theorem confined (h : privateArray f a n = true) (atBody : b ∈ f) :
    (a,Op.other 32 [n]) ∈ f.flatMap Block.defs ∧ a ∉ b.term.inputs ∧
    ∀ d ∈ b.defs, a ∈ d.2.inputs → bulk a n d.2 = true := by
  simp only [privateArray, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    Bool.or_eq_true, Prod.forall] at h
  refine ⟨h.1, (h.2 _ atBody).1, ?_⟩
  rintro ⟨i,op⟩ mem use
  exact ((h.2 _ atBody).2 i op mem).resolve_left (fun no => no use)

def payload (n : Nat) := (n + 7) / 8
def extent (n : Nat) := (payload n + 7) / 8 * 8

theorem size (valid : n < 2^63) :
    n + 7 < 2^64 ∧ payload n < 2^63 ∧ extent n = (n + 63) / 64 * 8 ∧
    n ≤ 8 * extent n ∧ 8 * extent n < n + 64 := by
  unfold extent payload; omega

theorem word (live : i < n) :
    8 * (i / 64) + 8 ≤ extent n ∧ i = i / 64 * 64 + i % 64 := by
  unfold extent payload; omega

theorem window (fits : i + 63 < n) :
    i / 8 + 8 ≤ payload n ∧ i % 8 + 56 < 64 := by
  unfold payload; omega

-- A single unsigned comparison rejects a zero stride, whose
-- predecessor wraps, as well as every stride too large for two bits.
theorem dense (d : Word) : d - 1 < 56 ↔ 1 ≤ d ∧ d ≤ 56 := by
  bv_decide

theorem guarded (i n : Nat) (current : i ≤ 2^36 + 112) (valid : n ≤ 2^36) :
    let cut := ((n : Int) - 1) - 63
    (-(2^63) ≤ cut) ∧ cut < 2^63 ∧ i < 2^63 ∧
    (¬ (cut < i) ↔ i + 63 < n) := by
  dsimp
  omega

-- The length is already checked against zero and the backing store.
-- A wrapped successor of the maximum signed word cannot reach this path.
theorem inclusive (last i : Word) (valid : 0 ≤ (last+1).toInt)
    (bounded : (last+1).toInt ≤ 2^36) :
    (¬ (last.toInt < i.toInt) ↔ i.toInt < (last+1).toInt) ∧
    (last+64).toInt = (last+1).toInt + 63 := by
  have positive : ¬ (last+1).slt 0 := by
    simpa [BitVec.slt_iff_toInt_lt] using valid
  have ok : ¬ last.saddOverflow 1 := by bv_decide
  have eq := BitVec.toInt_add_of_not_saddOverflow ok
  rw [show (1 : Word).toInt = 1 by decide] at eq
  constructor
  · omega
  · rw [show last+64 = last+1+63 by bv_decide]
    generalize last+1 = n at valid bounded ⊢
    rw [BitVec.toInt_add_of_not_saddOverflow (by simp [BitVec.saddOverflow]; omega)]
    rfl

-- Visit the word containing the first index and stop before the
-- rounded length. Even an empty partial suffix reads only padding.
theorem suffix (start n : Nat) (inside : start ≤ n) (valid : n ≤ 2^36) :
    let first := start / 64
    let stop := (n+63) / 64
    first ≤ stop ∧ 8 * stop = extent n ∧ stop < 2^63 ∧
    ∀ i, first ≤ i → i < stop →
      8 * i + 8 ≤ extent n ∧ stop-(i+1) < stop-i ∧
      ∀ bit < 64, (start ≤ 64*i+bit ↔ (i = first → start % 64 ≤ bit)) := by
  unfold extent payload
  dsimp
  constructor
  · omega
  refine ⟨by omega, by omega, ?_⟩
  intro i lo hi
  refine ⟨by omega, by omega, ?_⟩
  intro bit lane
  omega

theorem prefixMask (w : Word) (skip bit : Nat) (lane : bit < 64) :
    (w &&& ((-1 : Word) <<< skip)).getLsbD bit = true ↔
      skip ≤ bit ∧ w.getLsbD bit = true := by
  rw [BitVec.getLsbD_and, BitVec.getLsbD_shiftLeft, Bool.and_eq_true]
  rw [show (-1 : Word) = ~~~(0 : Word) by decide, BitVec.getLsbD_not]
  simp [lane, show bit-skip < 64 by omega, and_comm]

theorem padding (i n : Nat) (live : i < n) (a : Nat → Bool)
    (clear : ∀ k, n ≤ k → k < 8 * extent n → a k = false)
    (full : ∀ k, i ≤ k → k < i / 64 * 64 + 64 → a k = true) :
    i / 64 * 64 + 64 ≤ n := by
  have limit := (word live).1
  apply Nat.le_of_not_gt
  intro beyond
  have eq := clear n (Nat.le_refl _) (by omega)
  rw [full n (by omega) (by omega)] at eq
  contradiction

-- The first match in the suffix of the word, or 64 on a miss.
def hits (w skip : Word) := (~~~w) &&& ((-1 : Word) <<< skip)

theorem search (w skip k : Word) (bound : skip < 64) :
    let atBit := (hits w skip).ctz
    skip ≤ atBit ∧ atBit ≤ 64 ∧
    (skip ≤ k → k < atBit → (w >>> k) &&& 1 = 1) ∧
    (atBit < 64 → (w >>> atBit) &&& 1 = 0) ∧
    (atBit = 64 ↔ hits w skip = 0) := by
  unfold hits
  bv_decide

-- Each step sets the bit at the current offset and advances by one stride.
inductive Formed (d : Nat) : Nat → Word → Prop where
  | start : Formed d 0 0
  | mark {k m} : Formed d k m → k ≤ 56 → Formed d (k+d) (m ||| ((1 : Word) <<< k))

theorem progress (d k : Nat) (positive : 0 < d) (fits : k ≤ 56) :
    57 - (k + d) < 57 - k := by omega

theorem aligned (offset d j : Nat) (h : offset % d = 0) :
    (offset+j) % d = j % d := by
  rw [Nat.add_mod, h, Nat.zero_add, Nat.mod_mod]

theorem formed (h : Formed d k m) (positive : 0 < d) :
    k % d = 0 ∧ ∀ j < 64, m.getLsbD j = true ↔ j < k ∧ j % d = 0 := by
  induction h with
  | start => simp
  | @mark offset bits _ fits ih =>
    refine ⟨by rw [aligned _ _ _ ih.1, Nat.mod_self], ?_⟩
    intro j bound
    have column : (1 : Word).getLsbD (j-offset) = decide (j-offset = 0) := by
      change (1#64).getLsbD _ = _
      rw [BitVec.getLsbD_one]; simp
    rw [BitVec.getLsbD_or, BitVec.getLsbD_shiftLeft, column, Bool.or_eq_true, ih.2 j bound]
    simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_false_iff_not, decide_eq_true_eq]
    by_cases same : offset ≤ j ∧ j < offset + d
    · have eq := aligned _ _ (j-offset) ih.1
      rw [Nat.add_sub_of_le same.1, Nat.mod_eq_of_lt (show j - offset < d by omega)] at eq
      omega
    · omega

theorem window_bit (h : Formed d k m) (positive : 0 < d)
    (skip j : Nat) (small : skip < 8) (lane : j < 64) :
    (m <<< skip).getLsbD j = true ↔ skip ≤ j ∧ j-skip < k ∧ (j-skip) % d = 0 := by
  rw [BitVec.getLsbD_shiftLeft, Bool.and_eq_true, (formed h positive).2 _ (by omega)]
  simp [lane]

theorem update (m w : Word) (flag : Bool) (j : Nat) (bound : j < 64) :
    (if flag then w ||| m else w &&& ~~~m).getLsbD j =
      if m.getLsbD j then flag else w.getLsbD j := by
  cases flag <;> simp only [Bool.false_eq_true, ↓reduceIte, BitVec.getLsbD_or, BitVec.getLsbD_and,
    BitVec.getLsbD_not] <;> cases h : m.getLsbD j <;> simp [bound]

-- Every selected position in the advance fits the current store.
-- Adding that advance translates the same progression to the next window.
theorem coverage (h : Formed d k m) (positive : 0 < d) (small : d ≤ 56)
    (ended : 56 < k) :
    57 ≤ k ∧ k ≤ 112 ∧ (∀ j, (k+j) % d = j % d) ∧
    ∀ j < k, j % d = 0 → j ≤ 56 := by
  cases h with
  | start => omega
  | @mark offset bits path fits =>
    have origin := (formed path positive).1
    refine ⟨by omega, by omega, (fun j => aligned _ _ j (by rw [aligned _ _ _ origin, Nat.mod_self])), ?_⟩
    intro j bound step
    by_cases before : j < offset
    · omega
    have eq := aligned _ _ (j-offset) origin
    rw [Nat.add_sub_of_le (by omega), Nat.mod_eq_of_lt (show j - offset < d by omega)] at eq
    omega

-- Positive steps cannot loop on the same word. For a zero step the
-- pair loop keeps writing the same value and repeats without exiting.
theorem pair_progress (i d n : Nat) (enters : i + d < n) (cap : n ≤ 2^36) :
    i + 2*d < 2^63 ∧ (d = 0 → i + 2*d = i) ∧
    (0 < d → n - (i + 2*d) < n - i) := by omega

def bytesOnes (w : Word) :=
  let p := w - ((w >>> 1) &&& 0x5555555555555555)
  let n := (p &&& 0x3333333333333333) + ((p >>> 2) &&& 0x3333333333333333)
  (n + (n >>> 4)) &&& 0x0f0f0f0f0f0f0f0f

def ones (w : Word) := ((bytesOnes w) * 0x0101010101010101) >>> 56

theorem population (w : Word) : ones w = w.cpop := by
  unfold ones bytesOnes
  bv_decide

-- Start with all flags opposite the written value. Padding is zero
-- regardless of the logical value. The expected array uses scalar indices.
def flag (n first stride : Nat) (value : Bool) (j : Nat) : Bool :=
  if j ≥ n then false
  else if first ≤ j ∧ (j - first) % stride = 0 then value else !value

def stored (ws : List Word) (j : Nat) : Bool :=
  (ws[j/64]?.getD 0).getLsbD (j%64)

def zeros (n start : Nat) (a : Nat → Bool) :=
  ((List.range (n-start)).filter fun i => !a (start+i)).length

structure Trace where
  bytes : Nat
  body : List Word
  accesses : List (Int × Nat)
  hit : Nat
  count : Nat

def agrees (n start d seek : Nat) (v : Bool) (t : Trace) : Bool :=
  let a := flag n start d v
  decide (seek ≤ t.hit ∧ t.hit ≤ n ∧ 0 < d ∧
    t.bytes = payload n ∧ t.body.length * 8 = extent n ∧
    (t.hit < n → a t.hit = false) ∧ t.count = zeros n seek a) &&
    (List.range (8 * extent n)).all (fun j => stored t.body j == a j) &&
    (List.range (t.hit - seek)).all (fun j => a (seek+j)) &&
    t.accesses.all (fun (i,len) => decide (0 ≤ i ∧ len = 8 ∧ i.toNat + len ≤ extent n))

theorem checked (ok : agrees n start d seek v t = true) :
    let a := flag n start d v
    t.bytes = payload n ∧ t.body.length * 8 = extent n ∧
    (∀ j < 8 * extent n, stored t.body j = a j) ∧
    (∀ i len, (i,len) ∈ t.accesses → 0 ≤ i ∧ len = 8 ∧ i.toNat + len ≤ extent n) ∧
    (∀ j, seek ≤ j → j < t.hit → a j = true) ∧
    (t.hit = n ∨ (t.hit < n ∧ a t.hit = false)) ∧ t.count = zeros n seek a := by
  simp only [agrees, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    List.mem_range, beq_iff_eq, Prod.forall] at ok
  obtain ⟨⟨⟨⟨lo,hi,_,size,extent,stop,total⟩, bits⟩, prefixBits⟩, safe⟩ := ok
  refine ⟨size, extent, bits, safe, ?_, ?_, total⟩
  · intro j first endAt
    simpa [Nat.add_sub_of_le first] using prefixBits (j-seek) (by omega)
  · exact (Nat.eq_or_lt_of_le hi).imp_right fun h => ⟨h, stop h⟩

end packed
