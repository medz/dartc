import dartc.isa.bytes

namespace updates
open arithmetic (Word)

structure Access where
  base : Nat
  offset : Option (Nat × Bool)
  mask : Nat
  put : Bool
  deriving DecidableEq

-- LDR and STR must address the same doubleword, keeping the base,
-- index and mask alive. X16 is neither an argument nor the result.
def arm (code : List Nat) : Option Access := do
  let [load,op,store,0xd65f03c0] := code | none
  let n := load / 32 % 32
  let m := load / 65536 % 32
  let k := op / 65536 % 32
  let scaled := load / 4096 % 2
  let put := op / 2^29 % 2 == 1
  let bits := 0xf8206810 + m * 65536 + scaled * 4096 + n * 32
  guard (n < 8 ∧ m < 8 ∧ k < 8 ∧ load = bits + 2^22 ∧ store = bits)
  guard (op = (if put then 0xaa000210 else 0x8a000210) + k * 65536)
  return ⟨n,some (m,scaled == 1),k,put⟩

-- The move preserves the first argument in RAX. A SIB scale is either
-- one byte or eight. Decode all three REX extensions independently.
def amd (code : List Nat) : Option Access := do
  let 0x48 :: 0x89 :: 0xf8 :: rex :: op :: rm :: tail := code | none
  guard (0x48 ≤ rex ∧ rex < 0x50 ∧ (op = 9 ∨ op = 33) ∧ rm < 64)
  let mask ← indexed.argument true (rm / 8 + rex / 4 % 2 * 8)
  let (base,off) ← match tail with
    | [0xc3] => do
      guard (rex / 2 % 2 = 0)
      let base ← indexed.argument true (rm % 8 + rex % 2 * 8)
      pure (base,none)
    | [sib,0xc3] => do
      guard (rm % 8 = 4 ∧ (sib / 64 = 0 ∨ sib / 64 = 3))
      let base ← indexed.argument true (sib % 8 + rex % 2 * 8)
      let index ← indexed.argument true (sib / 8 % 8 + rex / 2 % 2 * 8)
      pure (base,some (index,sib / 64 == 3))
    | _ => none
  return ⟨base,off,mask,op == 9⟩

def address (machine : Bool) (args : Nat → Word) (a : Access) :=
  match a.offset with
  | none => args a.base
  | some (i,false) => args a.base + args i
  | some (i,true) =>
    if machine then args a.base + (args i <<< 3) else args a.base - args i * (-8)

-- Each uninterrupted sequence has one read, one write and no other
-- visible result. The memory may be unaligned and the inputs may alias.
def effect (machine : Bool) (args : Nat → Word) (read : Word → Word) (a : Access) :=
  let p := address machine args a
  (p,if a.put then read p ||| args a.mask else read p &&& args a.mask,args 0)

theorem same (args : Nat → Word) (read : Word → Word) (a : Access) :
    effect true args read a = effect false args read a := by
  have h : address true args a = address false args a := by
    unfold address
    split
    · rfl
    · rfl
    · have scaled (p i : Word) : p + (i <<< 3) = p - i * (-8) := by
        rw [BitVec.mul_neg, BitVec.sub_neg, BitVec.shiftLeft_eq_mul_twoPow]
        rfl
      exact scaled _ _
  simp only [effect,h]

def check (a x : List Nat) (src : Access) :=
  decide (amd x = some src ∧ (src.offset ≠ none → arm a = some src))

theorem checked (ok : check a x src = true) (args : Nat → Word) (read : Word → Word) :
    (amd x).map (effect true args read) = some (effect false args read src) ∧
    (src.offset ≠ none →
      (arm a).map (effect true args read) = some (effect false args read src)) := by
  have ⟨hx,ha⟩ := of_decide_eq_true ok
  constructor
  · rw [hx,Option.map_some,same]
  · intro indexed
    rw [ha indexed,Option.map_some,same]

def bic (a : List Nat) : Option (Nat × Nat) := do
  let [w,0xd65f03c0] := a | none
  let i := w / 65536 % 32
  let j := w / 32 % 32
  guard (i < 8 ∧ j < 8 ∧ w = 0x8a200000 + i * 65536 + j * 32)
  return (i,j)

theorem clear (ok : bic a = some (i,j)) (args : Nat → Word) :
    (bic a).map (fun p => args p.2 &&& ~~~(args p.1)) =
      some ((args i ^^^ (-1)) &&& args j) := by
  rw [ok,Option.map_some]
  congr 1
  change args j &&& ~~~(args i) = _
  bv_decide

-- XOR RAX,RAX on a full word, then the register form of BTS. A copy may
-- already have materialized the literal before clearing the result.
def bit (code : List Nat) : Option (Nat × Bool) := do
  let body := match code with
    | 0xb8 :: 1 :: 0 :: 0 :: 0 :: rest => rest
    | 0x48 :: 0xc7 :: 0xc0 :: 255 :: 255 :: 255 :: 255 :: rest => rest
    | _ => code
  let 0x48 :: 0x31 :: 0xc0 :: rex :: 0x0f :: 0xab :: rm :: tail := body | none
  guard ((rex = 0x48 ∨ rex = 0x4c) ∧ 192 ≤ rm ∧ rm < 256 ∧ rm % 8 = 0)
  let i ← indexed.argument false ((rm-192)/8 + rex/4%2*8)
  match tail with
  | [0xc3] => some (i,false)
  | [0x48,0xf7,0xd8,0xc3] => some (i,true)
  | _ => none

def setOne (w : Word) := 1#64 <<< (w.toNat % 64)

theorem unique (w : Word) (n : Nat) :
    (setOne w).getLsbD n = true ↔ n = w.toNat % 64 := by
  simp only [setOne,BitVec.getLsbD_shiftLeft,BitVec.getLsbD_one,Bool.and_eq_true,
    Bool.not_eq_true',decide_eq_true_eq,decide_eq_false_iff_not]
  omega

theorem shifted (ok : bit x = some (i,high)) (args : Nat → Word) :
    (bit x).map (fun p =>
      let m := setOne (args p.1)
      if p.2 then -m else m) =
      some (((if high then (-1) else 1) : Word) <<< ((args i).toNat % 64)) := by
  rw [ok,Option.map_some]
  cases high
  · rfl
  · exact congrArg some BitVec.shiftLeft_neg.symm

end updates
