import dartc.optimize.blocks

namespace reader
open mir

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
  key : Word
  yes : Arm
  no : Arm
  deriving DecidableEq

def dispatch (f : Fn) : Option Dispatch := do
  let [⟨_, [p], [(t,.other 2 [o]), (k,.lit key), (c,.other 3 [l,r])],
        .branch cond y [] n []⟩, a, b, ⟨join,[v],[],.ret out⟩] := f | none
  guard ((defined f).Nodup ∧ (f.map (·.id)).Nodup ∧ p = o ∧ l = t ∧ r = k ∧
    c = cond ∧ v = out ∧ a.id = y ∧ b.id = n)
  return ⟨key,← arm p join a,← arm p join b⟩

structure Indexed where
  key : Word
  first : Nat
  below : Nat
  above : Nat
  op : Arithmetic

def indexed (f : Fn) : Option Indexed := do
  let [⟨_,[p],[(x,.read a i), (y,.other 4 [b,k,j,h]), (v,op)], .ret r⟩] := f | none
  guard ((defined f).Nodup ∧ a = p ∧ b = p ∧ v = r)
  return ⟨BitVec.ofNat 64 k,i,j,h,← operation x y op⟩

def Indexed.arms (i : Indexed) : Dispatch :=
  ⟨i.key, ⟨i.first,i.below,i.op⟩, ⟨i.first,i.above,i.op⟩⟩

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

end reader
