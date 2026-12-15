import Std
import dartc.runtime.arguments

namespace command

abbrev Word := BitVec 64

def room (n q r d : Word) : Bool :=
  !((n ||| (if n == q then r - d else q - n)).slt 0)

theorem limits (n q r d : Word) (hq : q.msb = false) (hr : r.msb = false)
    (hd : d.msb = false) :
    room n q r d = (!n.msb && (n.ult q || (n == q && !(r.ult d)))) := by
  unfold room
  bv_decide

theorem safe (negative hex : Bool) (n d : Word)
    (h : d.toNat < if hex then 16 else 10) :
    room n (if hex then 1152921504606846975 else 922337203685477580)
      (if hex then 15 else if negative then 8 else 7) d = true ↔
    (if hex then 16 else 10) * n.toNat + d.toNat ≤
    (if hex then 2^64 - 1 else if negative then 2^63 else 2^63 - 1) := by
  have hd : d.msb = false := by
    rw [BitVec.msb_eq_decide]
    split at h <;> simp <;> omega
  rw [limits _ _ _ _ (by cases hex <;> decide)
      (by cases hex <;> cases negative <;> decide) hd, ← cutoff negative hex _ _ h]
  cases hex <;> cases negative <;>
    simp [admits, BitVec.ult, BitVec.msb_eq_decide, ← BitVec.toNat_inj] <;> omega

/-- The numeric and alphabetic edges supply the digit to the overflow
test. Each test goes to its rejection edge when its result is negative. -/
inductive Expr where
  | imm (x : Word)
  | char | base | acc | quotient | remainder | x
  | add (a b : Expr) | sub (a b : Expr) | mul (a b : Expr) | bor (a b : Expr)
  | choose (a b yes no : Expr)
  deriving DecidableEq

def Expr.eval (c base n q r d : Word) : Expr → Word
  | .imm k => k
  | .char => c
  | .base => base
  | .acc => n
  | .quotient => q
  | .remainder => r
  | .x => d
  | .add a b => eval c base n q r d a + eval c base n q r d b
  | .sub a b => eval c base n q r d a - eval c base n q r d b
  | .mul a b => eval c base n q r d a * eval c base n q r d b
  | .bor a b => eval c base n q r d a ||| eval c base n q r d b
  | .choose a b y z =>
    if eval c base n q r d a == eval c base n q r d b then eval c base n q r d y
    else eval c base n q r d z

structure Loop where
  decimal : Word × Word × Word
  hex : Word × Word × Word
  number : Expr × Expr
  alpha : Expr × Expr
  overflow : Expr
  next : Expr
  deriving DecidableEq

def Loop.bounds (k : Loop) (neg hex : Bool) : Word × Word × Word :=
  if hex then k.hex else
  (k.decimal.1, k.decimal.2.1, (if neg then 1 else 0) + k.decimal.2.2)

def Loop.decode (k : Loop) (hex : Bool) (c : Word) : Option Word :=
  let run := Expr.eval c (k.bounds false hex).1 0 0 0 0
  if !(run k.number.1).slt 0 then some (run k.number.2) else
  if !(run k.alpha.1).slt 0 then some (run k.alpha.2) else none

def Loop.step (k : Loop) (neg hex : Bool) (n d : Word) : Bool × Word :=
  let (radix,q,r) := k.bounds neg hex
  let run := Expr.eval 0 radix n q r d
  (!(run k.overflow).slt 0, run k.next)

def model : Loop :=
  let m : Expr := .add .char (.imm (-48))
  let a : Expr := .add (.bor .char (.imm 32)) (.imm (-97))
  ⟨(10,922337203685477580,7), (16,1152921504606846975,15),
    (.bor m (.sub (.imm 9) m),m),
    (.bor a (.sub (.add .base (.imm (-11))) a),.add a (.imm 10)),
    .bor .acc (.choose .acc .quotient (.sub .remainder .x) (.sub .quotient .acc)),
    .add (.mul .acc .base) .x⟩

def matchesLoop (k : Loop) : Bool := decide (k = model)

theorem decode_checked (ok : matchesLoop k = true) (hex : Bool) (c : Fin 256) :
    ((k.decode hex (BitVec.ofNat 64 c)).map BitVec.toNat) =
      (digit c).filter (fun d => decide (d < if hex then 16 else 10)) := by
  have eq := of_decide_eq_true ok
  subst k
  revert hex c
  decide +kernel

theorem step_checked (ok : matchesLoop k = true) (negative hex : Bool) (n d : Word)
    (h : d.toNat < if hex then 16 else 10) :
    ((k.step negative hex n d).1 = true ↔
      (if hex then 16 else 10) * n.toNat + d.toNat ≤
      (if hex then 2^64 - 1 else if negative then 2^63 else 2^63 - 1)) ∧
    (k.step negative hex n d).2 = n * (if hex then 16 else 10) + d := by
  have eq := of_decide_eq_true ok
  subst k
  have bound := safe negative hex n d h
  cases negative <;> cases hex <;> exact ⟨bound, rfl⟩

end command
