import dartc.isa.encoding

namespace heap_words
open encoding (little displacement)

-- Reversing the word first makes CLZ count from the low end.
def armSource (code : List Nat) (trailing : Bool) : Option Nat := do
  let rm ← match trailing, code with
    | true, [rm,0,0xc0,0xda,0,0x10,0xc0,0xda,0xc0,3,0x5f,0xd6] => some rm
    | false, [rm,0x10,0xc0,0xda,0xc0,3,0x5f,0xd6] => some rm
    | _, _ => none
  guard (rm < 256 ∧ rm % 32 = 0)
  return rm / 32

-- Both bit scans set ZF on zero and leave their destination undefined.
-- Only BSR requires an inversion after the conditional move.
structure Count where
  src : Nat
  onZero : Nat
  mask : Nat

def x64 (code : List Nat) (trailing : Bool) : Option Count := do
  let 0x41 :: 0xbb :: a :: b :: c :: d :: rex :: 0x0f :: scan :: src ::
      0x49 :: 0x0f :: 0x44 :: 0xc3 :: tail := code | none
  let m ← match trailing, scan, tail with
    | true, 0xbc, [0xc3] => some 0
    | false, 0xbd, [0x48,0x83,0xf0,m,0xc3] => some m
    | _, _, _ => none
  guard ((rex = 0x48 ∨ rex = 0x49) ∧ src / 8 = 24 ∧ m < 128)
  let r := rex % 2 * 8 + src % 8
  guard (r ≠ 11)
  return ⟨r, little a b c d, m⟩

-- Number the possible outcomes of either scan by bit index. Index 64 means ZF.
def Count.run (op : Count) (i : Nat) :=
  (if i = 64 then op.onZero else i) ^^^ op.mask

def expected (trailing : Bool) (i : Nat) := if trailing || i = 64 then i else 63 - i

def counts (arm amd : List Nat) (n : Nat) (low : Bool) : Bool :=
  match x64 amd low with
  | none => false
  | some op => decide (armSource arm low = some n ∧ [7,6,2,1,8,9][n]? = some op.src) &&
    (List.range 65).all (fun i => op.run i == expected low i)

theorem counts_sound {arm amd n low} (ok : counts arm amd n low = true) :
    armSource arm low = some n ∧ ∃ op, x64 amd low = some op ∧
    [7,6,2,1,8,9][n]? = some op.src ∧ ∀ i, i ≤ 64 → op.run i = expected low i := by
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
