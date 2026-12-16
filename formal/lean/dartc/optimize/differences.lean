import dartc.optimize.reductions

/- The first difference of a counted sum. Opaque operations keep their
   identity, input expressions and order, including writes and calls. -/
namespace differences
open mir reductions

theorem adjacent (g : Guard) (f : Nat → Word) (n : Nat) (seed : Word) :
    fold g f none (n+1) seed - fold g f none n seed = f (n+1) := by
  rw [meaning g f none (Nat.zero_le (n+1)), meaning g f none (Nat.zero_le n)]
  change ranges.loop f 0 (n+1) seed - ranges.loop f 0 n seed = _
  rw [ranges.subtotal f (Nat.zero_le (n+1)), ranges.subtotal f (Nat.zero_le n)]
  simp only [ranges.total]
  grind

inductive Expr where
  | input (id : Nat)
  | result (position : Nat)
  | null
  | lit (value : Word)
  | add (a b : Expr)
  | band (a b : Expr)
  | sub (a b : Expr)
  | series (n seed term : Expr) (index : Bool)
  deriving DecidableEq

def count (g : Guard) (v : Word) : Nat :=
  if g = .eq ∨ v.toNat < 2^63 then v.toNat else 0

def value (g : Guard) (args results : Env) : Expr → Word
  | .input i => args i
  | .result i => results i
  | .null => 0
  | .lit v => v
  | .add a b => value g args results a + value g args results b
  | .band a b => value g args results a &&& value g args results b
  | .sub a b => value g args results a - value g args results b
  | .series n s t byIndex =>
    let f := fun i => if byIndex then BitVec.ofNat 64 i else value g args results t
    fold g f none (count g (value g args results n)) (value g args results s)

-- The mask bounds its result even when the other operand is unknown.
def interval : Expr → Option (Nat × Nat)
  | .lit c => if c.toNat < 2^63 then some (c.toNat,c.toNat) else none
  | .band _ b => (interval b).map fun r => (0,r.2)
  | .add a b => match interval a, interval b with
    | some (l,h), some (i,j) => if h+j < 2^63 then some (l+i,h+j) else none
    | _, _ => none
  | _ => none

theorem bounds (e : Expr) (ok : interval e = some (l,h)) :
    l ≤ (value g args results e).toNat ∧ (value g args results e).toNat ≤ h ∧ h < 2^63 := by
  induction e generalizing l h with
  | lit c =>
    simp only [interval] at ok
    split at ok <;> simp_all [value] <;> omega
  | band a b _ ih =>
    simp only [interval, Option.map_eq_some_iff] at ok
    obtain ⟨⟨i,j⟩, r, eq⟩ := ok
    cases eq
    have p := ih r
    rw [value, BitVec.toNat_and]
    exact ⟨Nat.zero_le _, Nat.le_trans Nat.and_le_right p.2.1, p.2.2⟩
  | add a b ha hb =>
    simp only [interval] at ok
    cases u : interval a with
    | none => simp [u] at ok
    | some x =>
      cases v : interval b with
      | none => simp [v] at ok
      | some y =>
        obtain ⟨i,j⟩ := x
        obtain ⟨k,m⟩ := y
        have p := ha u
        have q := hb v
        simp only [u, v] at ok
        split at ok
        · cases ok
          rw [value, BitVec.toNat_add, Nat.mod_eq_of_lt (by omega)]
          omega
        · contradiction
  | _ => simp [interval] at ok

def positive (n : Expr) : Bool :=
  match interval n with
  | some (lo,_) => decide (0 < lo)
  | none => false

theorem step (p : positive n = true) :
    let v := value g args results n
    count g v = count g (v-1) + 1 ∧ BitVec.ofNat 64 (count g v) = v := by
  unfold positive at p
  split at p
  · rename_i l h r
    have bound := bounds (g := g) (args := args) (results := results) n r
    have pos := of_decide_eq_true p
    dsimp only
    have small : (value g args results n).toNat < 2^63 := by omega
    have pred : (value g args results n - 1).toNat + 1 =
        (value g args results n).toNat := by
      rw [BitVec.toNat_sub, show (1 : Word).toNat = 1 from rfl]
      omega
    have less : (value g args results n - 1).toNat < 2^63 := by omega
    rw [count, ite_eq_left (Or.inr small), count, ite_eq_left (Or.inr less)]
    exact ⟨pred.symm, by simp⟩
  · contradiction

def difference (a b : Expr) : Expr :=
  match a,b with
  | .series n s t k, .series (.sub m (.lit c)) u v j =>
    if n = m ∧ c = 1 ∧ s = u ∧ t = v ∧ k = j ∧ positive n = true
    then if k then n else t
    else .sub a b
  | _,_ => .sub a b

theorem difference_value (a b : Expr) :
    value g args results (difference a b) = value g args results a - value g args results b := by
  unfold difference
  split
  · rename_i n s t k m c u v j
    split
    · next ok =>
      rcases ok with ⟨rfl,rfl,rfl,rfl,rfl,pos⟩
      have ⟨more,same⟩ := step (g := g) (args := args) (results := results) pos
      simp only [value, more, adjacent]
      rw [← more, same]
      split <;> rfl
    · rfl
  · rfl

def simplify : Expr → Expr
  | .add a b => .add (simplify a) (simplify b)
  | .band a b => .band (simplify a) (simplify b)
  | .sub a b => difference (simplify a) (simplify b)
  | .series n s t k => .series (simplify n) (simplify s) (simplify t) k
  | other => other

theorem preserve (e : Expr) : value g args results (simplify e) = value g args results e := by
  induction e <;> simp_all [simplify, difference_value, value]

-- Certificate for the decreasing variant and the source of each addend.
structure Loop where
  test : Guard
  swapped : Bool
  byIndex : Bool

def Loop.args (r : Loop) (n s : Nat) : List Nat :=
  (if r.swapped then [s,n] else [n,s]) ++ (if r.byIndex then [] else [8])

def Loop.code (r : Loop) : Fn :=
  let test : Op × End := match r.test with
    | .lt => (.other 0 [0,2], .branch 3 1 [] 2 [])
    | .gt => (.other 0 [2,0], .branch 3 2 [] 1 [])
    | .eq => (.other 4 [0,2], .branch 3 1 [] 2 [])
  [⟨0,r.args 0 1,[(2,.lit (if r.test = .lt then 1 else 0)),(3,test.1)],test.2⟩,
   ⟨1,[],[],.ret 1⟩,
   ⟨2,[],[(4,.lit 1),(5,.other 8 [0,4]),(6,.add 1 (if r.byIndex then 0 else 8)),
     (7,.call (r.args 5 6))],.ret 7⟩]

def Loop.apply (r : Loop) (args : List Expr) : Option Expr := do
  let a :: b :: more := args | none
  let (n,s) := if r.swapped then (b,a) else (a,b)
  match r.byIndex,more with
  | true,[] => return .series n s (.lit 0) true
  | false,[v] => return .series n s v false
  | _,_ => none

abbrev Trace (α : Type) := List (Nat × List α) × α

def project (f : α → β) (t : Trace α) : Trace β :=
  (t.1.map (fun (k,vs) => (k,vs.map f)),f t.2)

-- An ordinary expansion stays in the block. A tail expansion has a
-- single jump to a fresh block, with no new block parameters.
def straight : Fn → Option (List Nat × List (Nat × Op) × Nat)
  | [⟨0,params,ops,.ret v⟩] => some (params,ops,v)
  | [⟨0,params,ops,.jump k []⟩,⟨j,[],rest,.ret v⟩] =>
    if k = j ∧ k ≠ 0 then some (params,ops ++ rest,v) else none
  | _ => none

def observe (f : Fn) (argv : List Expr) (call : List Expr → Option Expr) :
    Option (Trace Expr) := do
  let (params,ops,ret) ← straight f
  guard (params.length = argv.length)
  let mut vars := params.zip argv
  let mut trace : List (Nat × List Expr) := []
  for (i,op) in ops do
    let inputs ← op.inputs.mapM fun v => vars.lookup v
    let e ← match op, inputs with
      | .lit x, [] => pure (.lit x)
      | .add .., [a,b] => pure (.add a b)
      | .other 8 _, [a,b] => pure (.sub a b)
      | .other 28 _, [a,b] => pure (.band a b)
      | .other 44 _, [] => pure .null
      | .call _, vs => call vs
      | .other k _, vs =>
        guard (64 ≤ k)
        let index := trace.length
        trace := (k,vs) :: trace
        pure (.result index)
      | _,_ => none
    vars := (i,e) :: vars
  return (trace.reverse, ← vars.lookup ret)

def original (r : Loop) (wrapper input : Fn) : Option (Trace Expr) :=
  observe input [.input 0] fun vs => do
    let ([],v) ← observe wrapper vs r.apply | none
    return v

def emitted (f : Fn) : Option (Trace Expr) :=
  observe f [.input 0] (fun _ => none)

def valid (f : Fn) : Bool := decide (defined f).Nodup && arities f

def accepts (r : Loop) (sum wrapper input output : Fn) : Bool :=
  decide (sum = r.code) && [sum,wrapper,input,output].all valid &&
  match original r wrapper input, emitted output with
  | some before, some after => decide (project simplify before = after ∧ before ≠ after)
  | _,_ => false

theorem sameTrace (t : Trace Expr) (g args results) :
    project (value g args results) (project simplify t) = project (value g args results) t := by
  simp [project, List.map_map, Function.comp_def, preserve]

theorem sound (ok : accepts r sum wrapper input output = true) (args results : Env) :
    sum = r.code ∧
    ∃ a b, original r wrapper input = some a ∧ emitted output = some b ∧
      project (value r.test args results) a = project (value r.test args results) b := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  refine ⟨ok.1.1, ?_⟩
  have ok' := ok.2
  split at ok'
  · rename_i a b h k
    obtain ⟨rfl,_⟩ := of_decide_eq_true ok'
    exact ⟨a,_,h,k,(sameTrace _ _ _ _).symm⟩
  · contradiction
end differences
