import Std.Tactic.BVDecide

/- A local model for the exported, non-allocating int64_t combine(int64_t,
   int64_t) leaves only. Inputs are register bits. A valid call provides
   executable bytes, a return address and (on AMD64) a readable return slot.
   Only live flags are modeled. All saved registers, memory, the stack
   pointer and a trace of external calls are part of the observation. -/

abbrev W := BitVec 64

def answer (select : Bool) (x y : W) : W :=
  let z := BitVec.ofInt 64 (x.toInt + y.toInt)
  if select then (if z.toInt < 0 then y else z) else z

theorem sumBits (x y : W) :
    BitVec.ofInt 64 (x.toInt + y.toInt) = x + y := by
  rw [BitVec.ofInt_add, BitVec.ofInt_toInt, BitVec.ofInt_toInt]

theorem signBit (z : W) : z.getLsbD 63 = z.slt 0 := by bv_decide

theorem negative (z : W) : (z.getLsbD 63 = true) = (z.toInt < 0) := by
  rw [signBit, BitVec.slt_iff_toInt_lt]
  rfl

structure Frame where
  sp : W
  saved : Nat → W
  memory : W → W
  calls : List W

structure Exit where
  frame : Frame
  pc : W
  result : W

structure Arm where
  frame : Frame
  x0 : W
  x1 : W
  x30 : W
  n : Bool

-- The constructor patterns are little-endian instruction bytes. A return
-- admits only zero alignment padding. Unknown encodings and fallthrough fail.
def arm : List Nat → Arm → Option Exit
  | 0x00 :: 0x00 :: 0x01 :: 0x8b :: rest, s =>
    arm rest { s with x0 := s.x0 + s.x1 }
  | 0x00 :: 0x00 :: 0x01 :: 0xab :: rest, s =>
    let z := s.x0 + s.x1
    arm rest { s with x0 := z, n := z.getLsbD 63 }
  | 0x20 :: 0x40 :: 0x80 :: 0x9a :: rest, s =>
    arm rest { s with x0 := if s.n then s.x1 else s.x0 }
  -- TBZ X0,#63,+12 skips the next eight bytes on a clear sign bit.
  | 0x60 :: 0x00 :: 0xf8 :: 0xb6 :: a::b::c::d::e::f::g::h::rest, s =>
    if s.x0.getLsbD 63 then arm (a::b::c::d::e::f::g::h::rest) s else arm rest s
  | 0xe0 :: 0x03 :: 0x01 :: 0xaa :: rest, s => arm rest { s with x0 := s.x1 }
  | 0x01 :: 0x00 :: 0x00 :: 0x14 :: rest, s => arm rest s
  | 0xc0 :: 0x03 :: 0x5f :: 0xd6 :: rest, s =>
    if rest.all (· == 0) then some ⟨s.frame, s.x30, s.x0⟩ else none
  | _, _ => none

structure SysV where
  frame : Frame
  rdi : W
  rsi : W
  rax : W
  sf : Bool
  ofl : Bool

def amd : List Nat → SysV → Option Exit
  | 0x48 :: 0x8d :: 0x04 :: 0x37 :: rest, s =>
    amd rest { s with rax := s.rdi + s.rsi }
  | 0x48 :: 0x85 :: 0xc0 :: rest, s =>
    amd rest { s with sf := s.rax.getLsbD 63, ofl := false }
  | 0x48 :: 0x0f :: 0x4c :: 0xc6 :: rest, s =>
    amd rest { s with rax := if s.sf != s.ofl then s.rsi else s.rax }
  -- Short JGE tests SF = OF and adds five to the following PC.
  | 0x7d :: 0x05 :: a::b::c::d::e::rest, s =>
    if s.sf != s.ofl then amd (a::b::c::d::e::rest) s else amd rest s
  | 0x48 :: 0x89 :: 0xf0 :: rest, s => amd rest { s with rax := s.rsi }
  | 0x48 :: 0x89 :: 0xc0 :: rest, s => amd rest s
  | 0xeb :: 0x00 :: rest, s => amd rest s
  | 0xc3 :: rest, s =>
    if rest.all (· == 0) then
      some ⟨{ s.frame with sp := s.frame.sp + 8 }, s.frame.memory s.frame.sp, s.rax⟩
    else none
  | _, _ => none

def ArmOK (select : Bool) (bytes : List Nat) : Prop :=
  ∀ s, arm bytes s = some ⟨s.frame, s.x30, answer select s.x0 s.x1⟩

def SysVOK (select : Bool) (bytes : List Nat) : Prop :=
  ∀ s, amd bytes s =
    some ⟨{ s.frame with sp := s.frame.sp + 8 }, s.frame.memory s.frame.sp,
          answer select s.rdi s.rsi⟩

-- Direct addition and projection both operate on these already evaluated
-- arguments. The select must use the sign of the wrapped sum.
theorem project (x y : W) : (x, y).1 + (x, y).2 = answer false x y := by
  simp [answer, sumBits]

-- Mutations. Dropping the addition of y, removing the flag write or
-- replacing the signed conditional move with its inverse must be detected.
#guard answer false 3 4 != (3 : W)
#guard answer true 0x7fffffffffffffff 1 == 1
#guard answer true 0x8000000000000000 0xffffffffffffffff == 0x7fffffffffffffff

def blank : Frame := ⟨0, fun _ => 0, fun _ => 0, []⟩
def badArm : Arm := ⟨blank, 0x7fffffffffffffff, 1, 7, false⟩
def badAmd : SysV := ⟨blank, 0x7fffffffffffffff, 1, 0, false, false⟩

#guard (arm [0,0,1,0x8b,0x20,0x40,0x80,0x9a,0xc0,3,0x5f,0xd6] badArm).map
       Exit.result == some 0x8000000000000000
#guard (amd [0x48,0x8d,4,0x37,0x48,0x85,0xc0,0x48,0x0f,0x4d,0xc6,0xc3] badAmd).isNone
#guard (arm [] badArm).isNone && (amd [] badAmd).isNone

macro "checkedLeaf" : tactic =>
  `(tactic| (intro s; simp only [arm, amd, answer, sumBits, ← negative]; simp
             all_goals (try split <;> simp_all)))
-- macos-arm64 mir-strict/record/object mutation
#guard ((arm [192, 3, 95, 214] badArm).map Exit.result).isSome
example : (arm [192, 3, 95, 214] badArm).map Exit.result ≠ some (answer false 0x7fffffffffffffff 1) := by decide
example : ¬ ArmOK false [192, 3, 95, 214] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badArm)
  exact (show (arm [192, 3, 95, 214] badArm).map Exit.result ≠ some (answer false 0x7fffffffffffffff 1) by decide) e
-- macos-arm64 mir-strict/select/object mutation
#guard ((arm [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] badArm).map Exit.result).isSome
example : (arm [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) := by decide
example : ¬ ArmOK true [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badArm)
  exact (show (arm [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) by decide) e
-- macos-arm64 plain-strict/select/object mutation
#guard ((arm [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] badArm).map Exit.result).isSome
example : (arm [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) := by decide
example : ¬ ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badArm)
  exact (show (arm [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) by decide) e
-- linux-arm64 mir-strict/record/object mutation
#guard ((arm [192, 3, 95, 214] badArm).map Exit.result).isSome
example : (arm [192, 3, 95, 214] badArm).map Exit.result ≠ some (answer false 0x7fffffffffffffff 1) := by decide
example : ¬ ArmOK false [192, 3, 95, 214] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badArm)
  exact (show (arm [192, 3, 95, 214] badArm).map Exit.result ≠ some (answer false 0x7fffffffffffffff 1) by decide) e
-- linux-arm64 mir-strict/select/object mutation
#guard ((arm [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] badArm).map Exit.result).isSome
example : (arm [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) := by decide
example : ¬ ArmOK true [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badArm)
  exact (show (arm [0, 0, 1, 139, 32, 64, 128, 154, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) by decide) e
-- linux-arm64 plain-strict/select/object mutation
#guard ((arm [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] badArm).map Exit.result).isSome
example : (arm [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) := by decide
example : ¬ ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badArm)
  exact (show (arm [0, 0, 1, 139, 96, 0, 248, 182, 1, 0, 0, 20, 1, 0, 0, 20, 192, 3, 95, 214] badArm).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) by decide) e
-- linux-x64 mir-strict/record/object mutation
#guard ((amd [195] badAmd).map Exit.result).isSome
example : (amd [195] badAmd).map Exit.result ≠ some (answer false 0x7fffffffffffffff 1) := by decide
example : ¬ SysVOK false [195] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badAmd)
  exact (show (amd [195] badAmd).map Exit.result ≠ some (answer false 0x7fffffffffffffff 1) by decide) e
-- linux-x64 mir-strict/select/object mutation
#guard ((amd [72, 141, 4, 55, 72, 15, 76, 198, 195] badAmd).map Exit.result).isSome
example : (amd [72, 141, 4, 55, 72, 15, 76, 198, 195] badAmd).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) := by decide
example : ¬ SysVOK true [72, 141, 4, 55, 72, 15, 76, 198, 195] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badAmd)
  exact (show (amd [72, 141, 4, 55, 72, 15, 76, 198, 195] badAmd).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) by decide) e
-- linux-x64 plain-strict/select/object mutation
#guard ((amd [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 192, 235, 0, 195] badAmd).map Exit.result).isSome
example : (amd [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 192, 235, 0, 195] badAmd).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) := by decide
example : ¬ SysVOK true [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 192, 235, 0, 195] := by
  intro h
  have e := congrArg (fun r => r.map Exit.result) (h badAmd)
  exact (show (amd [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 192, 235, 0, 195] badAmd).map Exit.result ≠ some (answer true 0x7fffffffffffffff 1) by decide) e
