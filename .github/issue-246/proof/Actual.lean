import Std.Tactic.BVDecide

-- The two sum workloads use the low 31 bits after every source step.
-- This file proves the algebra behind the fixed-count native controls.
abbrev U := BitVec 31
abbrev Pair := U × U

structure Affine where
  a : U
  b : U
  c : U
  k : U
deriving DecidableEq

def Affine.act (t : Affine) (v : Pair) : Pair :=
  (t.a * v.1 + t.b * v.2 + t.c, v.2 + t.k)

def after (f g : Affine) : Affine :=
  ⟨f.a * g.a, f.a * g.b + f.b, f.a * g.c + f.b * g.k + f.c, g.k + f.k⟩

theorem compose (f g : Affine) (v : Pair) :
    (after f g).act v = f.act (g.act v) := by
  simp only [after, Affine.act, BitVec.add_mul, BitVec.mul_add, BitVec.mul_assoc,
             BitVec.add_assoc, Prod.mk.injEq, and_true]
  rw [← BitVec.add_assoc (f.b * v.2) (f.a * g.c), BitVec.add_comm (f.b * v.2) (f.a * g.c),
      BitVec.add_assoc (f.a * g.c) (f.b * v.2)]

def next : Affine := ⟨31, 1, 0, 1⟩

theorem iteration (v i : U) : next.act (v, i) = (v*31+i, i+1) := by
  simp [next, Affine.act,BitVec.mul_comm]

def run : Nat → Pair → Pair
  | 0, v => v
  | n+1,v => next.act (run n v)

theorem blocks (m n : Nat) (v : Pair) : run (m+n) v = run n (run m v) := by
  induction n with
  | zero => rfl
  | succ n ih => rw [← Nat.add_assoc, run, ih]; rfl

def steps : List Bool → Nat
  | [] => 0
  | bit :: rest =>
    let n := steps rest
    if bit then n+n+1 else n+n

def powers : List Bool → Affine
  | [] => ⟨1,0,0,0⟩
  | bit :: rest =>
    let half := powers rest
    let both := after half half
    if bit then after next both else both

theorem correct (bits : List Bool) (v : Pair) :
    (powers bits).act v = run (steps bits) v := by
  induction bits generalizing v with
  | nil => simp [steps, powers, Affine.act, run]
  | cons bit rest ih =>
    cases bit <;> simp only [steps,powers,Bool.false_eq_true,if_false,if_true,compose,ih]
    · exact (blocks _ _ v).symm
    · rw [run,blocks]

def input : List Bool := [false, false, false, false, false, false, false, false, true, false, false, true, false, false, false, false, true, false, true, true, true, true]

set_option maxRecDepth 4096
example : steps input = 4000000 := by decide
example : (powers input).a = 0x3acce001 := by decide
example : (powers input).c = 0x5a158480 := by decide

theorem fixed (v : U) :
    (run 4000000 (v,0)).1 = 0x3acce001 * v + 0x5a158480 := by
  have n : steps input = 4000000 := by decide
  have a : (powers input).a = 0x3acce001 := by decide
  have c : (powers input).c = 0x5a158480 := by decide
  rw [← n, ← correct]
  simp [Affine.act,a,c]

def wide (v : BitVec 64) : BitVec 64 :=
  (v * 0x3acce001 + 0x5a158480) &&& 0x7fffffff

def narrow (v : BitVec 64) : BitVec 64 :=
  let w := v.setWidth 32
  ((w * 0x3acce001 + 0x5a158480) &&& 0x7fffffff).setWidth 64

theorem masked64 (v : BitVec 64) :
    v &&& 0x7fffffff = (v.setWidth 31).setWidth 64 := by bv_decide

theorem masked32 (v : BitVec 32) :
    (v &&& 0x7fffffff).setWidth 64 = (v.setWidth 31).setWidth 64 := by bv_decide

theorem source (v : BitVec 64) :
    wide v = (run 4000000 (v.setWidth 31, 0)).1.setWidth 64 := by
  rw [fixed, wide, masked64, BitVec.setWidth_add _ _ (by decide),
      BitVec.setWidth_mul _ _ (by decide), BitVec.mul_comm]
  rfl

theorem narrowControl (v : BitVec 64) : narrow v = wide v := by
  rw [source, fixed]
  simp only [narrow, masked32, BitVec.setWidth_add _ _ (by decide : 31 ≤ 32),
    BitVec.setWidth_mul _ _ (by decide : 31 ≤ 32), BitVec.setWidth_setWidth_of_le _ (by decide : 31 ≤ 32)]
  rw [BitVec.mul_comm]
  rfl

theorem dartStep (v i : BitVec 64) :
    ((((v * 31) &&& 0x7fffffff) + i) &&& 0x7fffffff) =
      (next.act (v.setWidth 31, i.setWidth 31)).1.setWidth 64 := by
  rw [iteration, masked64, BitVec.setWidth_add _ _ (by decide), masked64,
      BitVec.setWidth_setWidth_of_le _ (by decide), BitVec.setWidth_mul _ _ (by decide)]
  rfl

-- Dropping the bias and omitting the mask both have counterexamples.
example : wide 0 ≠ 0 := by decide
example : wide 1 ≠ 0x3acce001 + 0x5a158480 := by decide

-- The caller and the surrounding loop are checked by execution.
-- Decode just the complete, straight-line return-value computations.
abbrev V := BitVec 64
abbrev D := BitVec 32

def pairImm (lo hi : Nat) : Nat :=
  (lo >>> 5) % 65536 + 65536 * ((hi >>> 5) % 65536)

def movPair (lo hi reg : Nat) : Bool :=
  lo &&& 0xffe0001f == 0x52800000 + reg &&
  hi &&& 0xffe0001f == 0x72a00000 + reg

def madd32 (v : V) (a b c d : Nat) : V :=
  let w := v.setWidth 32
  let z : D := w * BitVec.ofNat 32 (pairImm a b) + BitVec.ofNat 32 (pairImm c d)
  (z &&& 0x7fffffff).setWidth 64

def armFold (v : V) : List Nat → Option V
  -- MOVZ and MOVK on X17, MUL X0,X0,X17, another constant in X17,
  -- ADD, AND and RET.
  | [a,b,0x9b117c00,c,d,0x8b110000,0x92407800,0xd65f03c0] =>
    if a &&& 0xffe0001f == 0xd2800011 && b &&& 0xffe0001f == 0xf2a00011 &&
       c &&& 0xffe0001f == 0xd2800011 && d &&& 0xffe0001f == 0xf2a00011 then
      some ((v * BitVec.ofNat 64 (pairImm a b) + BitVec.ofNat 64 (pairImm c d)) &&& 0x7fffffff)
    else none
  -- MADD W0,W0,W1,W2 writes the low 32 bits and clears the upper half.
  | [a,b,c,d,0x1b010800,0x12007800,0xd65f03c0] =>
    if movPair a b 1 && movPair c d 2 then some (madd32 v a b c d) else none
  -- MADD W8,W0,W8,W9 followed by AND X0,X8,#0x7fffffff.
  -- The independent materializations occur in both orders.
  | [a,b,c,d,0x1b082408,0x92407900,0xd65f03c0] =>
    if movPair a b 8 && movPair c d 9 then some (madd32 v a b c d)
    else if movPair a c 8 && movPair b d 9 then some (madd32 v a c b d)
    else none
  | _ => none

def little (a b c d : Nat) : D := BitVec.ofNat 32 (a + 256 * (b + 256 * (c + 256 * d)))

def sysVFold (v : V) : List Nat → Option V
  -- IMUL RAX,RDI,imm32 and LEA RAX,[RAX+disp32], then AND EAX and RET.
  | [0x48,0x69,0xc7,a,b,c,d,0x48,0x8d,0x80,e,f,g,h,0x81,0xe0,0xff,0xff,0xff,0x7f,0xc3] =>
    some ((v * (little a b c d).signExtend 64 + (little e f g h).signExtend 64) &&& 0x7fffffff)
  -- IMUL EAX,EDI,imm32, ADD EAX,imm32, AND EAX and RET.
  | [0x69,0xc7,a,b,c,d,0x05,e,f,g,h,0x25,0xff,0xff,0xff,0x7f,0xc3] =>
    some (((v.setWidth 32 * little a b c d + little e f g h) &&& 0x7fffffff).setWidth 64)
  | _ => none

theorem independent (v : V) :
    narrow v = (run 4000000 (v.setWidth 31, 0)).1.setWidth 64 :=
  (narrowControl v).trans (source v)

#guard (armFold 7 [0xd65f03c0]).isNone
#guard (sysVFold 7 [0xc3]).isNone
-- mixed-macos-latest sum-long strict 29b109774861f77e94e952da5da5202598004717760078933cd9a01167d729d5
example (v : V) : armFold v [3533439025, 4071053713, 2601614336, 3532689425, 4071310001, 2333147136, 2453698560, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- mixed-macos-latest sum-long c c6e5236a85df3ec7c8543246f2d1c08a7e81f0968ba14cb0cee7feae0f7961fe
example (v : V) : armFold v [1385955368, 1923570056, 1385205769, 1923826345, 453518344, 2453698816, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-macos-latest sum-long assembly 3459fd3217aaf64bbc3c438d7f18b088b4717cfa4add00cbc5620e0059d3810b
example (v : V) : armFold v [1385955361, 1923570049, 1385205762, 1923826338, 453052416, 302020608, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-macos-latest record_sum-long strict 29b109774861f77e94e952da5da5202598004717760078933cd9a01167d729d5
example (v : V) : armFold v [3533439025, 4071053713, 2601614336, 3532689425, 4071310001, 2333147136, 2453698560, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- mixed-macos-latest record_sum-long c c6e5236a85df3ec7c8543246f2d1c08a7e81f0968ba14cb0cee7feae0f7961fe
example (v : V) : armFold v [1385955368, 1923570056, 1385205769, 1923826345, 453518344, 2453698816, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-macos-latest record_sum-long assembly 3459fd3217aaf64bbc3c438d7f18b088b4717cfa4add00cbc5620e0059d3810b
example (v : V) : armFold v [1385955361, 1923570049, 1385205762, 1923826338, 453052416, 302020608, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04-arm sum-long strict 3fb3d0c27aa979a588826c1de3f8a77c3add0102c346513f10b6c5c382f010ba
example (v : V) : armFold v [3533439025, 4071053713, 2601614336, 3532689425, 4071310001, 2333147136, 2453698560, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- mixed-ubuntu-24.04-arm sum-long c 3a96c059b570bfc0484383120c1b31913fef08c551e3c2e14e19699ead7bc793
example (v : V) : armFold v [1385955368, 1385205769, 1923570056, 1923826345, 453518344, 2453698816, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04-arm sum-long assembly b3d26f1020e917035782365708600c933fa53a6987882d6eb77ac7dd62adbe02
example (v : V) : armFold v [1385955361, 1923570049, 1385205762, 1923826338, 453052416, 302020608, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04-arm record_sum-long strict 3fb3d0c27aa979a588826c1de3f8a77c3add0102c346513f10b6c5c382f010ba
example (v : V) : armFold v [3533439025, 4071053713, 2601614336, 3532689425, 4071310001, 2333147136, 2453698560, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- mixed-ubuntu-24.04-arm record_sum-long c 3a96c059b570bfc0484383120c1b31913fef08c551e3c2e14e19699ead7bc793
example (v : V) : armFold v [1385955368, 1385205769, 1923570056, 1923826345, 453518344, 2453698816, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04-arm record_sum-long assembly c903e34cdc4f1193482fc131d38f6ee904f3fee8326029a224ce25fb92451262
example (v : V) : armFold v [1385955361, 1923570049, 1385205762, 1923826338, 453052416, 302020608, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04 sum-long strict 7b15d50da07765e1f5f4dc188c41c5387aa0025369436c75423b0277850244da
example (v : V) : sysVFold v [72, 105, 199, 1, 224, 204, 58, 72, 141, 128, 128, 132, 21, 90, 129, 224, 255, 255, 255, 127, 195] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- mixed-ubuntu-24.04 sum-long c 44866f7371e43b954a3d6c70e23d50afdac569c71591ead43c0edf9a8deb1ddb
example (v : V) : sysVFold v [105, 199, 1, 224, 204, 58, 5, 128, 132, 21, 90, 37, 255, 255, 255, 127, 195] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04 sum-long assembly d4c04ead93ff31d44fdf36eeb52f9aef9a118114e194f0be15955f12d8d0490f
example (v : V) : sysVFold v [105, 199, 1, 224, 204, 58, 5, 128, 132, 21, 90, 37, 255, 255, 255, 127, 195] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04 record_sum-long strict 7b15d50da07765e1f5f4dc188c41c5387aa0025369436c75423b0277850244da
example (v : V) : sysVFold v [72, 105, 199, 1, 224, 204, 58, 72, 141, 128, 128, 132, 21, 90, 129, 224, 255, 255, 255, 127, 195] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- mixed-ubuntu-24.04 record_sum-long c 44866f7371e43b954a3d6c70e23d50afdac569c71591ead43c0edf9a8deb1ddb
example (v : V) : sysVFold v [105, 199, 1, 224, 204, 58, 5, 128, 132, 21, 90, 37, 255, 255, 255, 127, 195] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- mixed-ubuntu-24.04 record_sum-long assembly d4c04ead93ff31d44fdf36eeb52f9aef9a118114e194f0be15955f12d8d0490f
example (v : V) : sysVFold v [105, 199, 1, 224, 204, 58, 5, 128, 132, 21, 90, 37, 255, 255, 255, 127, 195] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- recheck sum-long strict 29b109774861f77e94e952da5da5202598004717760078933cd9a01167d729d5
example (v : V) : armFold v [3533439025, 4071053713, 2601614336, 3532689425, 4071310001, 2333147136, 2453698560, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- recheck sum-long c 1a51b8c4dc49a94848c1f7b2d1d0ed0bec471118cf14c305d32b957b7c078173
example (v : V) : armFold v [1385955368, 1923570056, 1385205769, 1923826345, 453518344, 2453698816, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- recheck sum-long assembly fba3df146e7fb3adb958c3b2fa020c693023dfb8e7d7a8c6439087250629fb65
example (v : V) : armFold v [1385955361, 1923570049, 1385205762, 1923826338, 453052416, 302020608, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- recheck record_sum-long strict 29b109774861f77e94e952da5da5202598004717760078933cd9a01167d729d5
example (v : V) : armFold v [3533439025, 4071053713, 2601614336, 3532689425, 4071310001, 2333147136, 2453698560, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (source v)
-- recheck record_sum-long c 1a51b8c4dc49a94848c1f7b2d1d0ed0bec471118cf14c305d32b957b7c078173
example (v : V) : armFold v [1385955368, 1923570056, 1385205769, 1923826345, 453518344, 2453698816, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
-- recheck record_sum-long assembly fba3df146e7fb3adb958c3b2fa020c693023dfb8e7d7a8c6439087250629fb65
example (v : V) : armFold v [1385955361, 1923570049, 1385205762, 1923826338, 453052416, 302020608, 3596551104] = some ((run 4000000 (v.setWidth 31,0)).1.setWidth 64) := by
  exact congrArg some (independent v)
