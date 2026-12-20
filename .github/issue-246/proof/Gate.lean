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
