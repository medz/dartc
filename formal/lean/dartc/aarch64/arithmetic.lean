/-
`addConstant`, `shiftLeft` and `shiftRight` in pub/dartc_aarch64/lib/src/encoding.dart
encode the instructions that add, multiply and divide by a constant.
`adds_sound`, `multiplies_sound` and `divides_sound` prove that what the checkers accept
computes the operation for every input, and `dart run tool/formal.dart` makes Lean check
the words that dartc writes.
-/
import Std

namespace arithmetic

abbrev Word := BitVec 64

/-- The bits of `w` from `low`, `count` of them. -/
def field (w : BitVec 32) (low count : Nat) : Nat := (w.toNat >>> low) % 2 ^ count

def mask (n : Nat) : Word := BitVec.ofNat 64 (2 ^ n - 1)

/-- `mask n` is set in bit `i` exactly below `n`. -/
theorem mask_bit (h : i < 64) : (mask n)[i] = decide (i < n) := by
  rw [← BitVec.getLsbD_eq_getElem, mask, BitVec.getLsbD_ofNat]
  simp [h]

/-- What the A64 instruction `w` writes to Xd from Xn, for the 64-bit forms of
ADD and SUB (immediate) and of UBFM. -/
def exec (w : BitVec 32) (x : Word) : Option Word :=
  let immediate : Word := BitVec.ofNat 64 (field w 10 12 <<< (12 * field w 22 1))
  let r := field w 16 6
  let s := field w 10 6
  if field w 23 9 = 0x122 then some (x + immediate)
  else if field w 23 9 = 0x1A2 then some (x - immediate)
  else if field w 23 9 = 0x1A6 ∧ field w 22 1 = 1 then
    some (if r ≤ s then (x >>> r) &&& mask (s - r + 1) else (x &&& mask (s + 1)) <<< (64 - r))
  else none

/-- `w` writes Xd and reads Xn. -/
def registers (w : BitVec 32) (d n : Nat) : Bool := field w 0 5 = d && field w 5 5 = n

/-- `w` adds `c`: an ADD of it, or a SUB of its negation. -/
def adds (w : BitVec 32) (d n : Nat) (c : Word) : Bool :=
  let immediate : Word := BitVec.ofNat 64 (field w 10 12 <<< (12 * field w 22 1))
  registers w d n &&
    (field w 23 9 = 0x122 && immediate = c || field w 23 9 = 0x1A2 && -immediate = c)

/-- `w` is a 64-bit UBFM. -/
def ubfm (w : BitVec 32) : Bool := field w 23 9 = 0x1A6 && field w 22 1 = 1

/-- `w` is the UBFM that shifts left by `k`, and `c` is two to the `k`. -/
def multiplies (w : BitVec 32) (d n : Nat) (c : Word) : Bool :=
  let k := 63 - field w 10 6
  registers w d n && ubfm w && field w 16 6 = (64 - k) % 64 && c = BitVec.twoPow 64 k

/-- `w` is the UBFM that shifts right by `k`, and `c` is two to the `k`. -/
def divides (w : BitVec 32) (d n : Nat) (c : Word) : Bool :=
  registers w d n && ubfm w && field w 10 6 = 63 && c = BitVec.twoPow 64 (field w 16 6)

theorem if_pos' {c : Prop} [Decidable c] (h : c) {a b : α} : (if c then a else b) = a := by
  simp [h]

theorem if_neg' {c : Prop} [Decidable c] (h : ¬c) {a b : α} : (if c then a else b) = b := by
  simp [h]

theorem field_lt (w : BitVec 32) (low count : Nat) : field w low count < 2 ^ count :=
  Nat.mod_lt _ (Nat.two_pow_pos _)

theorem adds_sound (accepted : adds w d n c = true) (x : Word) : exec w x = some (x + c) := by
  simp only [adds, registers, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at accepted
  obtain ⟨-, ⟨add, rfl⟩ | ⟨sub, rfl⟩⟩ := accepted
  · simp [exec, add]
  · simp [exec, sub, BitVec.sub_eq_add_neg]

/-- Masking the bits that a left shift by `k` drops changes nothing. -/
theorem masked_left (x : Word) (hk : k < 64) : (x &&& mask (64 - k)) <<< k = x <<< k := by
  ext i hi
  simp only [BitVec.getElem_shiftLeft, BitVec.getElem_and]
  by_cases h : i < k
  · simp [h]
  · simp [h, mask_bit (show i - k < 64 by omega)]; omega

/-- A right shift by `k` leaves the top `k` bits clear. -/
theorem masked_right (x : Word) (hk : k < 64) : (x >>> k) &&& mask (64 - k) = x >>> k := by
  ext i hi
  simp only [BitVec.getElem_ushiftRight, BitVec.getElem_and, mask_bit hi]
  by_cases h : i < 64 - k
  · simp [h]
  · simp only [h, decide_false, Bool.and_false, Bool.false_eq]
    exact BitVec.getLsbD_of_ge x _ (by omega)

/-- What a UBFM writes. -/
theorem exec_ubfm (shape : ubfm w = true) (x : Word) : exec w x =
    some (if field w 16 6 ≤ field w 10 6 then
      (x >>> field w 16 6) &&& mask (field w 10 6 - field w 16 6 + 1)
    else (x &&& mask (field w 10 6 + 1)) <<< (64 - field w 16 6)) := by
  simp only [ubfm, Bool.and_eq_true, decide_eq_true_eq] at shape
  simp [exec, shape.1, shape.2]

theorem multiplies_sound (accepted : multiplies w d n c = true) (x : Word) :
    exec w x = some (x * c) := by
  simp only [multiplies, registers, Bool.and_eq_true, decide_eq_true_eq] at accepted
  obtain ⟨⟨⟨-, shape⟩, immr⟩, rfl⟩ := accepted
  have s := field_lt w 10 6
  rw [exec_ubfm shape, ← BitVec.shiftLeft_eq_mul_twoPow, immr]
  by_cases zero : field w 10 6 = 63
  · simp only [zero, Nat.sub_self, BitVec.shiftLeft_zero]
    congr 1
    ext i hi
    simp [mask_bit hi, hi]
  · rw [if_neg' (by omega), show field w 10 6 + 1 = 64 - (63 - field w 10 6) by omega,
      show 64 - (64 - (63 - field w 10 6)) % 64 = 63 - field w 10 6 by omega]
    exact congrArg some (masked_left x (by omega))

theorem divides_sound (accepted : divides w d n c = true) (x : Word) :
    exec w x = some (x / c) := by
  simp only [divides, registers, Bool.and_eq_true, decide_eq_true_eq] at accepted
  obtain ⟨⟨⟨-, shape⟩, imms⟩, rfl⟩ := accepted
  have r := field_lt w 16 6
  rw [exec_ubfm shape, BitVec.udiv_twoPow_eq_of_lt (by omega), imms, if_pos' (by omega),
    show 63 - field w 16 6 + 1 = 64 - field w 16 6 by omega]
  exact congrArg some (masked_right x (by omega))

end arithmetic
