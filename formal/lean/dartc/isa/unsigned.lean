import dartc.isa.bytes
import dartc.aarch64.control

namespace unsignedCmp
open arithmetic (Word)

inductive Operand where
  | arg (i : Nat)
  | literal (v : Word)
  deriving DecidableEq

inductive Use where
  | bit | branch | select
  deriving DecidableEq

structure Test where
  a : Operand
  b : Operand
  use : Use
  deriving DecidableEq

def Operand.get (args : Nat → Word) : Operand → Word
  | .arg i => args i
  | .literal v => v

def Use.result (args : Nat → Word) (p : Bool) : Use → Word
  | .bit => if p then 1 else 0
  | .branch => if p then 7 else 11
  | .select => if p then args 2 else args 3

def Test.run (t : Test) (args : Nat → Word) :=
  t.use.result args ((t.a.get args).ult (t.b.get args))

-- The extra subtraction bit is CF on x64, !C on A64. HI uses C and !Z.
def borrow (a b : Word) := (a.zeroExtend 65 - b.zeroExtend 65).msb

theorem flags (a b : Word) :
    borrow a b = a.ult b ∧
    ((a ^^^ (1 <<< 63)).slt (b ^^^ (1 <<< 63))) = a.ult b := by
  unfold borrow
  bv_decide

theorem conditions (a b : Word) :
    control.condHolds 3 (control.subFlags a b) = a.ult b ∧
    control.condHolds 8 (control.subFlags a b) = b.ult a := by
  have ult : decide (b.toNat ≤ a.toNat) = (!a.ult b) := by
    apply Bool.eq_iff_iff.mpr
    simp [BitVec.ult]
  simp only [control.condHolds, control.subFlags, ult]
  change (!!a.ult b) = a.ult b ∧ (!a.ult b && !(a - b == 0)) = b.ult a
  bv_decide

-- Decode CMP followed by CSET, the conditional jump over the first
-- return or CSEL. A literal on the left swaps the operands and uses HI.
def arm (code : List Nat) : Option (Test × Bool) := do
  let (w,rest,ones) ← match code with
    | 0x92800011 :: w :: xs => some (w,xs,true)
    | w :: xs => some (w,xs,false)
    | _ => none
  let n := w / 32 % 32
  let r := w / 65536 % 32
  let imm := w / 1024 % 4096
  guard (n < 6)
  let a := Operand.arg n
  let b ← if ones then do
      guard (w = 0xeb11001f + 32*n)
      pure (Operand.literal (-1))
    else if w = 0xf100001f + 32*n + 1024*imm then pure (.literal (BitVec.ofNat 64 imm))
    else do
      guard (r < 6 ∧ w = 0xeb00001f + 32*n + 65536*r)
      pure (.arg r)
  let (use,swap) ← match rest with
    | [0x9a9f27e0,0xd65f03c0] => some (Use.bit,false)
    | [0x9a9f97e0,0xd65f03c0] => some (Use.bit,true)
    | [0x9a833040,0xd65f03c0] => some (Use.select,false)
    | [0x9a838040,0xd65f03c0] => some (Use.select,true)
    | [j,0xd28000e0,0xd65f03c0,0xd2800160,0xd65f03c0] => do
      guard (j = 0x54000062 ∨ j = 0x54000069)
      some (Use.branch,decide (j = 0x54000069))
    | _ => none
  return (⟨a,b,use⟩,swap)

def reg (i : Nat) : Option Operand := (indexed.argument false i).map Operand.arg

def x64 (bytes : List Nat) : Option Test := do
  let (a,b,rest) ← match bytes with
    | 0x41 :: 0xba :: k :: 0 :: 0 :: 0 :: rex :: 0x39 :: m :: xs => do
      guard (k < 256 ∧ m/64 = 3 ∧ m%8 = 2 ∧ (rex = 0x49 ∨ rex = 0x4d))
      -- cmp r10, argument
      pure (Operand.literal (BitVec.ofNat 64 k),← reg (m/8%8 + rex/4%2*8),xs)
    | rex :: 0x39 :: m :: xs => do
      guard (rex / 8 = 9 ∧ rex/2%2 = 0 ∧ m / 64 = 3)
      pure (← reg (m%8 + rex%2*8),← reg (m/8%8 + rex/4%2*8),xs)
    | rex :: 0x83 :: m :: k :: xs => do
      guard ((rex = 0x48 ∨ rex = 0x49) ∧ m/8 = 31 ∧ k < 256)
      pure (← reg (m%8 + rex%2*8),.literal ((BitVec.ofNat 8 k).signExtend 64),xs)
    | rex :: 0x85 :: m :: xs => do
      guard ((rex = 0x48 ∨ rex = 0x4d) ∧ m/64 = 3 ∧ m%8 = m/8%8)
      pure (← reg (m%8 + rex%2*8),.literal 0,xs)
    | _ => none
  let use ← match rest with
    | [15,0x92,0xc0,15,0xb6,0xc0,0xc3] => some Use.bit
    | [0x73,6,0xb8,7,0,0,0,0xc3,0xb8,11,0,0,0,0xc3] => some Use.branch
    | [0x48,0x89,0xc8,0x48,15,0x42,0xc2,0xc3] => some Use.select
    | _ => none
  return ⟨a,b,use⟩

def normalize (p : Test × Bool) : Test :=
  let (t,swap) := p
  if swap then ⟨t.b,t.a,t.use⟩ else t

def check (a x : List Nat) (t : Test) :=
  decide ((arm a).map normalize = some t ∧ x64 x = some t)

def armRun (args : Nat → Word) (p : Test × Bool) :=
  let (t,swap) := p
  let l := t.a.get args
  let r := t.b.get args
  t.use.result args (control.condHolds (if swap then 8 else 3) (control.subFlags l r))

def x64Run (args : Nat → Word) (t : Test) :=
  t.use.result args (borrow (t.a.get args) (t.b.get args))

theorem sound (ok : check a x t = true) (args : Nat → Word) :
    (arm a).map (armRun args) = some (t.run args) ∧
    (x64 x).map (x64Run args) = some (t.run args) := by
  obtain ⟨ha,hx⟩ := of_decide_eq_true ok
  constructor
  · obtain ⟨⟨s,swap⟩,h,rfl⟩ := Option.map_eq_some_iff.mp ha
    rw [h, Option.map_some]
    cases swap
    · exact congrArg (fun p => some (s.use.result args p)) (conditions _ _).1
    · exact congrArg (fun p => some (s.use.result args p)) (conditions _ _).2
  · rw [hx, Option.map_some]
    exact congrArg (fun p => some (t.use.result args p)) (flags _ _).1

end unsignedCmp
