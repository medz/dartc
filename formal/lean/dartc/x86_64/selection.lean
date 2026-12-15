import dartc.isa.encoding

namespace amd64

open arithmetic (Word)
open encoding (Address lea effective)

-- The six integer argument registers in the System V ABI.
def arg (i : Nat) := [7, 6, 2, 1, 8, 9][i]?.getD 0

-- LEA into RAX, TEST RAX,RAX, CMOVcc from a register into RAX, RET.
-- The two addressing bytes after the opcode must describe a SIB.
def decode (bytes : List Nat) : Option (Address × Nat × Nat) := do
  let [r, op, m, s, 0x48, 0x85, 0xc0, rex, 0x0f, cc, src, 0xc3] := bytes | none
  let (0, operand) ← lea [r, op, m, s] | none
  guard (m % 8 = 4 ∧ (rex = 0x48 ∨ rex = 0x49) ∧ 0xc0 ≤ src ∧ src < 0xc8)
  let reg := rex % 2 * 8 + src % 8
  guard (reg ≠ 0)
  return (operand, cc, reg)

-- TEST clears OF. Signed less therefore reads SF, even when the sum wrapped.
def flag (x : Word) : Nat → Bool
  | 0x4c => x.msb
  | 0x4d => !x.msb
  | 0x44 => x == 0
  | 0x45 => x != 0
  | _ => false

def execute (bytes : List Nat) (regs : Nat → Word) : Option Word :=
  (decode bytes).map fun (addr, cc, r) =>
    let x := effective regs addr
    if flag x cc then regs r else x

def selects (bytes : List Nat) (i j k : Nat) (negative reverse : Bool) : Bool :=
  let cc := if negative then (if reverse then 0x4d else 0x4c)
            else (if reverse then 0x45 else 0x44)
  decide (i < 6 ∧ j < 6 ∧ k < 6 ∧
    decode bytes = some (⟨arg i, some (arg j), 0, 0⟩, cc, arg k))

theorem selects_sound (h : selects bytes i j k negative reverse = true)
    (regs : Nat → Word) :
    execute bytes regs = some (
      let x := regs (arg i) + regs (arg j)
      let test := if negative then x.slt 0 else x == 0
      if test != reverse then regs (arg k) else x) := by
  simp only [selects, decide_eq_true_eq] at h
  obtain ⟨_, _, _, decoded⟩ := h
  rw [execute, decoded]
  cases negative <;> cases reverse <;>
    simp [effective, flag, BitVec.slt_zero_eq_msb, bne]

-- MOV RAX,RDI followed by SHR RAX,imm8 and RET.
def shift (bytes : List Nat) : Option Nat :=
  match bytes with
  | [0x48, 0x89, 0xf8, 0x48, 0xc1, 0xe8, k, 0xc3] => some (k % 64)
  | _ => none

def divides (bytes : List Nat) (divisor : Word) : Bool :=
  match shift bytes with
  | some k => decide (k < 64 ∧ divisor = BitVec.twoPow 64 k)
  | none => false

theorem divides_sound (h : divides bytes divisor = true) (x : Word) :
    (shift bytes).map (fun k => x >>> k) = some (x / divisor) := by
  cases e : shift bytes with
  | none => simp [divides, e] at h
  | some k =>
    simp only [divides, e, decide_eq_true_eq] at h
    rw [h.2, BitVec.udiv_twoPow_eq_of_lt h.1]
    rfl

-- XOR r32,r32 writes the whole register. Both REX extension bits
-- must agree. This sequence ends in RET or a relocated tail jump.
def cleared (base m : Nat) (suffix : Option (List Nat × Bool)) :
    Option (List Nat × Bool) := do
  guard (m / 64 = 3 ∧ m / 8 % 8 = m % 8)
  let (rest, jump) ← suffix
  return ((base + m % 8) :: rest, jump)

def zeroExits : List Nat → Option (List Nat × Bool)
  | [0xc3] => some ([], false)
  | [0xe9, 0, 0, 0, 0] => some ([], true)
  | 0x31 :: m :: rest => cleared 0 m (zeroExits rest)
  | 0x45 :: 0x31 :: m :: rest => cleared 8 m (zeroExits rest)
  | _ => none

def xors : List Nat → (Nat → Word) → Nat → Word
  | [], regs => regs
  | d :: ds, regs =>
    let x := (regs d).setWidth 32
    xors ds (fun i => if i = d then (x ^^^ x).zeroExtend 64 else regs i)

theorem xors_sound (ds : List Nat) (regs : Nat → Word) (i : Nat) :
    xors ds regs i = if i ∈ ds then 0 else regs i := by
  induction ds generalizing regs with
  | nil => simp [xors]
  | cons d ds ih =>
    simp only [xors, ih, List.mem_cons]
    by_cases h : i = d <;> simp [h]

def exitsWithZeros (bytes : List Nat) (jump : Bool) : Bool :=
  let ds := if jump then (List.range 6).map arg else [0]
  decide (zeroExits bytes = some (ds, jump))

theorem exitsWithZeros_sound (ok : exitsWithZeros bytes jump = true) (regs : Nat → Word)
    (i : Nat) :
    (zeroExits bytes).map (fun p => xors p.1 regs i) =
      some (if i ∈ (if jump then (List.range 6).map arg else [0]) then 0 else regs i) := by
  simp only [exitsWithZeros, decide_eq_true_eq] at ok
  simp [ok, xors_sound]

-- TEST RDI,RDI and CMOVNE. MOV into EAX or R11D keeps the test flags.
def selectZero : List Nat → Option Bool
  | [0x48,0x85,0xff, 0xb8,0,0,0,0, 0x48,0x0f,0x45,0xc6, 0xc3] => some true
  | [0x48,0x85,0xff, 0x48,0x89,0xf0, 0x41,0xbb,0,0,0,0, 0x49,0x0f,0x45,0xc3, 0xc3] => some false
  | _ => none

theorem selectZero_sound (ok : selectZero bytes = some keep) (c v : Word) :
    (selectZero bytes).map (fun left =>
      if flag c 0x45 then (if left then v else 0) else (if left then 0 else v)) =
      some (if (c != 0) == keep then v else 0) := by
  rw [ok]
  cases keep <;> simp [flag, bne] <;> split <;> simp_all

-- CMP byte [RDI+disp],0 followed by JE over MOV EAX,1 and RET.
-- Decode the displacement from the actual memory operand.
def readFlag (bytes : List Nat) : Option Int := do
  let 0x80 :: rm :: rest := bytes | none
  guard (rm % 64 = 0x3f)
  let n := rest.length - 12
  guard (rest.drop n = [0,0x74,6,0xb8,1,0,0,0,0xc3,0x31,0xc0,0xc3])
  encoding.displacement (rm / 64) (rest.take n)

def flagResult (b : BitVec 8) : Word :=
  if b - 0 = 0 then 0 else 1

theorem readFlag_sound (h : readFlag bytes = some off)
    (mem : Int → BitVec 8) (base : Int) :
    (readFlag bytes).map (fun d => flagResult (mem (base + d))) =
      some (if (mem (base + off)).zeroExtend 64 = 0 then 0 else 1) := by
  rw [h, Option.map_some]
  generalize mem (base + off) = b
  unfold flagResult
  congr 1
  bv_decide

end amd64
