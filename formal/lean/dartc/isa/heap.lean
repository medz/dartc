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

-- In an isolated image the heap state at byte zero has an address already
-- in a reserved register. Decode LDR X0,[Xn,#u] and MOV RAX,[Rn+disp8].
def armSlot (code : List Nat) : Option (Nat × Nat) := do
  let [a,b,c,d,0xc0,3,0x5f,0xd6] := code | none
  let w := little a b c d
  guard (w / 2^22 = 0xf9400000 / 2^22 ∧ w % 32 = 0)
  return (w / 32 % 32, (w / 1024 % 4096) * 8)

def x64Slot (code : List Nat) : Option (Nat × Nat) := do
  let [0x49,0x8b,m,k,0xc3] := code | none
  guard (m / 8 = 8 ∧ m % 8 ≠ 4 ∧ k < 128)
  return (8 + m % 8,k)

def readsSlot (arm amd : List Nat) (k : Nat) : Bool :=
  decide (armSlot arm = some (28,k) ∧ x64Slot amd = some (15,k))

theorem readsSlot_sound (ok : readsSlot arm amd k = true) :
    armSlot arm = some (28,k) ∧ x64Slot amd = some (15,k) :=
  of_decide_eq_true ok

-- Decode LDP Xt,Xt2,[X0] followed by SUB X0,Xn,Xm. The pair sees the
-- original base even when the second result takes its register.
def difference (code : List Nat) : Option (Nat × Nat) := do
  let [a,b,c,d,e,f,g,h,0xc0,3,0x5f,0xd6] := code | none
  let l := little a b c d
  let s := little e f g h
  guard (l / 2^15 = 0xa9400000 / 2^15 ∧ l / 32 % 32 = 0)
  guard (s / 2^21 = 0xcb000000 / 2^21 ∧ s % 32 = 0 ∧ s / 1024 % 64 = 0)
  let low := l % 32
  let high := l / 1024 % 32
  guard (low ≠ high ∧ low ≠ 31 ∧ high ≠ 31)
  let atReg := fun r => if r = low then some 0 else if r = high then some 8 else none
  return (← atReg (s / 32 % 32), ← atReg (s / 2^16 % 32))

def subtracts (code : List Nat) (left right : Nat) : Bool :=
  decide (difference code = some (left,right))

theorem subtracts_sound (ok : subtracts code left right = true) (mem : Nat → BitVec 64) :
    (difference code).map (fun p => mem p.1 - mem p.2) = some (mem left - mem right) := by
  simp only [subtracts, decide_eq_true_eq] at ok
  rw [ok]
  rfl

-- The reservation and an active grant have different upper-bound slots.
-- Decode the two subtractions, rotations and unsigned comparison.
structure Test where
  stop : Nat
  candidate : Nat
  limit : Nat
  deriving DecidableEq

def testArm (code : List Nat) : Option Test := do
  let [0xf9400781,s,0xcb010000,x,0xcb010041,n,
       0xeb01001f,0x9a9f27e0,0xd65f03c0] := code | none
  guard (s / 4194304 = 0xf9400000 / 4194304 ∧ s % 1024 = 0x382 ∧
         x / 65536 = 0x93c0 ∧ x % 1024 = 0 ∧ n / 65536 = 0x93c1 ∧ n % 1024 = 0x21)
  return ⟨s / 1024 % 4096 * 8, x / 1024 % 64, n / 1024 % 64⟩

def testX64 (code : List Nat) : Option Test := do
  let [0x49,0x8b,0x47,8, 0x49,0x8b,0x77,s,
       0x49,0x89,0xfa, 0x49,0x29,0xc2, 0x4c,0x89,0xd7,
       0x48,0xc1,0xcf,x] := code.take 21 | none
  let [0x49,0x89,0xf2, 0x49,0x29,0xc2, 0x4c,0x89,0xd0,
       0x48,0xc1,0xc8,n, 0x48,0x39,0xc7,
       0x0f,0x92,0xc0, 0x0f,0xb6,0xc0, 0xc3] := code.drop 21 | none
  return ⟨s,x,n⟩

abbrev W := BitVec 64

def membership (offset : Nat) (arm amd : List Nat) :=
  decide ((offset = 24 ∨ offset = 40) ∧
    testArm arm = some ⟨offset,3,3⟩ ∧ testX64 amd = some ⟨offset,3,3⟩)

-- Aligned offsets sort in bytes and words alike. Every immediate tag
-- moves above the entire reservation under an unsigned comparison.
theorem below (x n : W) (endAligned : n &&& 7 = 0) :
    (x.rotateRight 3).ult (n.rotateRight 3) =
      (x.ult n && (x &&& 7 == 0)) := by
  bv_decide

theorem split (x low high : W) (order : low ≤ high)
    (limit : high ≤ 0x200000000) (l : low &&& 7 = 0) (h : high &&& 7 = 0) :
    (x.rotateRight 3).ult (if (x.rotateRight 3).ult (high.rotateRight 3)
       then low.rotateRight 3 else 0x40000000) =
    ((x &&& 7 == 0) && (x.ult low || (decide (high ≤ x) && x.ult 0x200000000))) := by
  bv_decide

-- The number of bitmap bytes to clear is unchanged.
theorem mapBytes (n : W) (aligned : n &&& 7 = 0) :
    (n.rotateRight 3 >>> 5) = ((n >>> 5) >>> 3) := by
  bv_decide

theorem membership_sound (ok : membership offset arm amd = true) (x start stop : W)
    (bounds : start ≤ stop) (base : start &&& 7 = 0)
    (whole : (stop - start) &&& 7 = 0) :
    ∃ t, testArm arm = some t ∧ testX64 amd = some t ∧ t.stop = offset ∧
      ((x - start).rotateRight t.candidate).ult ((stop - start).rotateRight t.limit) =
      (decide (start ≤ x) && x.ult stop && (x &&& 7 == 0)) := by
  simp only [membership, decide_eq_true_eq] at ok
  refine ⟨⟨offset,3,3⟩, ok.2.1, ok.2.2, rfl, ?_⟩
  rw [below _ _ whole]
  bv_decide

-- The index is either the second argument or the fourth, which is RCX
-- on System V. Add a live fourth argument after the operation.
inductive Binary where
  | shift | bor | band | xor
  deriving DecidableEq

structure Bits where
  op : Binary
  fourth : Bool
  deriving DecidableEq

def armBits (code : List Nat) : Option Bits := do
  let (w, live) ← match code with
    | [w, 0xd65f03c0] => some (w, false)
    | [w, 0x8b030000, 0xd65f03c0] => some (w, true)
    | _ => none
  let rm := if live then 3 else 1
  if w = 0xaa000000 + rm * 65536 then return ⟨.bor, live⟩
  if w = 0xca000000 + rm * 65536 then return ⟨.xor, live⟩
  if w = 0x8a000000 + rm * 65536 then return ⟨.band, live⟩
  guard (w = 0x9ac02000 + rm * 65536)
  return ⟨.shift, live⟩

def amdBits (code : List Nat) : Option Bits := do
  let 0x48::0x89::0xf8::op := code | none -- RDI to RAX
  let (kind, live, tail) ← match op with
    | 0x48::9::0xf0::s => some (Binary.bor, false, s)
    | 0x48::9::0xc8::s => some (Binary.bor, true, s)
    | 0x48::0x31::0xf0::s => some (Binary.xor, false, s)
    | 0x48::0x31::0xc8::s => some (Binary.xor, true, s)
    | 0x48::0x21::0xf0::s => some (Binary.band, false, s)
    | 0x48::0x21::0xc8::s => some (Binary.band, true, s)
    | 0x48::0xd3::0xe0::s => some (Binary.shift, true, s)
    | 0x49::0x89::0xcb::0x48::0x89::0xf1::
      0x48::0xd3::0xe0::0x4c::0x89::0xd9::s => some (Binary.shift, false, s)
    | _ => none
  guard (tail = if live then [0x48,0x8d,4,8,0xc3] else [0xc3])
  return ⟨kind, live⟩

def Bits.run (op : Bits) (a b c : W) : W :=
  let index := if op.fourth then c else b
  let r := match op.op with
    | .shift => a <<< (index.toNat % 64)
    | .bor => a ||| index
    | .band => a &&& index
    | .xor => a ^^^ index
  if op.fourth then r + c else r

def bits (arm amd : List Nat) (kind : Binary) (live : Bool) : Bool :=
  decide (armBits arm = some ⟨kind,live⟩ ∧ amdBits amd = some ⟨kind,live⟩)

theorem bits_sound (h : bits arm amd kind live = true) (x y z : W) :
    let r := if live then z else y
    let value := match kind with
      | .shift => x <<< (r &&& 63)
      | .bor => x ||| r
      | .band => x &&& r
      | .xor => x ^^^ r
    let expected := some (if live then value + z else value)
    (armBits arm).map (fun op => op.run x y z) = expected ∧
    (amdBits amd).map (fun op => op.run x y z) = expected := by
  simp only [bits, decide_eq_true_eq] at h
  simp only [h.1, h.2, Option.map_some, Bits.run, Option.some.injEq, and_self]
  have low (n : W) : n.toNat % 64 = (n &&& 63).toNat := by
    rw [BitVec.toNat_and]
    exact (Nat.and_two_pow_sub_one_eq_mod n.toNat 6).symm
  cases kind <;> simp only [low, BitVec.shiftLeft_eq']


-- The destination of a variable shift may be the dying count, RCX or
-- neither. Track the incoming registers through MOV and SHL up to the
-- outgoing tail call, including the other arguments that remain live.
inductive Operand where
  | source (r : Nat)
  | shifted (value count : Operand)
  deriving DecidableEq

def Operand.eval (r : Nat → W) : Operand → W
  | .source k => r k
  | .shifted v c => v.eval r <<< ((c.eval r).toNat % 64)

def shiftArgs := [7,6,2,1]

def transfer (v : Nat → Operand) : List Nat → Option (List Operand)
  | [0xe9,0,0,0,0] => some (shiftArgs.map v)
  | rex::op::rm::rest => do
    guard (0x48 ≤ rex ∧ rex ≤ 0x4f ∧ 0xc0 ≤ rm ∧ rm < 256)
    let d := rm % 8 + 8 * (rex % 2)
    guard (d ∈ shiftArgs ∨ d = 10 ∨ d = 11)
    let x ← match op with
      | 0x89 => some (v (rm / 8 % 8 + 8 * (rex / 4 % 2)))
      | 0xd3 => if rm / 8 % 8 = 4 then some (.shifted (v d) (v 1)) else none
      | _ => none
    transfer (fun i => if i = d then x else v i) rest
  | _ => none

def passesShift (code : List Nat) (a b d : Nat) : Bool :=
  decide (d ∈ shiftArgs ∧ transfer .source code = some (shiftArgs.map fun i =>
    if i = d then .shifted (.source a) (.source b) else .source i))

theorem passesShift_sound (h : passesShift code a b d = true) (r : Nat → W) :
    (transfer .source code).map (List.map (Operand.eval r)) =
      some (shiftArgs.map fun i => if i = d then r a <<< (r b &&& 63) else r i) := by
  have low : (r b).toNat % 64 = (r b &&& 63).toNat := by
    rw [BitVec.toNat_and]
    exact (Nat.and_two_pow_sub_one_eq_mod (r b).toNat 6).symm
  simp only [passesShift, decide_eq_true_eq] at h
  rw [h.2, Option.map_some, List.map_map]
  congr 2
  funext i
  simp only [Function.comp_apply]
  split <;> simp only [Operand.eval, low, BitVec.shiftLeft_eq']

-- A signed immediate in an x64 group-1 operation extends to 64 bits.
def constantMask (code : List Nat) : Option W := do
  let 0x48::0x89::0xf8::0x48::op::0xe0::rest := code | none
  match op, rest with
  | 0x83, [b, 0xc3] => return (BitVec.ofNat 8 b).signExtend 64
  | 0x81, [a,b,c,d,0xc3] => return (BitVec.ofNat 32 (little a b c d)).signExtend 64
  | _, _ => none

def masking (arm amd : List Nat) (k : W) : Bool :=
  match arm with
  | [w,0xd65f03c0] => encoding.logical (BitVec.ofNat 32 w) 0 0 .band k &&
                       decide (constantMask amd = some k)
  | _ => false

theorem masking_sound (h : masking arm amd k = true) (x : W) :
    ∃ w, arm = [w,0xd65f03c0] ∧
      encoding.execute (BitVec.ofNat 32 w) x = some (x &&& k) ∧
      (constantMask amd).map (fun y => x &&& y) = some (x &&& k) := by
  unfold masking at h
  split at h
  · simp only [Bool.and_eq_true, decide_eq_true_eq] at h
    exact ⟨_, rfl, (encoding.logical_sound h.1 x).2, by rw [h.2]; rfl⟩
  · contradiction

-- The result register is the object address. The first payload word
-- and the backwards pairs cover the body, even for an odd word count.
def clearCode (stop pos : Nat) := [
  0xf900041f, 0x91004000 + stop, 0x14000003, 0xa93f7c1f + pos * 32,
  0xd1004000 + pos * 33, 0xeb00001f + pos * 65536 + stop * 32, 0x54ffffab]

def clear (words : List Nat) : Bool :=
  let stop := (words[1]?).getD 0 % 32
  let pos := (words[4]?).getD 0 % 32
  decide (0 < stop ∧ stop < 31 ∧ 0 < pos ∧ pos < 31 ∧ stop ≠ pos ∧
    words = clearCode stop pos)

-- The first jump reaches CMP before either pair store. Only the
-- signed less-than edge returns to STP.
theorem clear_control (ok : clear words = true) :
    (encoding.arm 8 0x14000000 ((words[2]?).getD 0)).map encoding.Relative.destination = some 20 ∧
    (encoding.arm 24 0x5400000b ((words[6]?).getD 0)).map encoding.Relative.destination = some 12 := by
  simp only [clear, decide_eq_true_eq] at ok
  rw [ok.2.2.2.2.2]
  change (encoding.arm 8 0x14000000 0x14000003).map encoding.Relative.destination = some 20 ∧
    (encoding.arm 24 0x5400000b 0x54ffffab).map encoding.Relative.destination = some 12
  decide

-- STP writes the last two remaining words, then the cursor retreats.
-- All words above it were cleared by previous iterations.
theorem clear_step (h : clear words = true)
    (more : base + 16 < cursor) (aligned : cursor % 8 = base % 8)
    (room : cursor ≤ limit) :
    (∃ stop pos, 0 < stop ∧ stop < 31 ∧ 0 < pos ∧ pos < 31 ∧
      stop ≠ pos ∧ words = clearCode stop pos) ∧
    base + 8 ≤ cursor - 16 ∧ cursor - 16 < cursor ∧
    cursor - 16 ≤ limit ∧ (cursor - 16) % 8 = base % 8 ∧
    ∀ p, cursor - 16 ≤ p → p < limit →
      (cursor - 16 ≤ p ∧ p < cursor) ∨ (cursor ≤ p ∧ p < limit) := by
  simp only [clear, decide_eq_true_eq] at h
  refine ⟨⟨_, _, h⟩, by omega, by omega, by omega, by omega, ?_⟩
  intro p lo hi
  omega

theorem clear_done (stop : cursor ≤ base + 16) (p : Nat) (lo : base + 8 ≤ p)
    (hi : p < limit) :
    (base + 8 ≤ p ∧ p < base + 16) ∨ (cursor ≤ p ∧ p < limit) := by omega

-- A default block is a constant jump. It can be neither a walk step
-- (which reads a reference) nor a loop header (which branches).
-- Delaying such blocks preserves the entry and every labelled body.
def schedule (hot : α → Bool) (entry : α) (rest : List α) :=
  entry :: (rest.filter hot ++ rest.filter fun b => !hot b)

theorem schedule_sound (hot : α → Bool) (entry : α) (rest : List α) :
    (schedule hot entry rest).Perm (entry :: rest) :=
  (List.filter_append_perm hot rest).cons entry

-- Decode both reads, the conditional transfer to the default and its
-- jump back to the shared return. X0 is both argument and result on
-- AArch64. The first x64 load goes from RDI to RAX.
structure Lookup where
  link : Nat
  field : Nat
  absent : W
  deriving DecidableEq

def nullableArm (code : List Nat) : Option Lookup := do
  let [a,0xb4000060,b,0xd65f03c0,c,0x17fffffe] := code | none
  let offset := fun w : Nat => w / 1024 % 4096
  let n := c / 32 % 65536
  guard (a = 0xf9400000 + offset a * 1024 ∧ b = 0xf9400000 + offset b * 1024 ∧
    c = 0x92800000 + n * 32)
  return ⟨offset a * 8,offset b * 8,~~~(BitVec.ofNat 64 n)⟩

def nullableAmd (code : List Nat) : Option Lookup := do
  let [0x48,0x8b,0x47,a,0x48,0x85,0xc0,0x74,5,0x48,0x8b,0x40,b,0xc3,
        0x48,0xc7,0xc0,w,x,y,z,0xeb,0xf6] := code | none
  guard (a < 128 ∧ b < 128)
  return ⟨a,b,(BitVec.ofNat 32 (little w x y z)).signExtend 64⟩

def observe (base : W) (mem : W → W) (query : Lookup) : List W × W :=
  let first := base + BitVec.ofNat 64 query.link
  let ref := mem first
  let second := ref + BitVec.ofNat 64 query.field
  if ref = 0 then ([first],query.absent) else ([first,second],mem second)

def nullable (arm amd order : List Nat) (link field : Nat) (missing : Int) : Bool :=
  let query : Lookup := ⟨link,field,BitVec.ofInt 64 missing⟩
  decide (order = schedule (· != 1) 0 [1,2,3] ∧
    nullableArm arm = some query ∧ nullableAmd amd = some query)

theorem nullable_sound (ok : nullable arm amd order link field missing = true)
    (base : W) (mem : W → W) :
    order.Perm [0,1,2,3] ∧
    let first := base + BitVec.ofNat 64 link
    let ref := mem first
    let next := ref + BitVec.ofNat 64 field
    let expected := if ref = 0 then ([first],BitVec.ofInt 64 missing) else ([first,next],mem next)
    (nullableArm arm).map (observe base mem) = some expected ∧
    (nullableAmd amd).map (observe base mem) = some expected := by
  simp only [nullable, decide_eq_true_eq] at ok
  rw [ok.1,ok.2.1,ok.2.2]
  exact ⟨schedule_sound _ _ _, rfl, rfl⟩

end heap_words
