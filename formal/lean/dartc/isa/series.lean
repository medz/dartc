import dartc.isa.bytes

namespace series
open arithmetic (Word)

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
  | 2, i::j::k::l::xs => return (a,signed (encoding.little i j k l) (2^32),xs)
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
