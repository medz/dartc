import dartc.optimize.blocks

namespace reader
open mir

-- Index by tag to recover the declaration. Family zero has no shared base.
abbrev Shapes := List (Nat × Nat)

def family (s : Shapes) (i : Nat) : Nat := (s[i]?.getD (0,0)).1
def width (s : Shapes) (i : Nat) : Nat := (s[i]?.getD (0,0)).2

def precedes (s : Shapes) (a b : Nat) : Bool :=
  family s a == 0 || family s a != family s b || width s a < width s b ||
    (width s a == width s b && a < b)

def tags (s : Shapes) (order : List Nat) : Bool :=
  decide ((List.range s.length).Perm order ∧ order.Pairwise (fun a b => precedes s a b)) &&
    order.zipIdx.all (fun (i, t) => family s i == family s t && (family s i != 0 || i == t))

theorem tags_sound (h : tags s order = true) :
    order.Nodup ∧ (∀ i, i ∈ order ↔ i < s.length) ∧
    order.Pairwise (fun a b => precedes s a b) ∧
    ∀ p ∈ order.zipIdx, family s p.1 = family s p.2 ∧ (family s p.1 = 0 → p.1 = p.2) := by
  simp only [tags, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    beq_iff_eq, Bool.or_eq_true, bne_iff_ne] at h
  obtain ⟨⟨perm, sorted⟩, slots⟩ := h
  refine ⟨perm.nodup_iff.mp List.nodup_range, fun i => perm.mem_iff.symm.trans List.mem_range,
    sorted, fun p mem => ?_⟩
  have r := slots p mem
  exact ⟨r.1, fun eq => r.2.resolve_left (fun ne => ne eq)⟩

-- A scalar result of two reads from one receiver. The tag and the
-- receiver's fields cannot change during either straight-line arm.
inductive Arithmetic where
  | add
  | sub
  | mul
  deriving DecidableEq

def operation (x y : Nat) : Op → Option Arithmetic
  | .add a b => if a = x ∧ b = y then some .add else none
  | .other 0 [a,b] => if a = x ∧ b = y then some .mul else none
  | .other 1 [a,b] => if a = x ∧ b = y then some .sub else none
  | _ => none

structure Arm where
  left : Nat
  right : Nat
  op : Arithmetic
  deriving DecidableEq

def arm (p join : Nat) (b : Block) : Option Arm := do
  let ⟨_, [], [(u,.read x i), (v,.read y j), (r,op)], .jump dst [out]⟩ := b | none
  guard (x = p ∧ y = p ∧ dst = join ∧ r = out)
  return ⟨i,j,← operation u v op⟩

structure Dispatch where
  tags : List Nat
  key : Word
  yes : Arm
  no : Arm
  deriving DecidableEq

def dispatch (f : Fn) : Option Dispatch := do
  let [⟨_, [p], [(t,.other 2 (o :: tags)), (k,.lit key), (c,.other 3 [l,r])],
        .branch cond y [] n []⟩, a, b, ⟨join,[v],[],.ret out⟩] := f | none
  guard ((defined f).Nodup ∧ (f.map (·.id)).Nodup ∧ p = o ∧ l = t ∧ r = k ∧
    c = cond ∧ v = out ∧ a.id = y ∧ b.id = n)
  return ⟨tags,key,← arm p join a,← arm p join b⟩

structure Indexed where
  tags : List Nat
  key : Word
  first : Nat
  below : Nat
  above : Nat
  op : Arithmetic

def indexed (f : Fn) : Option Indexed := do
  let [⟨_,[p],[(x,.read a i), (y,.other 4 (b :: k :: j :: h :: tags)), (v,op)], .ret r⟩] := f | none
  guard ((defined f).Nodup ∧ a = p ∧ b = p ∧ v = r)
  return ⟨tags,BitVec.ofNat 64 k,i,j,h,← operation x y op⟩

def Indexed.arms (i : Indexed) : Dispatch :=
  ⟨i.tags,i.key, ⟨i.first,i.below,i.op⟩, ⟨i.first,i.above,i.op⟩⟩

def accepts (before after : Fn) : Bool :=
  match indexed after with
  | none => false
  | some i => decide (dispatch before = some i.arms)

-- Compare which words are read, even when the two fields have the same
-- value. No field in the other alternative need exist.
def Dispatch.reads (d : Dispatch) (tag : Word) :=
  if tag.slt d.key then d.yes else d.no

def Indexed.reads (i : Indexed) (tag : Word) : Arm :=
  ⟨i.first, if tag.slt i.key then i.below else i.above, i.op⟩

theorem accepts_sound (ok : accepts before after = true) (tag : Word) :
    ∃ d i, dispatch before = some d ∧ indexed after = some i ∧
      d.reads tag = i.reads tag := by
  unfold accepts at ok
  split at ok
  · contradiction
  next i e =>
    refine ⟨i.arms, i, of_decide_eq_true ok, e, ?_⟩
    unfold Dispatch.reads Indexed.reads Indexed.arms
    cases tag.slt i.key <;> simp

-- Load addresses in lowered code, including the intermediate base. The
-- unselected address need not lie in the object, but must not be read.
structure Addresses where
  key : Word
  first : Word
  delta : Word
  displacement : Word
  op : Arithmetic

def addresses (f : Fn) : Option Addresses := do
  let [⟨_,[p],[(u,.read a i), (t,.read b 0), (d,.lit delta), (x,.add e g),
    (k,.lit key), (c,.other 3 [l,r]), (m,.other 5 [cond,y,n]),
    (v,.read obj j), (w,op)], .ret out⟩] := f | none
  guard ((defined f).Nodup ∧ p = a ∧ p = b ∧ p = e ∧ d = g ∧ t = l ∧ k = r ∧
    c = cond ∧ x = y ∧ p = n ∧ m = obj ∧ w = out)
  return ⟨key, BitVec.ofNat 64 i, delta, BitVec.ofNat 64 j, ← operation u v op⟩

def offset (i : Nat) := BitVec.ofNat 64 ((i+1)*8)

def lowers (after code : Fn) : Bool :=
  match indexed after, addresses code with
  | some i, some a => decide (i.key = a.key ∧ i.op = a.op ∧ offset i.first = a.first ∧
      offset i.below = a.delta + a.displacement ∧ offset i.above = a.displacement)
  | _, _ => false

def Addresses.reads (a : Addresses) (p tag : Word) :=
  (p + a.first, (if tag.slt a.key then p + a.delta else p) + a.displacement, a.op)

theorem lowers_sound (ok : lowers after code = true) (p tag : Word) :
    ∃ i a, indexed after = some i ∧ addresses code = some a ∧
      a.reads p tag = (p + offset (i.reads tag).left, p + offset (i.reads tag).right,
        (i.reads tag).op) := by
  unfold lowers at ok
  split at ok
  next i a hi ha =>
    obtain ⟨k, op, left, below, above⟩ := of_decide_eq_true ok
    refine ⟨i,a,hi,ha,?_⟩
    simp only [Addresses.reads, Indexed.reads, k, op, left]
    cases tag.slt a.key
    · simp [above]
    · simp [below, BitVec.add_assoc]
  · contradiction

-- Compare valid field addresses separately at each of the two tags.
-- A computed base outside the object is never dereferenced on its own.
structure Scaled where
  first : Word
  factor : Word
  displacement : Word
  op : Arithmetic

def scaled (f : Fn) : Option Scaled := do
  let [⟨_,[p],[(u,.read a i), (t,.read b 0), (d,.lit factor),
        (x,.other 6 [base,tag,step]), (v,.read obj j), (w,op)], .ret out⟩] := f | none
  guard ((defined f).Nodup ∧ p = a ∧ p = b ∧ p = base ∧ t = tag ∧ d = step ∧
    x = obj ∧ w = out)
  return ⟨BitVec.ofNat 64 i, factor, BitVec.ofNat 64 j, ← operation u v op⟩

def Scaled.agrees (a : Scaled) (i : Indexed) (n : Nat) : Bool :=
  let t := BitVec.ofNat 64 n
  decide (- (t * a.factor) + a.displacement = offset (i.reads t).right)

def projects (after code : Fn) : Bool :=
  match indexed after, scaled code with
  | some i, some a => decide (i.tags.length = 2 ∧ i.op = a.op ∧
      offset i.first = a.first) && i.tags.all (a.agrees i)
  | _, _ => false

theorem projects_sound (ok : projects after code = true) (p : Word) :
    ∃ i a, indexed after = some i ∧ scaled code = some a ∧
      ∀ n ∈ i.tags, let t := BitVec.ofNat 64 n
                    (p + a.first, p - t * a.factor + a.displacement, a.op) =
                    (p + offset (i.reads t).left, p + offset (i.reads t).right,
                      (i.reads t).op) := by
  unfold projects at ok
  split at ok
  next i a hi ha =>
    simp only [Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at ok
    obtain ⟨⟨_, op, first⟩, agree⟩ := ok
    refine ⟨i,a,hi,ha,?_⟩
    intro n member
    have h := agree n member
    simp only [Scaled.agrees, decide_eq_true_eq] at h
    simp only [BitVec.sub_eq_add_neg, BitVec.add_assoc, h, Indexed.reads, first, op]
  · contradiction

-- AAPCS64 SUB X0,X0,X1,LSL #k and RET. On System V IMUL R11,RSI,
-- signed immediate followed by MOV RAX,RDI, SUB RAX,R11 and RET.
inductive Product where
  | shift (k : Nat)
  | immediate (value : Word)

def decode (arm : Bool) (code : List Nat) : Option Product := do
  if arm then
    let [op, 0xd65f03c0] := code | none
    let k := op / 1024 % 64
    guard (op = 0xcb010000 + k * 1024)
    return .shift k
  else
    match code with
    | [0x4c,0x6b,0xde,n,0x48,0x89,0xf8,0x4c,0x29,0xd8,0xc3] =>
        return .immediate ((BitVec.ofNat 8 n).signExtend 64)
    | [0x4c,0x69,0xde,a,b,c,d,0x48,0x89,0xf8,0x4c,0x29,0xd8,0xc3] =>
        let n := a + 256 * (b + 256 * (c + 256 * d))
        return .immediate ((BitVec.ofNat 32 n).signExtend 64)
    | _ => none

def Product.factor : Product → Word
  | .shift k => BitVec.twoPow 64 k
  | .immediate n => n

def Product.run (tag : Word) : Product → Word
  | .shift k => tag <<< k
  | .immediate n => tag * n

def selects (a : Bool) (code : List Nat) (factor : Word) : Bool :=
  decide ((decode a code).map Product.factor = some factor)

theorem selects_sound (ok : selects a code factor = true) (p tag : Word) :
    (decode a code).map (fun op => p - op.run tag) = some (p - tag * factor) := by
  cases h : decode a code with
  | none => simp [selects, h] at ok
  | some op =>
    simp only [selects, h, Option.map_some, decide_eq_true_eq, Option.some.injEq] at ok
    subst factor
    cases op <;> simp only [Option.map_some, Product.run, Product.factor, BitVec.shiftLeft_eq_mul_twoPow]

-- The object is in RDI. The index is either RSI or the word at RDI.
-- A positive factor needs NEG before the scale in the SIB byte.
structure Index where
  loaded : Bool
  negated : Bool
  scale : Nat
  disp : Word

def indexCode (code : List Nat) : Option Index := do
  let (loaded, negated, reg, rest) ← match code with
    | 0x48::0x8b::7::0x48::0xf7::0xd8::0x48::0x8b::s => some (true,true,0,s)
    | 0x48::0x8b::7::0x48::0x8b::s => some (true,false,0,s)
    | 0x49::0x89::0xf3::0x49::0xf7::0xdb::0x4a::0x8b::s => some (false,true,3,s)
    | 0x48::0x8b::s => some (false,false,6,s)
    | _ => none
  let (sib, disp) ← match rest with
    | [4,i,0xc3] => some (i, (0 : Word))
    | [68,i,n,0xc3] => some (i, (BitVec.ofNat 8 n).signExtend 64)
    | [132,i,a,b,c,d,0xc3] =>
        let n := a + 256 * (b + 256 * (c + 256 * d))
        some (i, (BitVec.ofNat 32 n).signExtend 64)
    | _ => none
  guard (sib % 64 = reg * 8 + 7 ∧ sib < 256)
  return ⟨loaded, negated, sib / 64, disp⟩

def Index.factor (i : Index) : Word :=
  let stride := BitVec.twoPow 64 i.scale
  if i.negated then stride else -stride

def Index.read (i : Index) (heap : Word → Word) (p tag : Word) : Word :=
  let value := if i.loaded then heap p else tag
  let reg := if i.negated then -value else value
  heap (p + (reg <<< i.scale) + i.disp)

def loads (code : List Nat) (loaded : Bool) (factor disp : Word) : Bool :=
  decide ((indexCode code).map (fun i => (i.loaded, i.factor, i.disp)) =
    some (loaded, factor, disp))

theorem loads_sound (h : loads code loaded factor disp = true)
    (heap : Word → Word) (p tag : Word) :
    (indexCode code).map (fun i => i.read heap p tag) =
      some (heap (p - (if loaded then heap p else tag) * factor + disp)) := by
  cases hi : indexCode code with
  | none => simp [loads, hi] at h
  | some i =>
    simp only [loads, hi, Option.map_some, decide_eq_true_eq, Option.some.injEq,
      Prod.mk.injEq] at h
    obtain ⟨rfl,rfl,rfl⟩ := h
    cases hn : i.negated <;>
      simp [Index.read, Index.factor, hn, -BitVec.mul_twoPow_eq_shiftLeft,
        BitVec.shiftLeft_eq_mul_twoPow,
        BitVec.sub_eq_add_neg, BitVec.neg_mul, BitVec.mul_neg]

-- LDR X0, [X0, X1 {, LSL #3}], RET. No other registers or extensions.
def armIndex : List Nat → Option Nat
  | [0xf8616800, 0xd65f03c0] => some 0
  | [0xf8617800, 0xd65f03c0] => some 3
  | _ => none

def armLoad (code : List Nat) (factor : Word) : Bool :=
  decide ((armIndex code).map (fun n => -BitVec.twoPow 64 n) = some factor)

theorem armLoad_sound (h : armLoad code factor = true) (heap : Word → Word) (p tag : Word) :
    (armIndex code).map (fun n => heap (p + (tag <<< n))) = some (heap (p - tag * factor)) := by
  cases hi : armIndex code with
  | none => simp [armLoad, hi] at h
  | some n =>
    simp only [armLoad, hi, Option.map_some, decide_eq_true_eq, Option.some.injEq] at h
    subst factor
    simp [BitVec.sub_eq_add_neg, BitVec.mul_neg, -BitVec.mul_twoPow_eq_shiftLeft,
      BitVec.shiftLeft_eq_mul_twoPow]

end reader
