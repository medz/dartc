import dartc.optimize.scans

namespace strides
open mir bounds

-- A single-entry chain of jumps. The positions of the literals and
-- write along it do not matter, but their order and inputs do.
structure Loop where
  header : Nat
  body : List Nat
  fill : Nat
  last : Nat
  index : Nat
  array : Nat
  step : Nat
  literal : Option Word
  bit : Word
  value : Nat
  store : Nat
  next : Nat
  result : Nat

def moved (l : Loop) : Defs :=
  match l.literal with
  | none => []
  | some n => [(l.step,.lit n)]

def stores (l : Loop) : Defs :=
  [(l.value, .lit l.bit), (l.store,.other 40 [l.array,l.index,l.value])] ++
  moved l ++ [(l.next,.add l.index l.step)]

def walk (f : Fn) (l : Loop) (prev : Nat) : List Nat → End → Option Defs
  | [], e => if e = .jump l.header [l.next] then some [] else none
  | x :: xs, .jump b [] => do
    guard (x == b && scan.sole f prev b)
    let blk ← find f b
    guard blk.params.isEmpty
    let ds ← walk f l b xs blk.term
    return blk.defs ++ ds
  | _, _ => none

inductive Path (f : Fn) (l : Loop) : Nat → List Nat → End → Defs → Prop
  | done : Path f l p [] (.jump l.header [l.next]) []
  | via : scan.sole f p b = true → find f b = some blk → blk.params = [] →
      Path f l b xs blk.term ds → Path f l p (b::xs) (.jump b []) (blk.defs ++ ds)

theorem walked (ok : walk f l prev xs e = some ds) : Path f l prev xs e ds := by
  induction xs generalizing e prev ds with
  | nil =>
    simp only [walk] at ok
    split at ok
    · rename_i eq; subst e
      cases ok
      exact .done
    contradiction
  | cons x xs ih =>
    cases e with
    | jump b args =>
      cases args with
      | nil =>
        simp only [walk, guard, Option.bind_eq_bind, Option.pure_def, Option.bind_eq_some_iff,
          Bool.and_eq_true, beq_iff_eq, List.isEmpty_iff] at ok
        split at ok
        · rename_i h
          obtain ⟨rfl,single⟩ := h
          simp at ok
          obtain ⟨blk,defn,empty,v,tail,rfl⟩ := ok
          exact .via single defn empty (ih tail)
        simp at ok
      | cons => contradiction
    | _ => contradiction

def confined (f : Fn) (l : Loop) (cmp : Nat) (args : List Nat) :=
  let localIds := l.index :: cmp :: (stores l).map Prod.fst
  let outside := fun x => !localIds.contains x
  args.all outside && f.all fun b => b.id == l.header || l.body.contains b.id ||
    (b.term.inputs.all outside && b.defs.all fun d => d.2.inputs.all outside)

def positive (tab : Table) (l : Loop) :=
  let facts := entry tab l.header
  decide ((l.index,Test.lo) ∈ facts) &&
  match l.literal with
  | some n => decide (0 ≤ n.toInt ∧ n.toInt < 2^62)
  | none => decide ((l.step,Test.lo) ∈ facts ∧ (l.step,Test.hi) ∈ facts)

def filled (l : Loop) (exit : Nat) (args : List Nat) : Block :=
  let op := Op.other (if l.bit = 0 then 53 else 54) [l.array,l.index,l.last,l.step]
  ⟨l.fill, [], moved l ++ [(l.result,op)], .jump exit args⟩

def header (l : Loop) (cmp exit : Nat) (args : List Nat) (body : Nat) : Block :=
  ⟨l.header,[l.index],[(cmp,.other 0 [l.last,l.index])],.branch cmp exit args body []⟩

def site (s : Size) (tab : Table) (f target : Fn) (l : Loop) : Bool :=
  s.last == some l.last && positive tab l && scan.flags f l.array &&
  decide ((l.array,Op.other 32 [s.len]) ∈ f.flatMap Block.defs ∧
          (l.bit = 0 ∨ l.bit = 1) ∧ l.fill ∉ f.map Block.id ∧ l.result ∉ defined f) &&
  match (find f l.header).map Block.term with
  | some (.branch c exit args body []) =>
    decide (find f l.header = some (header l c exit args body) ∧
            walk f l l.header l.body (.jump body []) = some (stores l) ∧
            find target l.header = some (header l c exit args l.fill) ∧
            find target l.fill = some (filled l exit args)) && confined f l c args
  | _ => false

def check (s : Size) (tab : Table) (f target : Fn) (loops : List Loop) : Bool :=
  bounds.check s tab f f && shape target && !loops.isEmpty &&
  f.head?.map Block.id == target.head?.map Block.id &&
  target.all (fun b => decide (find f b.id = some b) ||
    loops.any fun l => b.id == l.header || b.id == l.fill) &&
  loops.all (site s tab f target)

def amount (l : Loop) (ρ : Env) := l.literal.getD (ρ l.step)

theorem checked (ok : check s tab f t ls = true) (mem : l ∈ ls)
    (facts : TrueOf n ρ (entry tab l.header)) :
    0 ≤ (ρ l.index).toInt ∧ 0 ≤ (amount l ρ).toInt ∧ (amount l ρ).toInt < 2^62 ∧
    s.last = some l.last ∧ scan.flags f l.array = true ∧ (l.bit = 0 ∨ l.bit = 1) ∧
    ∃ c e args b, find f l.header = some (header l c e args b) ∧
      Path f l l.header l.body (.jump b []) (stores l) ∧
      find t l.header = some (header l c e args l.fill) ∧
      find t l.fill = some (filled l e args) ∧ confined f l c args = true := by
  have h := List.all_eq_true.mp (Bool.and_eq_true_iff.mp ok).2 _ mem
  simp only [site,positive,Bool.and_eq_true,decide_eq_true_eq,beq_iff_eq] at h
  obtain ⟨⟨⟨⟨last,lo,step⟩,bits⟩,_,bit,_⟩,edges⟩ := h
  have bound : 0 ≤ (amount l ρ).toInt ∧ (amount l ρ).toInt < 2^62 := by
    unfold amount
    split at step
    · rename_i w eq
      rw [eq]; exact of_decide_eq_true step
    · rename_i eq
      rw [eq]
      have step := of_decide_eq_true step
      exact ⟨facts _ .lo step.1, facts _ .hi step.2⟩
  refine ⟨facts _ .lo lo, bound.1, bound.2, last, bits, bit, ?_⟩
  split at edges
  · simp only [Bool.and_eq_true,decide_eq_true_eq] at edges
    obtain ⟨⟨old,path,new,fill⟩,alone⟩ := edges
    exact ⟨_,_,_,_,old,walked path,new,fill,alone⟩
  contradiction


-- The checked step and the allocation bound leave one bit for the sum.
-- A zero stride keeps writing the same bit whenever the source loop does.
theorem progress (i d n : Word) (hi : 0 ≤ i.toInt) (hd : 0 ≤ d.toInt)
    (step : d.toInt < 2^62) (bound : n.toInt < 2^62) (enters : i.toInt ≤ n.toInt) :
    (i+d).toInt = i.toInt + d.toInt ∧
    ((d.toInt = 0 ∧ (i+d).toInt = i.toInt) ∨
      (0 < d.toInt ∧ n.toInt - (i+d).toInt < n.toInt - i.toInt)) := by
  rw [BitVec.toInt_add_of_not_saddOverflow (by simp [BitVec.saddOverflow]; omega)]
  omega

def correct (old new : List Word) (start d : Nat) (bit : Word) : Bool :=
  decide (d > 0 ∧ new.length = old.length ∧ (bit = 0 ∨ bit = 1)) &&
  (List.range old.length).all fun j =>
    decide (bytes.get new j = if start ≤ j ∧ (j-start) % d = 0 then bit else bytes.get old j)

def positions (size start d : Nat) :=
  ((List.range size).filter fun i => decide (start ≤ i ∧ (i-start) % d = 0)).map
    fun i => (i,1)

def trace (old new : List Word) (start d : Nat) (bit : Word)
    (reads writes : List (Nat × Nat)) : Bool :=
  correct old new start d bit && decide (reads = [] ∧ writes = positions old.length start d)

theorem verified (ok : trace old new start d bit reads writes = true) :
    (∀ j < old.length, bytes.get new j =
      if start ≤ j ∧ (j-start) % d = 0 then bit else bytes.get old j) ∧
    reads = [] ∧ writes = positions old.length start d := by
  simp only [trace,correct,Bool.and_eq_true,List.all_eq_true,List.mem_range,decide_eq_true_eq] at ok
  exact ⟨ok.1.2,ok.2⟩

end strides
