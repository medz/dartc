import Std
import dartc.runtime.arguments

namespace command

abbrev Word := BitVec 64

-- Values at the numeric, alphabetic and overflow tests.
inductive Expr where
  | imm (x : Word)
  | char | base | acc | quotient | remainder | x
  | add (a b : Expr) | mul (a b : Expr) | bor (a b : Expr)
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
  | .mul a b => eval c base n q r d a * eval c base n q r d b
  | .bor a b => eval c base n q r d a ||| eval c base n q r d b

abbrev Test := Expr × Expr

structure Loop where
  decimal : Word × Word × Word
  hex : Word × Word × Word
  number : Test × Expr
  alpha : Test × Expr
  under : Test
  equal : Test
  excess : Test
  next : Expr
  deriving DecidableEq

def Loop.bounds (k : Loop) (neg hex : Bool) : Word × Word × Word :=
  if hex then k.hex else
  (k.decimal.1, k.decimal.2.1, (if neg then 1 else 0) + k.decimal.2.2)

def Loop.decode (k : Loop) (hex : Bool) (c : Word) : Option Word :=
  let run := Expr.eval c (k.bounds false hex).1 0 0 0 0
  let passes := fun (t : Test) => (run t.1).ult (run t.2)
  if passes k.number.1 then some (run k.number.2) else
  if passes k.alpha.1 then some (run k.alpha.2) else none

def Loop.step (k : Loop) (neg hex : Bool) (n d : Word) : Bool × Word :=
  let (radix,q,r) := k.bounds neg hex
  let run := Expr.eval 0 radix n q r d
  let passes := fun (t : Test) => (run t.1).ult (run t.2)
  let equal := run k.equal.1 == run k.equal.2
  (passes k.under || (equal && !passes k.excess), run k.next)

def model : Loop :=
  let m : Expr := .add .char (.imm (-48))
  let a : Expr := .add (.bor .char (.imm 32)) (.imm (-97))
  ⟨(10,922337203685477580,7), (16,1152921504606846975,15),
    ((m, .imm 10), m),
    ((a, .add .base (.imm (-10))), .add a (.imm 10)),
    (.acc, .quotient), (.acc, .quotient), (.remainder, .x),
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
  rw [← cutoff negative hex _ _ h]
  refine ⟨?_, by cases hex <;> cases negative <;> rfl⟩
  cases negative <;> cases hex <;>
    simp [Loop.step, Loop.bounds, model, Expr.eval, admits,
      BitVec.ult, ← BitVec.toNat_inj] <;> omega

end command
