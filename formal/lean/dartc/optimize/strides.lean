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


-- A single induction variable can index two bases even if adding the
-- stride to a machine address wraps. Only the tested pair is accessed.
theorem pair (p d n : Word) (hp : 0 ≤ p.toInt) (hd : 0 ≤ d.toInt)
    (sd : d.toInt < 2^62) (hn : -1 ≤ n.toInt) (sn : n.toInt < 2^62) :
    ((n-d).toInt < p.toInt ↔ n.toInt < p.toInt+d.toInt) ∧
    (p.toInt ≤ (n-d).toInt →
      p.toInt ≤ n.toInt ∧ (p+d).toInt = p.toInt+d.toInt ∧
      (p+d).toInt ≤ n.toInt ∧ (p+(d+d)).toInt = p.toInt+2*d.toInt ∧
      (∀ base : Word, base+d+p = base+(p+d))) ∧
    ((n-d).toInt < p.toInt → p.toInt ≤ n.toInt → n.toInt < (p+d).toInt) := by
  rw [BitVec.toInt_sub_of_not_ssubOverflow (by simp [BitVec.ssubOverflow]; omega)]
  have sum (h : p.toInt ≤ n.toInt) : (p+d).toInt = p.toInt+d.toInt :=
    BitVec.toInt_add_of_not_saddOverflow (by simp [BitVec.saddOverflow]; omega)
  refine ⟨by omega, ?_, ?_⟩
  · intro h
    have bound : p.toInt ≤ n.toInt := by omega
    refine ⟨bound, sum bound, by rw [sum bound]; omega, ?_,
      by intro base; rw [BitVec.add_assoc, BitVec.add_comm d p]⟩
    rw [← BitVec.add_assoc, BitVec.toInt_add_of_not_saddOverflow]
    · rw [sum bound]; omega
    · simp [BitVec.saddOverflow, sum bound]; omega
  · intro h bound; rw [sum bound]; omega

-- At zero neither program has a terminating step. At a positive
-- stride each store decreases the remaining length or leaves the list.
theorem progress (p d n : Nat) (h : p < n) :
    (d = 0 ∧ p+d = p) ∨ n-(p+d) < n-p := by omega

def width (d : Nat) := ((16 + d - 1) / d) * d

theorem cover (d : Nat) (s : 1 ≤ d) (small : d ≤ 4) :
    16 ≤ width d ∧ width d ≤ 18 ∧ width d % d = 0 ∧
    ∀ k < width d, k % d = 0 → k < 16 := by
  have : d = 1 ∨ d = 2 ∨ d = 3 ∨ d = 4 := by omega
  rcases this with rfl|rfl|rfl|rfl <;> simp [width] <;> omega

theorem following {d j : Nat} (s : 1 ≤ d) (small : d ≤ 4) :
    (width d + j) % d = j % d := by
  rw [Nat.add_mod, (cover d s small).2.2.1, Nat.zero_add, Nat.mod_mod]

def combine (bit : Bool) (w mask : Word) := if bit then w ||| mask else w &&& mask

def maskOk (d off : Nat) (one : Bool) (m : Word) : Bool :=
  (List.range 8).all fun k =>
    let flag : Word := if (off+k) % d = 0 then 1 else 0
    decide (bytes.lane m (BitVec.ofNat 64 k) = if one then flag else ~~~flag &&& 255)

theorem column (ok : maskOk d off bit mask = true) (w : Word)
    (bits : bytes.binary w) (k : Nat) (hk : k < 8) :
    let j := BitVec.ofNat 64 k
    bytes.lane (combine bit w mask) j =
      if (off+k) % d = 0 then (if bit then 1 else 0) else bytes.lane w j := by
  have h := of_decide_eq_true (List.all_eq_true.mp ok k (List.mem_range.mpr hk))
  have small : BitVec.ofNat 64 k < (8 : Word) := by
    change k % 2^64 < 8
    omega
  have f := bytes.flags _ _ bits small
  generalize BitVec.ofNat 64 k = j at h f ⊢
  unfold bytes.lane at *
  unfold combine
  cases bit <;> by_cases eq : (off+k) % d = 0 <;> simp only [eq, ↓reduceIte, Bool.false_eq_true] at h ⊢ <;> bv_decide

def masks (bit : Bool) (d : Nat) (lo hi : Word) (step : Nat) : Bool :=
  decide (1 ≤ d ∧ d ≤ 4 ∧ step = width d) && maskOk d 0 bit lo && maskOk d 8 bit hi

def correct (old new : List Word) (start d : Nat) (bit : Word) : Bool :=
  decide (d > 0 ∧ new.length = old.length ∧ (bit = 0 ∨ bit = 1)) &&
  (List.range old.length).all fun j =>
    decide (bytes.get new j = if start ≤ j ∧ (j-start) % d = 0 then bit else bytes.get old j)

def trace (old new : List Word) (start d : Nat) (bit : Word)
    (reads writes : List (Nat × Nat)) : Bool :=
  correct old new start d bit &&
  (reads ++ writes).all (fun l => decide (l.1+l.2 ≤ old.length)) &&
  (List.range (old.length-start)).all fun j =>
    decide (j%d ≠ 0) || writes.any fun w => decide (w.1 ≤ start+j ∧ start+j < w.1+w.2)

theorem verified (ok : trace old new start d bit reads writes = true) :
    (∀ j < old.length, bytes.get new j =
      if start ≤ j ∧ (j-start) % d = 0 then bit else bytes.get old j) ∧
    (∀ w ∈ reads ++ writes, w.1+w.2 ≤ old.length) ∧
    ∀ j < old.length-start, j % d = 0 →
      ∃ w ∈ writes, w.1 ≤ start+j ∧ start+j < w.1+w.2 := by
  simp only [trace,correct,Bool.and_eq_true,List.all_eq_true,List.any_eq_true,
    List.mem_range,decide_eq_true_eq,Bool.or_eq_true] at ok
  exact ⟨ok.1.1.2,ok.1.2,fun j h z => (ok.2 j h).resolve_left (fun nz => nz z)⟩

end strides
