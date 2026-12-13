import dartc.runtime.ranges
import dartc.optimize.scalars

/- Translation validation for counted sums. For fixed captures interpret
   each pure term as an arbitrary function of the index. -/
namespace reductions
open mir

inductive Guard where
  | lt | gt | eq
  deriving DecidableEq

-- Enter at the comparison. Only the owner writes the invariant words.
def sliced (g : Guard) (k cond acc next result : Nat) (terms : List (Nat × Op))
    (captures : List Nat := []) : Fn :=
  let more := if g = .eq then Op.other 4 [k+3,k] else Op.other 0 [k,k+3]
  let branch := if g = .eq then End.branch cond 3 [] 1 [k+3,k+4]
                else End.branch cond 1 [k+3,k+4] 3 []
  let extra := if captures.isEmpty then [] else [k+5]
  let reads := captures.zipIdx.map fun (v,i) => (v,Op.read (k+5) i)
  [⟨0,[k+1,k] ++ extra,(k+2,.lit 0) :: reads,.jump 2 [k+1,k+2]⟩,
   ⟨1,[0,acc],terms,.jump 2 [next,result]⟩,
   ⟨2,[k+3,k+4],[(cond,more)],branch⟩,
   ⟨3,[],[],.ret (k+4)⟩]

def program (g : Guard) (term : Op) (split : Bool) : Fn :=
  let limit : Nat × Op := (1,.lit (if g = .lt then 1 else 0))
  let factor := term == Op.other 12 [0,10]
  let inputs := if factor then [11,12] else [10]
  let extra := if factor then [10] else []
  let d := if factor then 2 else 0
  let step : List (Nat × Op) :=
    [(4,term),(5,.lit 1),(6,.other 8 [0,5]),(15+d,.add (14+d) 4)]
  if split then sliced g (18+d) 2 (14+d) 6 (15+d) (limit :: step) extra
  else
    let stop := End.branch 2 1 [12+d] 2 [12+d]
    let test : Op × End := match g with
      | .eq => (.other 4 [0,1], stop)
      | .lt => (.other 0 [0,1], stop)
      | .gt => (.other 0 [1,0], .branch 2 2 [12+d] 1 [12+d])
    [⟨4,inputs,[(11+d,.lit 0)],.jump 0 (inputs ++ [11+d])⟩,
     ⟨0,extra ++ [0,12+d],[limit,(2,test.1)],test.2⟩,
     ⟨1,[13+d],[(3,.lit 0)],.jump 3 [3,13+d]⟩,
     ⟨2,[14+d],step,.jump 0 (extra ++ [6,15+d])⟩,
     ⟨3,[9,16+d],[(17+d,.add (16+d) 9)],.ret (17+d)⟩]

def accepts (g : Guard) (term : Op) (fs : List scalars.Fact) (before after : Fn) : Bool :=
  scalars.accepts fs && (fs.any fun f => f.body == before) &&
  decide (term ∈ [Op.add 0 0, .other 12 [0,0], .other 12 [0,10], .other 8 [0,0], .other 1 [0]] ∧
    before = program g term false ∧ after = program g term true ∧
    (defined before).Nodup ∧ (defined after).Nodup) && arities before && arities after

-- On a split, both bounds lie in the nonnegative signed range. A call
-- outside that domain keeps its original limit and runs in a single piece.
def again (g : Guard) (low : Option Nat) (n : Nat) : Bool :=
  match g, low with
  | .eq, _ => decide (n ≠ low.getD 0)
  | .lt, none => !(decide (n < 1))
  | .gt, none => decide (0 < n)
  | _, some k => decide (k < n)

def fold (g : Guard) (term : Nat → Word) (low : Option Nat) : Nat → Word → Word
  | 0, acc => acc
  | n+1, acc => if again g low (n+1) then fold g term low n (acc + term (n+1)) else acc

theorem meaning (g : Guard) (term : Nat → Word) (low : Option Nat)
    (h : low.getD 0 ≤ n) (acc : Word) :
    fold g term low n acc = ranges.loop term (low.getD 0) n acc := by
  induction n generalizing acc with
  | zero => rfl
  | succ n ih =>
    have guard : again g low (n+1) = decide (low.getD 0 ≤ n) := by
      apply Bool.eq_iff_iff.mpr
      cases g <;> cases low <;> simp [again] at * <;> omega
    rw [fold, guard, ranges.loop]
    by_cases e : low.getD 0 ≤ n
    · simp only [e, decide_true, ↓reduceIte, ih e]
    · simp [e]

theorem pieces (g : Guard) (f : Nat → Word) (h : ranges.covers n rs = true) :
    (rs.map fun r => fold g f (some r.lo) r.hi 0).sum = ranges.combine f rs := by
  induction rs generalizing n with
  | nil => rfl
  | cons r rs ih =>
    simp only [ranges.covers, Bool.and_eq_true, decide_eq_true_eq] at h
    simp only [ranges.combine, List.map_cons, List.sum_cons] at *
    rw [ih h.2, meaning g f (some r.lo) (show r.lo ≤ r.hi by omega)]
    rfl

theorem sound (ok : accepts g term fs before after = true)
    (f : Nat → Word) (h : ranges.covers n rs = true) :
    WellFounded (scalars.Step (scalars.graph fs)) ∧
    before = program g term false ∧ after = program g term true ∧
    (rs.map fun r => fold g f (some r.lo) r.hi 0).sum = fold g f none n 0 := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  have closure := scalars.certified ok.1.1.1.1
  refine ⟨closure.2.1, ok.1.1.2.2.1, ok.1.1.2.2.2.1, ?_⟩
  rw [pieces g f h, ranges.reduction f h, meaning g f none (Nat.zero_le n)]
  rfl

-- A second input can carry a user-supplied initial value, in either
-- argument position. Only the index contributes to a slice.
def seededProgram (g : Guard) (swap : Bool) (captures : Nat) (split : Bool) : Fn :=
  let extra := [9, 10].take captures
  let args := fun a b : Nat => if swap then [b] ++ extra ++ [a] else [a,b] ++ extra
  let stop := End.branch 3 1 [] 2 []
  let stay := End.branch 3 2 [] 1 []
  let test : Op × End := match g with
    | .eq => (.other 4 [0,2], stop)
    | .lt => (.other 0 [0,2], stop)
    | .gt => (.other 0 [2,0], stay)
  let limit : Nat × Op := (2,.lit (if g = .lt then 1 else 0))
  let head : Block := ⟨0,args 0 1,[limit,(3,test.1)],test.2⟩
  let value := if captures == 2 then 11 else 6
  let step : List (Nat × Op) :=
    [(4,.lit 1),(5,.other 8 [0,4]),(6,.other 12 [0, if captures == 0 then 0 else 9])] ++
    (if captures == 2 then [(11,.add 6 10)] else []) ++
    [(7, if swap then .add value 1 else .add 1 value)]
  let exit : Block := ⟨1,[],[],.ret 1⟩
  if split then sliced g (max (value + 1) (9 + extra.length)) 3 1 5 7 (limit :: step) extra
  else
    [head,exit,⟨2,[],step ++ [(8,.call (args 5 7))],.ret 8⟩]

def seeded (g : Guard) (swap : Bool) (captures : Nat) (fs : List scalars.Fact) (before after : Fn) : Bool :=
  scalars.accepts fs && (fs.any fun f => f.body == before) &&
  decide (before = seededProgram g swap captures false ∧ after = seededProgram g swap captures true ∧
    captures ≤ 2 ∧
    (defined before).Nodup ∧ (defined after).Nodup) && arities before && arities after

theorem seeded_sound (ok : seeded g swap captures fs before after = true)
    (f : Nat → Word) (seed : Word) (h : ranges.covers n rs = true) :
    WellFounded (scalars.Step (scalars.graph fs)) ∧
    before = seededProgram g swap captures false ∧ after = seededProgram g swap captures true ∧
    seed + (rs.map fun r => fold g f (some r.lo) r.hi 0).sum = fold g f none n seed := by
  simp only [seeded, Bool.and_eq_true, decide_eq_true_eq] at ok
  have closure := scalars.certified ok.1.1.1.1
  refine ⟨closure.2.1, ok.1.1.2.1, ok.1.1.2.2.1, ?_⟩
  rw [pieces g f h, ranges.reduction f h, meaning g f none (Nat.zero_le n)]
  change seed + ranges.loop f 0 n 0 = ranges.loop f 0 n seed
  rw [ranges.subtotal f (Nat.zero_le n), ranges.subtotal f (Nat.zero_le n)]
  simp [ranges.total]

end reductions
