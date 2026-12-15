import dartc.isa.encoding

namespace indexed
open encoding (logical execute logical_sound Logic)
open arithmetic (Word)

-- Inputs by argument position, independently of the two register files.
inductive Access where
  | read
  | write
  | literal (n : Nat)
  deriving DecidableEq

structure Instruction where
  base : Nat
  index : Nat
  op : Access
  deriving DecidableEq

def a64 (words : List Nat) : Option Instruction := do
  let (w,op,t) ← match words with
    | [w,0xd65f03c0] =>
      if w / 2^22 % 2 = 1 then some (w,Access.read,0)
      else some (w,Access.write,2)
    | [m,w,0xd65f03c0] => do
      let n := m / 32 % 65536
      guard (m = 0xd2800011 + n * 32)
      pure (w,Access.literal (n%256),17)
    | _ => none
  let n := w / 32 % 32
  let m := w / 65536 % 32
  let opcode := if op = .read then 0x38606800 else 0x38206800
  guard (n < 8 ∧ m < 8 ∧ w = opcode + m * 65536 + n * 32 + t)
  return ⟨n,m,op⟩

-- For a store the function returns its base argument, moved from
-- rdi to rax before the access. movzx writes eax after reading both inputs.
def argument (moved : Bool) : Nat → Option Nat
  | 7 => some 0
  | 6 => some 1
  | 2 => some 2
  | 1 => some 3
  | 8 => some 4
  | 9 => some 5
  | 0 => if moved then some 0 else none
  | _ => none

def x64 (bytes : List Nat) : Option Instruction := do
  let (moved,code) := match bytes with
    | 0x48 :: 0x89 :: 0xf8 :: rest => (true,rest)
    | _ => (false,bytes)
  let (rex,body) := match code with
    | r :: rest => if 0x40 ≤ r ∧ r < 0x44 then (r,rest) else (0,code)
    | [] => (0,code)
  let (sib,op) ← match moved,body with
    | false,[0x0f,0xb6,4,sib,0xc3] => some (sib,Access.read)
    | true,[0x88,0x14,sib,0xc3] => some (sib,Access.write)
    | true,[0xc6,4,sib,n,0xc3] => some (sib,Access.literal n)
    | _,_ => none
  guard (sib < 64 ∧ sib % 8 ≠ 5)
  let n ← argument moved (rex%2*8 + sib%8)
  let m ← argument moved (rex/2%2*8 + sib/8)
  return ⟨n,m,op⟩

def check (arm amd : List Nat) (src : Instruction) :=
  decide (a64 arm = some src ∧ x64 amd = some src)

structure Observation where
  address : Word
  store : Option (BitVec 8)
  result : Word

def memory (args : Nat → Word) (bytes : Word → BitVec 8) (i : Instruction) : Observation :=
  let p := args i.base + args i.index
  match i.op with
  | .read => ⟨p,none,(bytes p).zeroExtend 64⟩
  | .write => ⟨p,some ((args 2).truncate 8),args 0⟩
  | .literal n => ⟨p,some (BitVec.ofNat 8 n),args 0⟩

theorem checked (ok : check arm amd src = true) (args : Nat → Word) (bytes : Word → BitVec 8) :
    (a64 arm).map (memory args bytes) = some (memory args bytes src) ∧
    (x64 amd).map (memory args bytes) = some (memory args bytes src) := by
  have ⟨a,x⟩ := of_decide_eq_true ok
  rw [a,x]
  exact ⟨rfl,rfl⟩

-- MOVZ with no shift into the integer result register, followed by RET.
def small (code : List Nat) (n : Nat) : Bool :=
  decide (n < 65536 ∧ code = [0xd2800000 + n * 32, 0xd65f03c0])

theorem small_sound (ok : small code n = true) :
    ∃ w, code = [w,0xd65f03c0] ∧ w / 2^21 = 0x694 ∧
      w % 32 = 0 ∧ w / 32 % 65536 = n := by
  have ⟨bound, h⟩ := of_decide_eq_true ok
  exact ⟨_, h, by omega, by omega, by omega⟩

def constant (code : List Nat) (bits : Word) : Bool :=
  match code with
  | [w,0xd65f03c0] => w < 2^32 && logical (BitVec.ofNat 32 w) 0 31 .bor bits
  | _ => false

theorem materialized (ok : constant code bits = true) :
    ∃ w, code = [w,0xd65f03c0] ∧ execute (BitVec.ofNat 32 w) 0 = some bits := by
  unfold constant at ok
  split at ok
  · rename_i w
    have g := logical_sound (Bool.and_eq_true_iff.mp ok).2 0
    exact ⟨w,rfl,by simpa [Logic.apply] using g.2⟩
  contradiction

-- Every block stays intact and the first block stays first. The proof
-- about relative transfers checks the new final destinations separately.
def ordered (source actual : List Nat) :=
  decide (source.head? = actual.head? ∧ source.Perm actual ∧ source.Nodup)

theorem sameBlocks (ok : ordered source actual = true) :
    source.head? = actual.head? ∧ actual.Nodup ∧ ∀ x, x ∈ actual ↔ x ∈ source := by
  have ⟨first,perm,unique⟩ := of_decide_eq_true ok
  exact ⟨first,perm.nodup_iff.mp unique,fun _ => perm.mem_iff.symm⟩

end indexed
