import dartc.optimize.mir

namespace reader
open mir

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
