import dartc.aarch64.arithmetic

namespace encoding

open arithmetic (Word field registers)

-- A64 DecodeBitMasks for a 64-bit logical immediate. The highest set bit
-- of N:NOT(imms) determines the element size. Replicate the rotated element.
def immediate (w : BitVec 32) : Option Word :=
  let s := field w 10 6
  let size := 2 ^ Nat.log2 (64 * field w 22 1 + (63 - s))
  let ones := s % size + 1
  let r := field w 16 6 % size
  let bits := 2 ^ ones - 1
  let element := (bits >>> r ||| bits <<< (size - r)) % 2 ^ size
  if size < 2 ∨ ones = size then none
  else some (BitVec.ofNat 64 (element * ((2 ^ 64 - 1) / (2 ^ size - 1))))

inductive Logic where
  | band | bor | xor
  deriving DecidableEq

def operation (w : BitVec 32) : Option Logic :=
  match field w 23 9 with
  | 0x124 => some .band
  | 0x164 => some .bor
  | 0x1a4 => some .xor
  | _ => none

def Logic.apply (op : Logic) (x y : Word) : Word :=
  match op with
  | .band => x &&& y
  | .bor => x ||| y
  | .xor => x ^^^ y

def logical (w : BitVec 32) (d n : Nat) (op : Logic) (mask : Word) : Bool :=
  registers w d n && operation w == some op && immediate w == some mask

def execute (w : BitVec 32) (x : Word) : Option Word := do
  return (← operation w).apply x (← immediate w)

theorem logical_sound (h : logical w d n op mask = true) (x : Word) :
    registers w d n = true ∧ execute w x = some (op.apply x mask) := by
  simp only [logical, Bool.and_eq_true, beq_iff_eq] at h
  obtain ⟨⟨regs, opcode⟩, decoded⟩ := h
  exact ⟨regs, by simp [execute, opcode, decoded]⟩

theorem logical_swapped (h : logical w d n op mask = true) (x : Word) :
    registers w d n = true ∧ execute w x = some (op.apply mask x) := by
  obtain ⟨r,e⟩ := logical_sound h x
  refine ⟨r, e.trans ?_⟩
  cases op <;> simp only [Logic.apply] <;> congr 1 <;> bv_decide

-- A PC-relative displacement in bytes, before sign extension.
structure Relative where
  origin : Nat
  raw : Nat
  bound : Nat

def Relative.destination (r : Relative) : Int :=
  if r.raw < r.bound then r.origin + (r.raw : Int)
  else r.origin + (r.raw : Int) - 2 * r.bound

-- Check opcodes and isolate the field independently of the assembler.
def arm (pc opcode word : Nat) : Option Relative :=
  if opcode = 0x14000000 ∨ opcode = 0x94000000 then
    if word / 2 ^ 26 = opcode / 2 ^ 26 then some ⟨pc, word % 2 ^ 26 * 4, 2 ^ 27⟩ else none
  else if word &&& 0xff00001f = opcode then
    some ⟨pc, word / 32 % 2 ^ 19 * 4, 2 ^ 20⟩
  else none

def little (a b c d : Nat) : Nat := a + b * 256 + c * 65536 + d * 16777216

def x86 (pc op : Nat) (bytes : List Nat) : Option Relative :=
  match bytes with
  | [o, a] =>
    if op ≠ 0xe8 ∧ o = op then some ⟨pc + 2, a, 128⟩ else none
  | [o, a, b, c, d] =>
    if (op = 0xeb ∧ o = 0xe9) ∨ (op = 0xe8 ∧ o = op) then
      some ⟨pc + 5, little a b c d, 2 ^ 31⟩
    else none
  | [0x0f, o, a, b, c, d] =>
    if 0x70 ≤ op ∧ op ≤ 0x7f ∧ o = op + 16 then
      some ⟨pc + 6, little a b c d, 2 ^ 31⟩
    else none
  | _ => none

-- The label and the assembler's remapped metadata must agree. Check the
-- unsigned field against the difference of positions in the final stream.
def branch (decoded : Option Relative) (target mapped : Nat) : Bool :=
  match decoded with
  | none => false
  | some r =>
    let delta := (target : Int) - r.origin
    decide (target = mapped ∧ -(r.bound : Int) ≤ delta ∧ delta < r.bound ∧
      (r.raw : Int) = if delta < 0 then delta + 2 * r.bound else delta)

theorem branch_sound (h : branch decoded target mapped = true) :
    ∃ r, decoded = some r ∧ r.destination = target ∧ target = mapped := by
  cases decoded with
  | none => contradiction
  | some r =>
    simp only [branch, decide_eq_true_eq] at h
    refine ⟨r, rfl, ?_, h.1⟩
    unfold Relative.destination
    split at h <;> split <;> omega

-- Decode a 64-bit LEA with a base register. Mod 00 with base 101 has
-- no base register, even when REX.B is set. Only RSP means no index.
structure Address where
  base : Nat
  index : Option Nat
  shift : Nat
  displacement : Int
  deriving DecidableEq

def displacement (mode : Nat) (bytes : List Nat) : Option Int :=
  match mode, bytes with
  | 0, [] => some 0
  | 1, [a] => some (BitVec.ofNat 8 a).toInt
  | 2, [a, b, c, d] => some (BitVec.ofNat 32 (little a b c d)).toInt
  | _, _ => none

def lea (bytes : List Nat) : Option (Nat × Address) := do
  let rex :: 0x8d :: rm :: rest := bytes | none
  guard (rex / 8 = 9)
  let dest := rex / 4 % 2 * 8 + rm / 8 % 8
  let mode := rm / 64
  let (base, index, shift, tail) ← if rm % 8 = 4 then do
      let sib :: tail := rest | none
      let i := rex / 2 % 2 * 8 + sib / 8 % 8
      pure (sib % 8, if i = 4 then none else some i, sib / 64, tail)
    else pure (rm % 8, none, 0, rest)
  guard (mode ≠ 0 ∨ base ≠ 5)
  return (dest, ⟨rex % 2 * 8 + base, index, shift, ← displacement mode tail⟩)

def address (bytes : List Nat) (d : Nat) (operand : Address) : Bool :=
  decide (lea bytes = some (d, operand))

def effective (registers : Nat → Word) (a : Address) : Word :=
  let index := a.index.elim 0 registers
  registers a.base + (index <<< a.shift) + BitVec.ofInt 64 a.displacement

theorem address_sound (h : address bytes d operand = true) (regs : Nat → Word) :
    (lea bytes).map (fun (r, a) => (r, effective regs a)) =
      some (d, effective regs operand) := by
  simp only [address, decide_eq_true_eq] at h
  rw [h]
  rfl

-- Byte offsets name a unique cell even after earlier pages are full.
def cell (pc : Nat) := (pc / 16384, pc % 16384)

theorem distinct (h : cell a = cell b) : a = b := by
  simp only [cell, Prod.mk.injEq] at h
  omega

theorem whole_word (aligned : pc % 4 = 0) : (cell pc).2 + 4 ≤ 16384 := by
  unfold cell
  omega

-- A range between two x64 branches can cross a page. Copying up to
-- the boundary strictly decreases the unconsumed part on every step.
theorem fragment (src len : Nat) (more : 0 < len) :
    let n := min len (16384 - (cell src).2)
    len - n < len ∧ src + n + (len - n) = src + len ∧
      ∀ j < n, cell (src+j) = ((cell src).1, (cell src).2+j) := by
  simp only [cell, Prod.mk.injEq]
  refine ⟨by omega, by omega, ?_⟩
  intro j before
  omega

-- The padding between branch sites is run-length encoded, so a patch
-- landing in the gap changes the certificate as well as its destination.
def pad (op len : Nat) (runs : List (Nat × Nat)) : Bool :=
  decide (runs = [(op,len)])

theorem pad_sound (ok : pad op len runs = true) :
    runs.flatMap (fun (x,n) => List.replicate n x) = List.replicate len op := by
  have h := of_decide_eq_true ok
  simp [h]

end encoding
