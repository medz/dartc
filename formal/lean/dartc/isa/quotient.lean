import dartc.aarch64.control
import dartc.isa.encoding

namespace quotient

private abbrev bound : Nat := 2 ^ 63
private abbrev base : Nat := 2 ^ 64

-- Round a scaled reciprocal upward. At the largest magnitude the error
-- must be at most one unit in the numerator of the original division.
def valid (d m s : Nat) (limit : Nat := bound) : Bool :=
  0 < d && m < base && 0 < s && s < m * d && (m * d - s) * limit ≤ s

-- The trial shift increases on each continuation. At log2 d even the
-- largest possible gap fits, and the next doubling is unnecessary.
theorem stops (d r : Nat) : d - r ≤ 2 * 2 ^ d.log2 := by
  have lt : d < 2 ^ (d.log2 + 1) := Nat.lt_log2_self
  rw [Nat.pow_succ] at lt
  omega

theorem start (d : Nat) :
    let u := 2 ^ 32
    let t := u % d * u
    t % d + d * (u / d * u + t / d) = base := by
  intro u t
  rw [Nat.mul_add, Nat.add_left_comm, Nat.mod_add_div, ← Nat.mul_assoc,
    ← Nat.add_mul, Nat.div_add_mod]
  exact Nat.pow_add 2 32 32 |>.symm

theorem advance (current : r + d * q = s) (small : r < d) :
    let carry := if d ≤ 2 * r then 1 else 0
    2 * r - d * carry + d * (2 * q + carry) = s * 2 ∧ 2 * r - d * carry < d := by
  dsimp only
  rw [Nat.mul_add, Nat.mul_left_comm d 2 q]
  split <;> simp only [Nat.mul_one, Nat.mul_zero] <;> omega

theorem result (current : r + d * q = base * 2 ^ k) (small : r < d)
    (bounded : d < base) (power : 2 ^ k < d) (stop : d - r ≤ 2 * 2 ^ k) :
    valid d (q + 1) (base * 2 ^ k) = true := by
  have pos := Nat.pow_pos (n := k) (by decide : 0 < 2)
  have cap : base * (2 ^ k + 1) ≤ base * d := Nat.mul_le_mul_left base power
  rw [Nat.mul_add, Nat.mul_one] at cap
  have product : (q + 1) * d = base * 2 ^ k + (d - r) := by
    rw [Nat.add_mul, Nat.one_mul, Nat.mul_comm q d]
    omega
  have fitsWord : q + 1 < base := by
    apply Nat.lt_of_mul_lt_mul_right (a := d)
    omega
  simp only [valid, Bool.and_eq_true, decide_eq_true_eq, product]
  refine ⟨⟨⟨⟨by omega, fitsWord⟩, Nat.mul_pos (by decide) pos⟩, by omega⟩, ?_⟩
  rw [Nat.add_sub_cancel_left]
  have e := Nat.mul_le_mul_right bound stop
  rw [Nat.mul_right_comm] at e
  exact e

theorem interval (h : valid d m s limit = true) (y : Nat) (mag : y ≤ limit) :
    y / d * s ≤ y * m ∧ (0 < y → y / d * s < y * m) ∧
    y * m ≤ (y / d + 1) * s ∧ (y < limit → y * m < (y / d + 1) * s) := by
  simp only [valid, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨⟨⟨⟨hd, _⟩, _⟩, round⟩, error⟩ := h
  have left : (y / d * s) * d ≤ y * s := by
    rw [Nat.mul_right_comm]
    exact Nat.mul_le_mul_right s (Nat.div_mul_le_self y d)
  have right : (y + 1) * s ≤ (y / d + 1) * s * d := by
    rw [Nat.mul_right_comm, Nat.add_mul (y / d), Nat.one_mul, Nat.mul_comm (y / d)]
    exact Nat.mul_le_mul_right s (by
      have := Nat.div_add_mod y d
      have := Nat.mod_lt y hd
      omega)
  have split : y * m * d = y * s + (m * d - s) * y := by
    rw [Nat.mul_assoc, Nat.mul_comm (m * d - s), ← Nat.mul_add, Nat.add_sub_of_le (by omega)]
  rw [Nat.add_mul, Nat.one_mul] at right
  refine ⟨Nat.le_of_mul_le_mul_right ?_ hd, fun hy => Nat.lt_of_mul_lt_mul_right (a := d) ?_,
    Nat.le_of_mul_le_mul_right ?_ hd, fun hy => Nat.lt_of_mul_lt_mul_right (a := d) ?_⟩
  · rw [split]
    omega
  · rw [split]
    exact Nat.lt_of_le_of_lt left (Nat.lt_add_of_pos_right (Nat.mul_pos (by omega) hy))
  · rw [split]
    exact Nat.le_trans (Nat.add_le_add_left (Nat.le_trans (Nat.mul_le_mul_left _ mag) error) _) right
  · rw [split]
    exact Nat.lt_of_lt_of_le (Nat.add_lt_add_left
      (Nat.lt_of_lt_of_le (Nat.mul_lt_mul_of_pos_left hy (by omega)) error) _) right

-- The positive bound is strict. At -2^63 equality is harmless, because
-- arithmetic shift rounds down and the sign bit adds one.
theorem rounded (h : valid d m s = true) (x : Int)
    (lo : -(bound : Int) ≤ x) (hi : x < bound) :
    x * m / s + (if x < 0 then 1 else 0) = x.tdiv d := by
  cases x with
  | ofNat y =>
    change (y : Int) < bound at hi
    obtain ⟨low, _, _, high⟩ := interval h y (by omega)
    have div := Nat.div_eq_of_lt_le low (high (by omega))
    change (y : Int) * m / s + (if (y : Int) < 0 then 1 else 0) = (y : Int).tdiv d
    simp only [Int.not_lt.mpr (Int.natCast_nonneg y), ↓reduceIte, Int.add_zero]
    rw [← Int.natCast_mul, ← Int.natCast_ediv, div, Int.ofNat_tdiv]
  | negSucc y =>
    obtain ⟨_, low, high, _⟩ := interval h y.succ (by omega)
    have low' := low (by omega)
    have div : (y.succ * m - 1) / s = y.succ / d :=
      Nat.div_eq_of_lt_le (by omega) (by omega)
    have hs : 0 < (s : Int) := by
      simp only [valid, Bool.and_eq_true, decide_eq_true_eq] at h
      omega
    simp only [Int.negSucc_lt_zero, ↓reduceIte]
    rw [Int.negSucc_mul_ofNat,
      show -(↑(y.succ * m) : Int) = Int.negSucc (y.succ * m - 1) by omega,
      Int.negSucc_ediv _ hs,
      show (↑(y.succ * m - 1) : Int).ediv s = ↑((y.succ * m - 1) / s)
        from (Int.natCast_ediv ..).symm,
      div, Int.ofNat_tdiv,
      Int.negSucc_eq, ← Int.natCast_succ, Int.neg_tdiv]
    omega

-- A signed multiply-high sees the high bit as negative. Adding the
-- dividend restores the unsigned multiplier before the final shift.
def high (x : Int) (m : Nat) : Int :=
  if m < bound then x * m / base else x * ((m : Int) - base) / base + x

theorem high_eq (x : Int) (m : Nat) : high x m = x * m / base := by
  unfold high
  split
  · rfl
  · rw [← Int.add_mul_ediv_right _ _ (by decide : (base : Int) ≠ 0),
      Int.mul_sub, Int.sub_add_cancel]

theorem fits (h : valid d m s = true) (x : Int)
    (lo : -(bound : Int) ≤ x) (hi : x < bound) :
    -(bound : Int) ≤ high x m ∧ high x m < bound := by
  simp only [valid, Bool.and_eq_true, decide_eq_true_eq] at h
  have smaller : (m : Int) ≤ base := by omega
  have pos : 0 < (base : Int) := by decide
  rw [high_eq]
  constructor
  · rw [Int.le_ediv_iff_mul_le pos]
    exact Int.le_trans (Int.mul_le_mul_of_nonpos_left (by decide) smaller)
      (Int.mul_le_mul_of_nonneg_right lo (by omega))
  · apply Int.ediv_lt_of_lt_mul pos
    exact Int.lt_of_le_of_lt (Int.mul_le_mul_of_nonneg_right (Int.le_of_lt hi) (by omega))
      (Int.mul_lt_mul_of_pos_left (by omega) (by decide))

def divide (x : Int) (m k : Nat) : Int :=
  high x m / ↑(2 ^ k : Nat) + if x < 0 then 1 else 0

theorem exact_division (h : valid d m (base * 2 ^ k) = true) (x : Int)
    (lo : -(bound : Int) ≤ x) (hi : x < bound) :
    divide x m k = x.tdiv d ∧ x + divide x m k * (-(d : Int)) = x.tmod d := by
  have div : divide x m k = x.tdiv d := by
    rw [divide, high_eq, Int.ediv_ediv_of_nonneg (by decide), ← Int.natCast_mul]
    exact rounded h x lo hi
  exact ⟨div, by rw [div, Int.tmod_def, Int.mul_neg, Int.mul_comm, Int.sub_eq_add_neg]⟩

private def load (r : Nat) (code : List Nat) : Option Nat := do
  let first :: rest := code | none
  let .movWide inv false dst v shift := control.decode 0 first | none
  guard (dst == r)
  let mut value := control.wide inv false 0 v shift
  for word in rest do
    let .movWide false true to part pos := control.decode 0 word | none
    guard (to == r)
    value := control.wide false true value part pos
  return value.toNat

def corrected (d : Nat) (r : Int) : BitVec 64 :=
  let w := BitVec.ofInt 64 r
  w + (BitVec.ofNat 64 d &&& w.sshiftRight 63)

-- MSUB leaves the truncating remainder. The shifted AND selects the
-- divisor exactly when the remainder is negative, including at -2^63.
theorem euclidean (pos : 0 < d) (small : d < 2 ^ 31) (x : Int) :
    corrected d (x.tmod d) = BitVec.ofInt 64 (x % d) := by
  have p : 0 < (d : Int) := by omega
  have low := Int.lt_tmod_of_pos x p
  have high := Int.tmod_lt_of_pos x p
  have sign (w a : BitVec 64) :
      (a &&& w.sshiftRight 63) = if w.msb then a else 0 := by bv_decide
  have fits := BitVec.toInt_ofInt_eq_self (w := 64) (n := x.tmod d)
    (by decide) (by omega) (by omega)
  have rem := Int.emod_eq_tmod (a := x) (b := d)
  have lo := Int.emod_nonneg x (Int.ne_of_gt p)
  have hi := Int.emod_lt_of_pos x p
  rw [Int.natAbs_natCast] at rem
  simp only [corrected, sign, BitVec.msb_eq_toInt, fits, decide_eq_true_eq]
  split at rem
  · simp [show ¬ x.tmod d < 0 by omega, rem]
  · rw [ite_eq_left (by omega), rem, BitVec.ofInt_add, BitVec.ofInt_natCast]

-- X14 holds the divisor, X19 the dividend and X7 the quotient.
-- X0 receives the remainder. X1 holds the adjustment before ADD.
def arm (d m k : Nat) (code : List Nat) : Bool :=
  let tail := [0x9b477e67] ++ (if m ≥ bound then [0x8b1300e7] else []) ++
    (if k = 0 then [] else [0x9340fce7 + k * 65536]) ++
    [0xcb93fce7, 0x9b0ecce0, 0x8a80fdc1, 0x8b010000]
  let split := if d < 65536 ∨ d % 65536 = 0 then 1 else 2
  let endLoad := code.length - tail.length
  let factor := (code.take endLoad).drop split
  let short := match factor with
    | [mask, 0x910004e7] =>
      encoding.logical (BitVec.ofNat 32 mask) 7 31 .bor (BitVec.ofNat 64 (m - 1))
    | _ => false
  load 14 (code.take split) == some d && (load 7 factor == some m || short) &&
    code.drop endLoad == tail

private def bytes (n x : Nat) : List Nat :=
  (List.range n).map fun i => x / 256 ^ i % 256

private def setup (d : Nat) :=
  [0x41, 0xbb] ++ bytes 4 d ++ [0x4c, 0x89, 0xe0, 0x49, 0x89, 0xd2]

private def residual (d : Nat) :=
  let product := if d ≤ 128 then [0x6b, 0xd0, 256 - d]
    else [0x69, 0xd0] ++ bytes 4 (2 ^ 32 - d)
  [0x48] ++ product ++ [0x4c, 1, 0xe2]

-- R11 holds the divisor, R12 the preserved dividend. RAX and RDX
-- receive quotient and remainder. A positive divisor excludes -1.
def amd (d m k : Nat) (code : List Nat) : Bool :=
  let tail := [0x48, 0xba] ++ bytes 8 m ++ [0x48, 0xf7, 0xea] ++
    (if m ≥ bound then [0x4c, 1, 0xe2] else []) ++
    [0x4c, 0x89, 0xe0, 0x48, 0xc1, 0xe8, 63] ++
    (if k = 0 then [] else [0x48, 0xc1, 0xfa, k]) ++
    [0x48, 1, 0xd0] ++ residual d
  code == setup d ++ tail

private def scale (d : Nat) := 2 ^ (31 + d.log2)
private def multiplier (d : Nat) := scale d / d + 1

-- The divisor lies strictly between powers of two. The rounded
-- multiplier fits IMUL's signed immediate, even at the largest divisor.
theorem low_factor (lo : 2 ^ d.log2 < d) (hi : d < 2^31) :
    multiplier d < 2^31 ∧ valid d (multiplier d) (scale d) (2^30) = true := by
  have pow := Nat.pow_pos (n := d.log2) (by decide : 0 < 2)
  have pos : 0 < d := by omega
  have upper : d < 2^(d.log2 + 1) := Nat.lt_log2_self
  rw [Nat.pow_succ] at upper
  have s : scale d = 2^31 * 2^d.log2 := Nat.pow_add _ _ _
  have fits : multiplier d < 2^31 := by
    have b : scale d / d < 2^31 - 1 := (Nat.div_lt_iff_lt_mul pos).mpr (by omega)
    unfold multiplier
    omega
  have split := Nat.div_add_mod (scale d) d
  have rest := Nat.mod_lt (scale d) pos
  have product : multiplier d * d = scale d + (d - scale d % d) := by
    rw [multiplier, Nat.add_mul, Nat.one_mul, Nat.mul_comm (scale d / d)]
    omega
  refine ⟨fits, ?_⟩
  simp only [valid, base, Bool.and_eq_true, decide_eq_true_eq]
  omega

-- TEST sign extends its immediate. The zero flag accepts precisely the
-- unsigned inputs for which the low product contains the entire product.
private abbrev narrow (w : BitVec 64) := (w &&& 0xffffffffc0000000#64) = 0

def selected (d : Nat) (w : BitVec 64) : Int :=
  if narrow w then ↑(w.toNat * multiplier d / scale d) else w.toInt.tdiv d

-- Both paths exit at the same address, even when the jump over the
-- unused overflow arm has to grow. Measure each displacement from
-- the end of its own instruction.
private def skip (n : Nat) : List Nat :=
  if n < 128 then [0xeb,n] else [0xe9] ++ bytes 4 n

def guarded (d gap : Nat) (code : List Nat) : Bool :=
  let low := [0x49, 0x69, 0xc4] ++ bytes 4 (multiplier d) ++
    [0x48, 0xc1, 0xe8, 31 + d.log2] ++ residual d
  let exit := if gap = 0 then [] else skip gap ++ List.replicate gap 0xcc
  let wide := [0x48, 0x99, 0x49, 0xf7, 0xfb] ++ exit
  let fast := low ++ skip wide.length
  decide (2^d.log2 < d ∧ d < 2^31 ∧ 31 + d.log2 < 64 ∧
    fast.length < 128 ∧ wide.length < 2^31) &&
    code == setup d ++ [0x48, 0xa9, 0, 0, 0, 0xc0, 0x75, fast.length] ++ fast ++ wide

theorem guarded_sound (h : guarded d gap code = true) (w : BitVec 64) :
    0 < d ∧ multiplier d < 2^31 ∧
    (narrow w → w.toNat * multiplier d < 2^63) ∧
    selected d w = w.toInt.tdiv d ∧
    w.toInt + selected d w * (-(d : Int)) = w.toInt.tmod d := by
  simp only [guarded, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨⟨lo, hi, _⟩, _⟩ := h
  have ⟨fits, valid⟩ := low_factor lo hi
  have test : narrow w ↔ w < 0x40000000#64 := by unfold narrow; bv_decide
  rw [BitVec.lt_def] at test
  change narrow w ↔ w.toNat < 2^30 at test
  have exactQ : selected d w = w.toInt.tdiv d := by
    unfold selected
    split
    · rename_i small
      have mag := test.mp small
      have ⟨low, _, _, high⟩ := interval valid w.toNat (by omega)
      rw [Nat.div_eq_of_lt_le low (high mag), BitVec.toInt_eq_toNat_of_lt (by omega),
          Int.ofNat_tdiv]
    · rfl
  refine ⟨Nat.lt_of_le_of_lt (Nat.zero_le _) lo, fits, ?_, exactQ, ?_⟩
  · intro small
    have := Nat.mul_le_mul (Nat.le_of_lt (test.mp small)) (Nat.le_of_lt fits)
    omega
  · rw [exactQ, Int.tmod_def, Int.mul_neg, Int.mul_comm, Int.sub_eq_add_neg]

def accepts (d m k : Nat) (a x : List Nat) : Bool :=
  d < 2 ^ 31 && k < 31 && valid d m (base * 2 ^ k) && arm d m k a && amd d m k x

theorem sound (ok : accepts d m k a b = true) (x : Int)
    (lo : -(bound : Int) ≤ x) (hi : x < bound) :
    arm d m k a = true ∧ amd d m k b = true ∧ d % base ≠ base - 1 ∧
    (-(bound : Int) ≤ high x m ∧ high x m < bound) ∧
    divide x m k = x.tdiv d ∧ x + divide x m k * (-(d : Int)) = x.tmod d ∧
    corrected d (x + divide x m k * (-(d : Int))) = BitVec.ofInt 64 (x % d) := by
  simp only [accepts, Bool.and_eq_true] at ok
  obtain ⟨⟨⟨⟨hd, _⟩, h⟩, ha⟩, hb⟩ := ok
  have small : d < 2 ^ 31 := of_decide_eq_true hd
  have safe : d % base ≠ base - 1 := by unfold base; omega
  have ⟨div, rem⟩ := exact_division h x lo hi
  have pos : 0 < d := by
    simp only [valid, Bool.and_eq_true, decide_eq_true_eq] at h
    exact h.1.1.1.1
  exact ⟨ha, hb, safe, fits h x lo hi, div, rem, by rw [rem]; exact euclidean pos small x⟩

end quotient
