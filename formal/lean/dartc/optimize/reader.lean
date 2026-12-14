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
  let [⟨_,[p],[(u,.read a i), (t,.other 7 [b]), (d,.lit delta), (x,.add e g),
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
  let [⟨_,[p],[(u,.read a i), (t,.other 7 [b]), (d,.lit factor),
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

-- AArch64 adds or subtracts a shifted index. System V LEA reads
-- either RSI with a scale, or the low product in R11.
inductive Product where
  | sub (k : Nat)
  | add (k : Nat)
  | immediate (value : Word)

def decode (arm : Bool) (code : List Nat) : Option Product := do
  if arm then
    let [op, 0xd65f03c0] := code | none
    let k := op / 1024 % 64
    if op = 0xcb010000 + k * 1024 then return .sub k
    guard (op = 0x8b010000 + k * 1024)
    return .add k
  else
    match code with
    | [0x48,0x8d,4,sib,0xc3] =>
        guard (sib < 256 ∧ sib % 64 = 0x37)
        return .add (sib / 64)
    | [0x4c,0x6b,0xde,n,0x4a,0x8d,4,0x1f,0xc3] =>
        guard (n < 256)
        return .immediate ((BitVec.ofNat 8 n).signExtend 64)
    | [0x4c,0x69,0xde,a,b,c,d,0x4a,0x8d,4,0x1f,0xc3] =>
        guard (a < 256 ∧ b < 256 ∧ c < 256 ∧ d < 256)
        let n := a + 256 * (b + 256 * (c + 256 * d))
        return .immediate ((BitVec.ofNat 32 n).signExtend 64)
    | _ => none

def Product.factor : Product → Word
  | .sub k => BitVec.twoPow 64 k
  | .add k => -BitVec.twoPow 64 k
  | .immediate n => -n

def Product.run (p tag : Word) : Product → Word
  | .sub k => p - (tag <<< k)
  | .add k => p + (tag <<< k)
  | .immediate n => p + tag * n

def selects (a : Bool) (code : List Nat) (factor : Word) : Bool :=
  decide ((decode a code).map Product.factor = some factor)

theorem selects_sound (ok : selects a code factor = true) (p tag : Word) :
    (decode a code).map (Product.run p tag) = some (p - tag * factor) := by
  cases h : decode a code with
  | none => simp [selects, h] at ok
  | some op =>
    simp only [selects, h, Option.map_some, decide_eq_true_eq, Option.some.injEq] at ok
    subst factor
    cases op <;> simp [Product.run, Product.factor, BitVec.sub_eq_add_neg, BitVec.mul_neg]

-- The object is in RDI. An index comes from RSI or a load at RDI.
-- Loading EAX or ESI discards the upper half of the object header.
-- A positive factor needs NEG before the scale in the SIB byte.
structure Index where
  loaded : Nat
  negated : Bool
  scale : Option Nat
  disp : Word

-- The ModR/M field names RAX, the base is RDI and the next instruction
-- must be RET. An index requires a SIB byte and the selected register.
def operand (loaded : Nat) (negated : Bool) (index : Option Nat) (bytes : List Nat) : Option Index := do
  let modrm :: rest := bytes | none
  let (scale, tail) ← match index, rest with
    | some reg, sib::tail =>
        guard (modrm % 64 = 4 ∧ sib % 64 = reg * 8 + 7 ∧ sib < 256)
        pure (some (sib / 64), tail)
    | none, tail =>
        guard (modrm % 64 = 7)
        pure (none, tail)
    | _, _ => none
  let disp ← match modrm / 64, tail with
    | 0, [0xc3] => some (0 : Word)
    | 1, [n,0xc3] => some ((BitVec.ofNat 8 n).signExtend 64)
    | 2, [a,b,c,d,0xc3] =>
        let n := a + 256 * (b + 256 * (c + 256 * d))
        some ((BitVec.ofNat 32 n).signExtend 64)
    | _, _ => none
  return ⟨loaded, negated, scale, disp⟩

def indexCode : List Nat → Option Index
  | 0x8b::7::0x48::0xf7::0xd8::0x48::0x8b::s => operand 4 true (some 0) s
  | 0x8b::7::0x48::0x8b::s => operand 4 false (some 0) s
  | 0x48::0x8b::7::0x48::0xf7::0xd8::0x48::0x8b::s => operand 8 true (some 0) s
  | 0x48::0x8b::7::0x48::0x8b::s => operand 8 false (some 0) s
  | 0x49::0x89::0xf3::0x49::0xf7::0xdb::0x4a::0x8b::s => operand 0 true (some 3) s
  | 0x48::0x8b::s => operand 0 false (some 6) s
  | _ => none

-- Load the first field into RAX. IMUL reads the second factor from
-- memory. The index is RSI or its negated copy in R11.
def multiplyCode (code : List Nat) : Option Index := do
  let 0x48::0x8b::0x47::8::tail := code | none
  let (loaded, rest) := match tail with
    | 0x8b::0x37::s => (4, s)
    | 0x48::0x8b::0x37::s => (8, s)
    | s => (0, s)
  match rest with
  | 0x49::0x89::0xf3::0x49::0xf7::0xdb::0x4a::0x0f::0xaf::s => operand loaded true (some 3) s
  | 0x48::0x0f::0xaf::m::s => operand loaded false (if m % 64 = 4 then some 6 else none) (m::s)
  | _ => none

def Index.factor (i : Index) : Word :=
  match i.scale with
  | none => 0
  | some k => if i.negated then BitVec.twoPow 64 k else -BitVec.twoPow 64 k

def indexValue (width : Nat) (header arg : Word) : Word :=
  match width with
  | 4 => header &&& 0xffffffff
  | 8 => header
  | _ => arg

def Index.read (i : Index) (heap : Word → Word) (p tag : Word) : Word :=
  let value := indexValue i.loaded (heap p) tag
  let reg := if i.negated then -value else value
  let offset := match i.scale with
    | none => 0
    | some k => reg <<< k
  heap (p + offset + i.disp)

def matchesField (decoded : Option Index) (loaded : Nat) (factor disp : Word) : Bool :=
  decide (decoded.map (fun i => (i.loaded, i.factor, i.disp)) = some (loaded, factor, disp))

theorem field_sound (h : matchesField decoded loaded factor disp = true)
    (heap : Word → Word) (p tag : Word) :
    decoded.map (fun i => i.read heap p tag) =
      some (heap (p - indexValue loaded (heap p) tag * factor + disp)) := by
  cases decoded with
  | none => simp [matchesField] at h
  | some i =>
    simp only [matchesField, Option.map_some, decide_eq_true_eq, Option.some.injEq,
      Prod.mk.injEq] at h
    obtain ⟨rfl,rfl,rfl⟩ := h
    cases hs : i.scale with
    | none => simp [Index.read, Index.factor, hs]
    | some k =>
      cases hn : i.negated <;>
        simp [Index.read, Index.factor, hs, hn, -BitVec.mul_twoPow_eq_shiftLeft,
          BitVec.shiftLeft_eq_mul_twoPow,
          BitVec.sub_eq_add_neg, BitVec.neg_mul, BitVec.mul_neg]

def loads (code : List Nat) := matchesField (indexCode code)
def multiplies (code : List Nat) := matchesField (multiplyCode code)

theorem loads_sound (h : loads code loaded factor disp = true)
    (heap : Word → Word) (p tag : Word) :
    (indexCode code).map (fun i => i.read heap p tag) =
      some (heap (p - indexValue loaded (heap p) tag * factor + disp)) :=
  field_sound h heap p tag

theorem multiplies_sound (h : multiplies code loaded factor disp = true)
    (heap : Word → Word) (p tag : Word) :
    (multiplyCode code).map (fun i => heap (p + 8) * i.read heap p tag) =
      some (heap (p + 8) * heap (p - indexValue loaded (heap p) tag * factor + disp)) := by
  have read := field_sound (decoded := multiplyCode code) h heap p tag
  simpa only [Option.map_map, Function.comp_def, Option.map_some] using
    congrArg (Option.map (heap (p + 8) * ·)) read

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
