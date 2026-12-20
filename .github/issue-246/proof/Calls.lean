import Std.Tactic.BVDecide

/-
  Only the two observed int64_t sum wrappers in the seven-export objects.
  The binder checks each entry, all relocation sites and the argument
  declarations. A conforming linker addresses the same mutex at both calls.
  A legal entry provides a valid private stack frame and return address.
  Lock and unlock return according to the host ABI. They can change public
  memory and every live volatile register. There is no claim about mutex
  progress, invalid calls, the loader or the rest of the library.
-/
abbrev W := BitVec 64
abbrev Memory := W → W

inductive Action where
  | lock
  | unlock
deriving DecidableEq

structure Result where
  memory : Memory
  scratch : Nat → W

abbrev Service := Action → W → Memory → Result

structure Saved where
  low : W         -- X19 or RBX
  high : W        -- X20 or R12
  fp : W          -- X29 or RBP
  other : Nat → W -- unaffected preserved registers

structure Entry where
  saved : Saved
  sp : W
  memory : Memory
  x : W
  y : W
  link : W        -- X30 on AArch64
  returnSlot : W  -- private AMD64 return slot, disjoint from public memory
  history : List (Action × W)

structure Exit where
  saved : Saved
  sp : W
  memory : Memory
  pc : W
  result : W
  calls : List (Action × W)

-- Each call is reached with a 16-byte aligned stack. A live private frame
-- occupies 32 bytes or three pushes. The AMD64 return slot is at entry SP.
example (sp : W) (h : sp &&& 15 = 0) : (sp - 32) &&& 15 = 0 := by bv_decide
example (sp : W) (h : sp &&& 15 = 8) : (sp - 24) &&& 15 = 0 := by bv_decide

def invoke (f : Service) (op : Action) (g : W) (s : Entry) : Entry :=
  let r := f op g s.memory
  { s with memory := r.memory, x := r.scratch 0, y := r.scratch 1, link := r.scratch 2,
           history := s.history ++ [(op,g)] }

def expected (sysV : Bool) (g : W) (f : Service) (s : Entry) : Exit :=
  let entered := (f .lock g s.memory).memory
  let left := (f .unlock g entered).memory
  let pc := if sysV then s.returnSlot else s.link
  let value := BitVec.ofInt 64 (s.x.toInt + s.y.toInt)
  ⟨s.saved, if sysV then s.sp + 8 else s.sp, left, pc, value,
     s.history ++ [(.lock,g),(.unlock,g)]⟩

-- The stack slots are private until deallocation. Offsets 0, 8, 16 and
-- 24 hold X19, X20, X29 and X30 respectively. Each relocated ADRP/ADD/BL
-- group has two verified address fixups and a verified external branch.
def aarch (code : List Nat) (g : W) (f : Service) (s : Entry) : Option Exit := do
  let 0xf3::0x53::0xbe::0xa9::0xfd::0x7b::0x01::0xa9::rest := code | none
  let slots := (s.saved.low, s.saved.high, s.saved.fp, s.link)
  let sp := s.sp - 32
  let 0xfd::0x43::0x00::0x91::0xf3::0x03::0x00::0xaa::0xf4::0x03::0x01::0xaa::rest := rest | none
  let active : Saved := ⟨s.x,s.y,sp+16,s.saved.other⟩
  let 0::0::0::0x90::0::0::0::0x91::0::0::0::0x94::rest := rest | none
  let locked := invoke f .lock g { s with sp, saved := active }
  let 0x73::0x02::rm::0x8b::rest := rest | none
  let rhs ← match rm with
    | 0x14 => some locked.saved.high -- X20
    | 0x01 => some locked.y          -- X1 (mutant)
    | _ => none
  let sum := {locked.saved with low := locked.saved.low + rhs}
  let 0::0::0::0x90::0::0::0::0x91::0::0::0::0x94::rest := rest | none
  let done := invoke f .unlock g {locked with saved := sum}
  let 0xe0::0x03::0x13::0xaa::rest := rest | none
  let x0 := done.saved.low
  let [0xfd,0x7b,0x41,0xa9,0xf3,0x53,0xc2,0xa8,0xc0,0x03,0x5f,0xd6] := rest | none
  let (x19,x20,x29,x30) := slots
  return ⟨⟨x19,x20,x29,done.saved.other⟩,done.sp+32,done.memory,x30,x0,
      done.history⟩

-- SysV AMD64. PUSH RBP, MOV RSP to RBP, PUSH RBX, PUSH R12.
-- The caller's return slot is privately retained across the two callees.
-- Each relocated LEA/CALL group uses a verified RIP-relative operand.
def amd64 (code : List Nat) (g : W) (f : Service) (s : Entry) : Option Exit := do
  let 0x55::0x48::0x89::0xe5::0x53::0x41::0x54::rest := code | none
  let slots := (s.saved.high,s.saved.low,s.saved.fp,s.returnSlot)
  let 0x48::0x89::0xfb::0x49::0x89::0xf4::rest := rest | none
  let active : Saved := ⟨s.x,s.y,s.sp-8,s.saved.other⟩
  let 0x48::0x8d::0x3d::0::0::0::0::0xe8::0::0::0::0::rest := rest | none
  let locked := invoke f .lock g {s with sp := s.sp-24, saved := active}
  let rex::0x01::reg::rest := rest | none
  let rhs ← match rex, reg with
    | 0x4c, 0xe3 => some locked.saved.high -- R12
    | 0x48, 0xf3 => some locked.y          -- RSI (mutant)
    | _, _ => none
  let sum := {locked.saved with low := locked.saved.low + rhs}
  let 0x48::0x8d::0x3d::0::0::0::0::0xe8::0::0::0::0::rest := rest | none
  let done := invoke f .unlock g {locked with saved := sum}
  let 0x48::0x89::0xd8::rest := rest | none
  let rax := done.saved.low
  let [0x41,0x5c,0x5b,0x5d,0xc3] := rest | none
  let (r12,rbx,rbp,pc) := slots
  return ⟨⟨rbx,r12,rbp,done.saved.other⟩,done.sp+24+8,done.memory,pc,rax,
      done.history⟩

theorem wrapped (x y : W) : BitVec.ofInt 64 (x.toInt+y.toInt) = x+y := by
  rw [BitVec.ofInt_add,BitVec.ofInt_toInt,BitVec.ofInt_toInt]

-- A legal call may destroy X1 or RSI. Rereading it after lock gives 3,
-- while 3 and 4 require 7. Each mutant has the original relocation sites.
def clearVolatiles : Service := fun _ _ m => ⟨m, fun _ => 0⟩
def exampleEntry (sysV : Bool) : Entry :=
  ⟨⟨3,5,7,fun _ => 9⟩, if sysV then 4104 else 4096, fun _ => 0, 3,4,42,42,[]⟩
set_option maxRecDepth 4096
-- build/issue-246/raw/matrix/matrix-macos-latest/matrix/mir-default/steps/object/steps.o a68cbbdb0261952420404aeaa2054e202bb47a87da1cb4f3056707a57ac4c579
-- build/issue-246/raw/matrix/matrix-macos-latest/matrix/mir-strict/steps/object/steps.o a68cbbdb0261952420404aeaa2054e202bb47a87da1cb4f3056707a57ac4c579
-- build/issue-246/raw/matrix/matrix-macos-latest/matrix/plain-default/steps/object/steps.o 4a788bca104186936db22fa673fe1543499337fbea721d31a4e2a26f59db128b
-- build/issue-246/raw/matrix/matrix-macos-latest/matrix/plain-strict/steps/object/steps.o 4a788bca104186936db22fa673fe1543499337fbea721d31a4e2a26f59db128b
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04-arm/matrix/mir-default/steps/object/steps.o 5aab83c409215de0eaa0670de52e4493f1fb959d91a3c28919e769f9d7779b7e
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04-arm/matrix/mir-strict/steps/object/steps.o 5aab83c409215de0eaa0670de52e4493f1fb959d91a3c28919e769f9d7779b7e
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04-arm/matrix/plain-default/steps/object/steps.o e469a2d116b7d00f6839ec841560493a158bb063e92c7a2a055385b9dff11ea2
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04-arm/matrix/plain-strict/steps/object/steps.o e469a2d116b7d00f6839ec841560493a158bb063e92c7a2a055385b9dff11ea2
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04/matrix/mir-default/steps/object/steps.o ed0bee68aba6dba27bd0e74e9d03f1d2172b5646d40d59a1fa65131db60bea1d
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04/matrix/mir-strict/steps/object/steps.o ed0bee68aba6dba27bd0e74e9d03f1d2172b5646d40d59a1fa65131db60bea1d
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04/matrix/plain-default/steps/object/steps.o c37b96a069b2afad5ac71856763756b69fa208dda0bceec266ed69bcb51e6a1c
-- build/issue-246/raw/matrix/matrix-ubuntu-24.04/matrix/plain-strict/steps/object/steps.o c37b96a069b2afad5ac71856763756b69fa208dda0bceec266ed69bcb51e6a1c
def aarchBytes : List Nat := [243, 83, 190, 169, 253, 123, 1, 169, 253, 67, 0, 145, 243, 3, 0, 170, 244, 3, 1, 170, 0, 0, 0, 144, 0, 0, 0, 145, 0, 0, 0, 148, 115, 2, 20, 139, 0, 0, 0, 144, 0, 0, 0, 145, 0, 0, 0, 148, 224, 3, 19, 170, 253, 123, 65, 169, 243, 83, 194, 168, 192, 3, 95, 214]
example (g : W) (f : Service) (s : Entry) :
    aarch aarchBytes g f s = some (expected false g f s) := by
  simp [aarchBytes, aarch, expected, invoke, wrapped]
  bv_decide
def aarchBad : List Nat := [243, 83, 190, 169, 253, 123, 1, 169, 253, 67, 0, 145, 243, 3, 0, 170, 244, 3, 1, 170, 0, 0, 0, 144, 0, 0, 0, 145, 0, 0, 0, 148, 115, 2, 1, 139, 0, 0, 0, 144, 0, 0, 0, 145, 0, 0, 0, 148, 224, 3, 19, 170, 253, 123, 65, 169, 243, 83, 194, 168, 192, 3, 95, 214]
example : (aarch aarchBad 1024 clearVolatiles (exampleEntry false)).map Exit.result = some 3 := by decide
example : (expected false 1024 clearVolatiles (exampleEntry false)).result = 7 := by decide
def amd64Bytes : List Nat := [85, 72, 137, 229, 83, 65, 84, 72, 137, 251, 73, 137, 244, 72, 141, 61, 0, 0, 0, 0, 232, 0, 0, 0, 0, 76, 1, 227, 72, 141, 61, 0, 0, 0, 0, 232, 0, 0, 0, 0, 72, 137, 216, 65, 92, 91, 93, 195]
example (g : W) (f : Service) (s : Entry) :
    amd64 amd64Bytes g f s = some (expected true g f s) := by
  simp [amd64Bytes, amd64, expected, invoke, wrapped]
  bv_decide
def amd64Bad : List Nat := [85, 72, 137, 229, 83, 65, 84, 72, 137, 251, 73, 137, 244, 72, 141, 61, 0, 0, 0, 0, 232, 0, 0, 0, 0, 72, 1, 243, 72, 141, 61, 0, 0, 0, 0, 232, 0, 0, 0, 0, 72, 137, 216, 65, 92, 91, 93, 195]
example : (amd64 amd64Bad 1024 clearVolatiles (exampleEntry true)).map Exit.result = some 3 := by decide
example : (expected true 1024 clearVolatiles (exampleEntry true)).result = 7 := by decide
