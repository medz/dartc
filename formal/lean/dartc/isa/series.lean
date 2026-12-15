import dartc.isa.bytes

namespace series
open arithmetic (Word)

abbrev Writes := List (Nat × Word)

-- Each offset is relative to the same owner-local object. Equality of
-- these traces preserves every store, even one overwritten later.
def scalar : Nat → Nat → Word → Word → Writes
  | 0, _, _, _ => []
  | n+1, p, a, d => (p,a) :: scalar n (p+8) (a+d) d

theorem addresses (n p : Nat) (a d : Word) :
    (scalar n p a d).map Prod.fst = (List.range n).map (fun i => p+8*i) := by
  induction n generalizing p a with
  | zero => rfl
  | succ n ih =>
    rw [scalar, List.map_cons, ih, List.range_succ_eq_map]
    simp [List.map_map, Function.comp_def, Nat.mul_succ, Nat.add_assoc,
      Nat.add_comm]

theorem disjoint (i j p : Nat) (h : i < j) :
    p+8*i+8 ≤ p+8*j := by omega

def pairs : Nat → Nat → Word → Word → Word → Writes
  | 0, _, _, _, _ => []
  | n+1, p, a, b, k =>
    (p,a) :: (p+8,b) :: pairs n (p+16) (a+k) (b+k) k

theorem lanes (n p : Nat) (a d : Word) :
    pairs n p a (a+d) (d+d) = scalar (n*2) p a d := by
  induction n generalizing p a with
  | zero => rfl
  | succ n ih =>
    rw [Nat.succ_mul, pairs, scalar, scalar]
    rw [show a+(d+d) = a+d+d by bv_decide,
        show a+d+(d+d) = a+d+d+d by bv_decide, ih]

-- A nonzero initial trip count fits in a word. SUB and the test on
-- its result return to the top exactly when a further group is due.
theorem countdown (n : Nat) (h : n+1 < 2^64) :
    BitVec.ofNat 64 (n+1) - 1 = BitVec.ofNat 64 n ∧
    (BitVec.ofNat 64 n ≠ 0 ↔ 0 < n) := by
  constructor
  · rw [BitVec.ofNat_add, BitVec.ofNat_eq_ofNat, BitVec.add_sub_cancel]
  · rw [Ne, ← BitVec.toNat_inj, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]
    simp [Nat.pos_iff_ne_zero]

structure Plan where
  arg : Nat
  offset : Nat
  lo : Word
  hi : Word
  delta : Word
  groups : Nat
  deriving DecidableEq

def Plan.execute (r : Plan) : Writes :=
  pairs (r.groups*4) r.offset r.lo r.hi r.delta

def valid (r : Plan) (arg : Nat) (source : Writes) : Prop :=
  r.arg = arg ∧ 0 < r.groups ∧ r.groups < 2^64 ∧
  r.groups * 8 = source.length ∧
  r.delta = r.hi - r.lo + (r.hi - r.lo) ∧
  scalar (r.groups*8) r.offset r.lo (r.hi-r.lo) = source

instance (r arg source) : Decidable (valid r arg source) := by
  unfold valid
  infer_instance

theorem correct (h : valid r arg source) :
    r.arg = arg ∧ 0 < r.groups ∧ r.groups < 2^64 ∧ r.execute = source := by
  obtain ⟨base,pos,fits,_,step,trace⟩ := h
  refine ⟨base,pos,fits,?_⟩
  have e := lanes (r.groups*4) r.offset r.lo (r.hi-r.lo)
  rw [show r.lo+(r.hi-r.lo) = r.hi by bv_decide, ← step,
      Nat.mul_assoc] at e
  exact e.trans trace

-- MOVZ or MOVN starts a constant. Each following MOVK overwrites
-- precisely one halfword of x17. A logical immediate uses XZR.
def keep (x : Word) : List Nat → Word × List Nat
  | [] => (x,[])
  | w :: ws =>
    if w >>> 23 = 0x1e5 ∧ w%32 = 17 then
      let s := 16 * ((w >>> 21) % 4)
      keep ((x &&& ~~~((65535 : Word) <<< s)) |||
        (BitVec.ofNat 64 (w/32%65536) <<< s)) ws
    else (x,w :: ws)

def wide (code : List Nat) : Option (Word × List Nat) := do
  let w :: ws := code | none
  guard (w%32 = 17)
  let v := BitVec.ofNat 64 (w/32%65536) <<< (16 * ((w >>> 21) % 4))
  match w >>> 23 with
  | 0x1a5 => return keep v ws
  | 0x125 => return keep (~~~v) ws
  | 0x164 => do
    guard (w/32%32 = 31)
    return (← encoding.immediate (BitVec.ofNat 32 w),ws)
  | _ => none

-- Four STR Q31,[X16],#16 / ADD V31.2D,V31.2D,V30.2D pairs.
-- CBNZ X17 branches back nine instructions to the first store.
def arm (code : List Nat) : Option Plan := do
  let (a,0x9e67023f :: ws) ← wide code | none
  let (b,0x4e181e3f :: ws) ← wide ws | none
  let (d,w :: addr :: ws) ← wide ws | none
  guard (w = 0x4e080e3e)
  let reg := addr / 32 % 32
  let off := addr / 1024 % 4096
  guard (reg < 6 ∧ addr = 0x91000010 + reg*32 + off*1024)
  let (count,loop) ← wide ws
  let pair := [0x3c81061f,0x4efe87ff]
  guard (loop = pair ++ pair ++ pair ++ pair ++ [0xd1000631,0xb5fffef1,0xd65f03c0])
  return ⟨reg,off,a,b,d,count.toNat⟩

def little (a b c d : Nat) := a+256*(b+256*(c+256*d))

-- MOV R10D,imm32 zero extends. MOV r/m64,imm32 sign extends.
def literal (code : List Nat) : Option (Word × List Nat) :=
  match code with
  | 0x41::0xba::a::b::c::d::bs => some (BitVec.ofNat 64 (little a b c d),bs)
  | 0x49::0xc7::0xc2::a::b::c::d::bs =>
    some ((BitVec.ofNat 32 (little a b c d)).signExtend 64,bs)
  | 0x49::0xba::a::b::c::d::e::f::g::h::bs =>
    some (BitVec.ofNat 64 (little a b c d + 2^32*little e f g h),bs)
  | _ => none

-- MOVUPS to four successive displacements. PADDQ has no carry
-- between lanes. JNE backs up 49 bytes, including the branch.
def amd (code : List Nat) : Option Plan := do
  let 0x48 :: 0x89 :: 0xf8 :: bs := code | none
  let (a,0x66 :: 0x4d :: 15 :: 0x6e :: 0xfa :: bs) ← literal bs | none
  let (b,0x66 :: 0x4d :: 15 :: 0x6e :: 0xf2 ::
    0x66 :: 0x45 :: 15 :: 0x6c :: 0xfe :: bs) ← literal bs | none
  let (delta,0x66 :: 0x4d :: 15 :: 0x6e :: 0xf2 ::
    0x66 :: 0x45 :: 15 :: 0x6c :: 0xf6 :: rex :: 0x8d :: rm :: bs) ← literal bs | none
  guard ((rex = 0x4c ∨ rex = 0x4d) ∧ rm/8%8 = 2)
  let arg ← indexed.argument true (rm%8 + rex%2*8)
  let (off,rest) ← match rm/64, bs with
    | 0, bs => some (0,bs)
    | 1, k::xs => if k < 128 then some (k,xs) else none
    | 2, a::b::c::d::xs => if d < 128 then some (little a b c d,xs) else none
    | _, _ => none
  let 0x41::0xbb::i::j::k::l::loop := rest | none
  let add := [0x66,0x45,15,0xd4,0xfe]
  let step := fun n => [0x45,15,0x11,0x7a,n] ++ add
  guard (loop = [0x45,15,0x11,0x3a] ++ add ++ step 16 ++ step 32 ++ step 48 ++
    [0x49,0x83,0xc2,64,0x49,0x83,0xeb,1,0x75,0xcf,0xc3])
  return ⟨arg,off,a,b,delta,little i j k l⟩

def check (a x : List Nat) (base : Nat) (source : Writes) : Bool :=
  match arm a, amd x with
  | some p, some q => decide (p = q ∧ valid p base source)
  | _, _ => false

theorem sound (ok : check a x base source = true) :
    ∃ r, arm a = some r ∧ amd x = some r ∧ r.arg = base ∧
      0 < r.groups ∧ r.groups < 2^64 ∧ r.execute = source := by
  unfold check at ok
  split at ok
  · rename_i p q hp hq
    obtain ⟨rfl,h⟩ := of_decide_eq_true ok
    exact ⟨_,hp,hq,correct h⟩
  contradiction

namespace clear

-- PXOR XMM15,XMM15 clears both 64-bit lanes. MOVUPS stores all
-- sixteen bytes. MOVSD stores the low eight and preserves the rest.
abbrev Field := Nat × Int × Word

inductive Store where
  | pair (arg : Nat) (off : Int)
  | last (arg : Nat) (off : Int)

def fields : Store → List Field
  | .pair a p => [(a,p,0),(a,p+8,0)]
  | .last a p => [(a,p,0)]

def bytes (base : Nat → Int) (s : Store) : Int → Prop :=
  match s with
  | .pair a p => fun x => base a+p ≤ x ∧ x < base a+p+16
  | .last a p => fun x => base a+p ≤ x ∧ x < base a+p+8

def touches (base : Nat → Int) (f : Field) (x : Int) :=
  base f.1 + f.2.1 ≤ x ∧ x < base f.1 + f.2.1 + 8

theorem footprint (base : Nat → Int) (s : Store) (x : Int) :
    bytes base s x ↔ ∃ f ∈ fields s, touches base f x := by
  cases s <;> simp [bytes, fields, touches] <;> omega

def signed (v n : Nat) : Int :=
  if v < n/2 then (v : Int) else (v : Int) - n

-- Decode ModR/M after the optional scalar prefix. REX.R extends
-- the source register to 15. No SIB or RIP-relative operand.
def address (code : List Nat) : Option (Nat × Int × List Nat) := do
  let rex :: 15 :: 0x11 :: rm :: xs := code | none
  guard ((rex = 0x44 ∨ rex = 0x45) ∧ rm/8%8 = 7 ∧ rm%8 ≠ 4 ∧ rm%8 ≠ 5)
  let a ← indexed.argument true (rm%8 + rex%2*8)
  match rm/64, xs with
  | 0, xs => return (a,0,xs)
  | 1, n::xs => return (a,signed n 256,xs)
  | 2, i::j::k::l::xs => return (a,signed (little i j k l) (2^32),xs)
  | _, _ => none

-- Each recursive call consumes at least one byte. A scalar tail
-- must be the final instruction before returning the original RDI.
def stores : Nat → List Nat → Option (List Store)
  | _, [0xc3] => some []
  | _, 0xf2 :: xs => do
    let (a,p,[0xc3]) ← address xs | none
    return [.last a p]
  | 0, _ => none
  | n+1, xs => do
    let (a,p,rest) ← address xs
    return .pair a p :: (← stores n rest)

def decode (code : List Nat) : Option (List Store) := do
  guard (code.all (· < 256))
  let 0x48::0x89::0xf8::0x66::0x45::15::0xef::0xff::xs := code | none
  stores xs.length xs

def accepts (src : List Field) (code : List Nat) :=
  match decode code with
  | some ops => decide (2 ≤ src.length ∧ ops.flatMap fields = src)
  | none => false

theorem sound (ok : accepts src code = true) (base : Nat → Int) :
    ∃ ops, decode code = some ops ∧ ops.flatMap fields = src ∧
      (∀ f ∈ src, f.2.2 = 0) ∧
      ∀ x, (∃ s ∈ ops, bytes base s x) ↔ ∃ f ∈ src, touches base f x := by
  unfold accepts at ok
  split at ok
  next ops h =>
    obtain ⟨_,rfl⟩ := of_decide_eq_true ok
    refine ⟨ops,h,rfl,?_,?_⟩
    · intro f mem
      obtain ⟨s,_,hs⟩ := List.mem_flatMap.mp mem
      cases s <;> simp [fields] at hs
      · rcases hs with rfl | rfl <;> rfl
      · exact hs ▸ rfl
    · intro x
      simp only [List.mem_flatMap, footprint]
      constructor
      · rintro ⟨s,mem,f,g,t⟩
        exact ⟨f,⟨s,mem,g⟩,t⟩
      · rintro ⟨f,⟨s,mem,g⟩,t⟩
        exact ⟨s,mem,f,g,t⟩
  next => contradiction

end clear

end series
