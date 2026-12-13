import dartc.runtime.ranges

/- Translation validation for counted sums. The index is the only input of
   the term. Interpret each pure term as an arbitrary function of that index. -/
namespace reductions
open mir

inductive Guard where
  | lt | gt | eq
  deriving DecidableEq

def comparison (g : Guard) (split : Bool) : Op × End :=
  let stay := End.branch 2 2 [12] 1 [12]
  let stop := End.branch 2 1 [12] 2 [12]
  match g, split with
  | .eq, _ => (.other 4 [0, if split then 18 else 1], stop)
  | .lt, false => (.other 0 [0, 1], stop)
  | .gt, false => (.other 0 [1, 0], stay)
  | _, true => (.other 0 [18, 0], stay)

def program (g : Guard) (term : Op) (split : Bool) : Fn :=
  let (test, branch) := comparison g split
  [⟨4, if split then [10,18] else [10], [(11,.lit 0)], .jump 0 [10,11]⟩,
   ⟨0,[0,12],[(1,.lit (if g = .lt then 1 else 0)),(2,test)],branch⟩,
   ⟨1,[13],[(3,.lit 0)],.jump 3 [3,13]⟩,
   ⟨2,[14],[(4,term),(5,.lit 1),(6,.other 8 [0,5]),(15,.add 14 4)],.jump 0 [6,15]⟩,
   ⟨3,[9,16],[(17,.add 16 9)],.ret 17⟩]

def accepts (g : Guard) (term : Op) (before after : Fn) : Bool :=
  decide (term ∈ [Op.add 0 0, .other 12 [0,0], .other 8 [0,0]] ∧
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

theorem sound (ok : accepts g term before after = true)
    (f : Nat → Word) (h : ranges.covers n rs = true) :
    before = program g term false ∧ after = program g term true ∧
    (rs.map fun r => fold g f (some r.lo) r.hi 0).sum = fold g f none n 0 := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq] at ok
  refine ⟨ok.1.1.2.1, ok.1.1.2.2.1, ?_⟩
  rw [pieces g f h, ranges.reduction f h, meaning g f none (Nat.zero_le n)]
  rfl

end reductions
