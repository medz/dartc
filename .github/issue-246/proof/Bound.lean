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
-- macos-arm64 mir-default/direct/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/direct/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/direct/shared a4c309b32044c123674a4eb4ebf856c5e774d73dd0a80121df8d2bb8a1bd4851
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/record/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/record/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/record/shared ba8585afb5e45300f179fc6c2ed4ac67a1879d6521776ab8bde8dc0e51df6644
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/select/object e6077f6239e2f03231264a7268db7cff9c5bb21828dbaed2ba7afe0b15a098a0
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/select/static 8090bf146013bd2c3538794e39b65fb187adf0c47676fbedcf87c16a48dce09a
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-default/select/shared b2ec1a9fcae499ff7e6f98af4945c6e8f18b84a54e9feac8772f54e7788895a8
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/direct/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/direct/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/direct/shared e416eb018c5c047d45fb937ae37f838924f22703d5f4943ae5632a3deff732d8
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/record/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/record/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/record/shared 8d5ead8332a8c9f26a301a7b36655b4d3a2ea72a9c4d399ded5eea65d52fb9df
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/select/object e6077f6239e2f03231264a7268db7cff9c5bb21828dbaed2ba7afe0b15a098a0
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/select/static 8090bf146013bd2c3538794e39b65fb187adf0c47676fbedcf87c16a48dce09a
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 mir-strict/select/shared 71c826432d6e0b1129c8082a2a580ef9153b5e8c436d2453e35a342cd4e83118
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/direct/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/direct/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/direct/shared dc2128be83984ded2f950ab881775caff2f58602af8d8a660168e8f367d1f62f
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/record/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/record/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/record/shared 92fe0eebcab691841dd21b6787d9a291d0ceb409abf109f6d3b13a9381846522
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/select/object 5f696ebdf67cad813b5bec8a1e7d8668065aa7825455ca9a4afb12d91299dee1
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/select/static ec83b95da63107c572e975bffdce5dbb719b02915d0bce41c531c351064619be
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-default/select/shared 8a20a22db66bde0415785cf8f66a2b6872006e53996c9b24fa8a28cd27363ecf
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/direct/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/direct/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/direct/shared 771956fb9ac1da67b4e4bfcaca4f968f00c73462304cd639be8bc4bbf72594bf
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/record/object d8d625e50264a8c1fd65ed224049e8a61169a9a676b51b099472688568ae88f7
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/record/static 1575f3327f32d0df64c19d9f73cacb558bd61ef81e356364f240179010362e55
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/record/shared 96c4ae9c045a40d8a7f3db9796ce99115c13b5e3feffaded31629171b9cb8c87
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/select/object 5f696ebdf67cad813b5bec8a1e7d8668065aa7825455ca9a4afb12d91299dee1
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/select/static ec83b95da63107c572e975bffdce5dbb719b02915d0bce41c531c351064619be
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- macos-arm64 plain-strict/select/shared 65670b5ab39b1039cf4accb2bd411e390d369d5a53fbd15e3b996061f4b2e816
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-default/direct/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-default/direct/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-default/direct/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 mir-default/record/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-default/record/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-default/record/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 mir-default/select/object ee25e5c8199246e8320c7d16f3e25558f7e55f4d1ca177f261569701f26ac08b
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-default/select/static 496f90da55743a081de16fdd383a6ca51bfde0c8cea495a0d586fd37574cc5fd
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-default/select/shared 0b4d18a68732de1228978632922706f56a648e91fe3d410cb6303a69d97f3c69
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 mir-strict/direct/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-strict/direct/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-strict/direct/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 mir-strict/record/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-strict/record/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-strict/record/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 mir-strict/select/object ee25e5c8199246e8320c7d16f3e25558f7e55f4d1ca177f261569701f26ac08b
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-strict/select/static 496f90da55743a081de16fdd383a6ca51bfde0c8cea495a0d586fd37574cc5fd
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 mir-strict/select/shared 0b4d18a68732de1228978632922706f56a648e91fe3d410cb6303a69d97f3c69
example : ArmOK true [0, 0, 1, 171, 32, 64, 128, 154, 192, 3, 95, 214, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 plain-default/direct/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-default/direct/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-default/direct/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 plain-default/record/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-default/record/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-default/record/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 plain-default/select/object d15db139c372535b2a37db92e182e75faf487913aab00b501c4490664e3e1720
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-default/select/static ad7eef951594ab082218e8e67b3f42bbd6580f1734dbfdffcd2f70dade7d1d1e
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-default/select/shared b350e9aa80810d0ed2de72071a7e383b7e7af7c5dd70d349261d6719cfc9c36b
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 plain-strict/direct/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-strict/direct/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-strict/direct/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 plain-strict/record/object e7183ec1c29fa6bd41c414852ff0c2bfab1947e14a88806ae2531fe5af9fc352
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-strict/record/static d5d845dbf183aa743c4a2d3040b93e75790153fec3e6a5d8c26524826402b8a4
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-strict/record/shared 14b5aa99573e923948424ea8e2f0ca251ede58afc8e1d7e414ef696247c14123
example : ArmOK false [0, 0, 1, 139, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-arm64 plain-strict/select/object d15db139c372535b2a37db92e182e75faf487913aab00b501c4490664e3e1720
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-strict/select/static ad7eef951594ab082218e8e67b3f42bbd6580f1734dbfdffcd2f70dade7d1d1e
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214] := by checkedLeaf
-- linux-arm64 plain-strict/select/shared b350e9aa80810d0ed2de72071a7e383b7e7af7c5dd70d349261d6719cfc9c36b
example : ArmOK true [0, 0, 1, 139, 96, 0, 248, 182, 224, 3, 1, 170, 1, 0, 0, 20, 192, 3, 95, 214, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 mir-default/direct/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-default/direct/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-default/direct/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 mir-default/record/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-default/record/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-default/record/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 mir-default/select/object b38185e5855e3e144baa5db7ec1772c1bcd6efed8b283be5a38ef33d51c4551e
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 72, 15, 76, 198, 195] := by checkedLeaf
-- linux-x64 mir-default/select/static a8322e8dddb3cf478a7b85120759351df8213f697d36c4de110b3f164bce8ad4
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 72, 15, 76, 198, 195] := by checkedLeaf
-- linux-x64 mir-default/select/shared 3700385639ca79e6142486970146d2766ae145f04122ff6c0653d6484249984c
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 72, 15, 76, 198, 195, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 mir-strict/direct/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-strict/direct/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-strict/direct/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 mir-strict/record/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-strict/record/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 mir-strict/record/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 mir-strict/select/object b38185e5855e3e144baa5db7ec1772c1bcd6efed8b283be5a38ef33d51c4551e
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 72, 15, 76, 198, 195] := by checkedLeaf
-- linux-x64 mir-strict/select/static a8322e8dddb3cf478a7b85120759351df8213f697d36c4de110b3f164bce8ad4
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 72, 15, 76, 198, 195] := by checkedLeaf
-- linux-x64 mir-strict/select/shared 3700385639ca79e6142486970146d2766ae145f04122ff6c0653d6484249984c
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 72, 15, 76, 198, 195, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 plain-default/direct/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-default/direct/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-default/direct/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 plain-default/record/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-default/record/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-default/record/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 plain-default/select/object f407c7a512b030b78095435a4ed8ebf4e5afc9551adf6f08e856af843df500ac
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 240, 235, 0, 195] := by checkedLeaf
-- linux-x64 plain-default/select/static 4ee4196cbbe038cd119962c50ef8539fbec91c0e4b46109630eafd5eaba3d623
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 240, 235, 0, 195] := by checkedLeaf
-- linux-x64 plain-default/select/shared 3d55c8b178e79bd165f91a925147dc91833128a510280e7175ae0d45732d9498
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 240, 235, 0, 195, 0] := by checkedLeaf
-- linux-x64 plain-strict/direct/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-strict/direct/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-strict/direct/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 plain-strict/record/object 0c19ee7200a3db7c0777977099730d3b45585d8935407013c8fa71a64595e5af
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-strict/record/static 4cc73763a007f53445f95fcb42e866233e1a194d2ca68ce8164b8a7f44221473
example : SysVOK false [72, 141, 4, 55, 195] := by checkedLeaf
-- linux-x64 plain-strict/record/shared 51e7734613423017546357d88a81886e87a976ea2b14ada54ba4fa22b61034a9
example : SysVOK false [72, 141, 4, 55, 195, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] := by checkedLeaf
-- linux-x64 plain-strict/select/object f407c7a512b030b78095435a4ed8ebf4e5afc9551adf6f08e856af843df500ac
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 240, 235, 0, 195] := by checkedLeaf
-- linux-x64 plain-strict/select/static 4ee4196cbbe038cd119962c50ef8539fbec91c0e4b46109630eafd5eaba3d623
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 240, 235, 0, 195] := by checkedLeaf
-- linux-x64 plain-strict/select/shared 3d55c8b178e79bd165f91a925147dc91833128a510280e7175ae0d45732d9498
example : SysVOK true [72, 141, 4, 55, 72, 133, 192, 125, 5, 72, 137, 240, 235, 0, 195, 0] := by checkedLeaf
