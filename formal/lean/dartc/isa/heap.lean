import dartc.isa.encoding

namespace heap_words
open encoding (little displacement)

-- AArch64 CLZ X0,Xn followed by RET. The argument register is Xn.
def armSource (code : List Nat) : Option Nat := do
  let [rm, 0x10, 0xc0, 0xda, 0xc0, 3, 0x5f, 0xd6] := code | none
  guard (rm < 256 ∧ rm % 32 = 0)
  return rm / 32

-- BSR sets ZF on zero and does not define its result in that case.
-- MOV R11D,u32; BSR RAX,r; CMOVE RAX,R11; XOR RAX,i8; RET.
structure Count where
  src : Nat
  onZero : Nat
  mask : Nat

def x64 (code : List Nat) : Option Count := do
  let [0x41, 0xbb, a,b,c,d, rex, 0x0f, 0xbd, src, 0x49, 0x0f, 0x44, 0xc3,
    0x48, 0x83, 0xf0, m, 0xc3] := code | none
  guard ((rex = 0x48 ∨ rex = 0x49) ∧ src / 8 = 24 ∧ m < 128)
  let r := rex % 2 * 8 + src % 8
  guard (r ≠ 11)
  return ⟨r, little a b c d, m⟩

-- Number the possible BSR outcomes by bit index. Index 64 means ZF.
def Count.run (op : Count) (i : Nat) :=
  (if i = 64 then op.onZero else i) ^^^ op.mask

def leading (i : Nat) := if i = 64 then 64 else 63 - i

def counts (arm amd : List Nat) (n : Nat) : Bool :=
  match x64 amd with
  | none => false
  | some op => decide (armSource arm = some n ∧ [7,6,2,1,8,9][n]? = some op.src) &&
    (List.range 65).all (fun i => op.run i == leading i)

theorem counts_sound {arm amd n} (ok : counts arm amd n = true) :
    armSource arm = some n ∧ ∃ op, x64 amd = some op ∧
    [7,6,2,1,8,9][n]? = some op.src ∧ ∀ i, i ≤ 64 → op.run i = leading i := by
  unfold counts at ok
  split at ok
  · contradiction
  next op h =>
    simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
      List.mem_range, beq_iff_eq] at ok
    exact ⟨ok.1.1, op, h, ok.1.2, fun i hi => ok.2 i (by omega)⟩

-- The leaf returns its only argument in RAX and writes through RAX.
-- MOV r/m64,imm32 sign extends, the narrower writes truncate.
structure Write where
  offset : Int
  bytes : Nat
  value : Nat
  deriving DecidableEq

def store (code : List Nat) : Option Write := do
  let 0x48 :: 0x89 :: 0xf8 :: tail := code | none
  let (n, data) ← match tail with
    | 0xc6 :: rest => some (1,rest)
    | 0xc7 :: rest => some (4,rest)
    | 0x48 :: 0xc7 :: rest => some (8,rest)
    | _ => none
  let modRM :: rest := data | none
  guard (modRM % 64 = 0)
  let k := if modRM = 0 then 0 else if modRM = 64 then 1 else 4
  let off ← displacement (modRM / 64) (rest.take k)
  match n, rest.drop k with
  | 1, [x,0xc3] => return ⟨off,1,x⟩
  | _, [a,b,c,d,0xc3] =>
    let word := BitVec.ofNat 32 (little a b c d)
    return ⟨off,n,(word.signExtend (n*8)).toNat⟩
  | _, _ => none

def writes (code : List Nat) (off : Int) (n : Nat) (v : Int) : Bool :=
  decide (store code = some ⟨off,n,(BitVec.ofInt (8*n) v).toNat⟩)

theorem writes_sound {code off n v} (ok : writes code off n v = true) :
    ∃ w, store code = some w ∧ w.offset = off ∧ w.bytes = n ∧
      BitVec.ofNat (8*n) w.value = BitVec.ofInt (8*n) v := by
  simp only [writes, decide_eq_true_eq] at ok
  refine ⟨_, ok, rfl, rfl, ?_⟩
  rw [BitVec.ofNat_toNat, BitVec.setWidth_eq]

end heap_words
