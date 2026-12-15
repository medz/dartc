import dartc.optimize.chains
import dartc.optimize.regions

namespace reuse
open mir

-- Exposing a unary builder or sharing it with another caller must keep
-- its ordinary arity. Check every external call in the lowered program.
def privateTo (exposed : Bool) (users : List Nat) : Prop :=
  exposed = false ∧ users ≠ [] ∧ ∀ u ∈ users, users.head? = some u

instance (e : Bool) (us : List Nat) : Decidable (privateTo e us) := by
  unfold privateTo
  infer_instance

def destination (exposed : Bool) (users : List Nat)
    (params : Nat) (calls : List (Nat × Nat)) : Bool :=
  let n := if privateTo exposed users then 2 else 1
  decide (params = n ∧ calls = users.map fun u => (u, n))

theorem oneOwner (h : destination e us n cs = true) :
    (n = 2 ↔ privateTo e us) ∧ cs = us.map fun u => (u, n) := by
  unfold destination at h
  split at h
  · simp only [decide_eq_true_eq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨iff_of_true rfl ‹privateTo e us›, rfl⟩
  · simp only [decide_eq_true_eq] at h
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨iff_of_false (by decide) ‹¬ privateTo e us›, rfl⟩

structure Site where
  start : Nat
  stop : Nat
  target : Nat
  result : Nat
  arg : Nat
  count : Nat
  plan : chains.Plan

def bytes (s : Site) := s.count * chains.width s.plan

-- A region ends after the last use of everything made by this call.
-- The constructor and the consumer must both retain nothing.
def localUse (r : List Nat) (b : regions.Block) (cap : Nat) (s : Site) : Bool :=
  regions.regionOk r [b] b s.start s.stop &&
  decide (b.defs[s.start]? = some (s.result, .call s.target [s.arg] true) ∧
    bytes s ≤ cap ∧ s.plan.link < s.plan.fields.length)

-- Keep value numbers so replacing an actual argument or changing the
-- destination on just one call changes the result of the check.
inductive Event where
  | grant (result tag size : Nat)
  | build (result target arg count : Nat) (base : Option Nat)
  | invalid
  deriving DecidableEq

def literal (ds : List (Nat × Op)) (x : Nat) : Option Nat :=
  match ds.lookup x with
  | some (.lit v) => some v.toNat
  | _ => none

def events (d : List (Nat × Op)) : List Event :=
  d.filterMap fun (v,op) => match op with
    | .call [t,n,p] =>
      match literal d n with
      | some k => some (.build v t n k (if literal d p == some 0 then none else some p))
      | none => some .invalid
    | .other 0 [tag,size] =>
      match literal d tag, literal d size with
      | some t, some s => some (.grant v t s)
      | _, _ => some .invalid
    | .lit _ | .other 1 _ => none
    | _ => some .invalid

def expected (base cap : Nat) (slot : Option Nat) : List Site → List Event
  | [] => []
  | s :: ss =>
    let call := fun p => Event.build s.result s.target s.arg s.count p
    if slot.isNone && s.count != 0 then
      .grant base s.plan.tag cap :: call (some base) :: expected base cap (some base) ss
    else call slot :: expected base cap slot ss

def accepts (p : regions.Program) (w : List (Nat × List Nat)) (r : List Nat)
    (owner : Nat) (b : regions.Block) (sites : List Site)
    (out : Fn) (base cap : Nat) : Bool :=
  regions.storesOk p w && regions.retainsOk w r &&
  decide (regions.assoc p owner = some [b] ∧
    sites.Pairwise (fun x y => x.stop < y.start)) &&
  sites.all (localUse r b cap) &&
  match out with
  | [o] => decide ((defined out).Nodup ∧ o.term = b.term ∧
      events o.defs = expected base cap none sites)
  | _ => false

-- The first positive request owns the single mapping. No subsequent
-- request needs additional space, even if the object widths differ.
def grants (es : List Event) := es.filterMap fun e => match e with
  | .grant _ _ n => some n
  | _ => none

theorem issued (xs : List Site) (base cap : Nat) :
    grants (expected base cap (some base) xs) = [] ∧
    (grants (expected base cap none xs) = [] ∨
      grants (expected base cap none xs) = [cap]) := by
  induction xs with
  | nil => simp [expected, grants]
  | cons x xs ih =>
    constructor
    · simpa [expected,grants] using ih.1
    · by_cases h : x.count = 0
      · simpa [expected, grants, h] using ih.2
      · right
        simpa [expected,grants,h] using ih.1

theorem safe (ok : accepts p w r owner b ss out base cap = true) :
    regions.storesOk p w = true ∧ regions.retainsOk w r = true ∧
    ss.Pairwise (fun x y => x.stop < y.start) ∧
    (∀ s ∈ ss, regions.regionOk r [b] b s.start s.stop = true ∧ bytes s ≤ cap) ∧
    ∃ o, out = [o] ∧ events o.defs = expected base cap none ss := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at ok
  obtain ⟨⟨⟨⟨stores,retains⟩,_,order⟩,uses⟩,shape⟩ := ok
  refine ⟨stores, retains, order, ?_, ?_⟩
  · intro s h
    have use := uses s h
    simp only [localUse, Bool.and_eq_true, decide_eq_true_eq] at use
    exact ⟨use.1, use.2.2.1⟩
  · match out with
    | [q] => exact ⟨q, rfl, (of_decide_eq_true shape).2.2⟩
    | [] | _ :: _ :: _ => contradiction

-- Large images travel in pieces. Concatenating all of them gives the
-- same sequence as checking every index at once, without gaps or overlap.
def pieces {α : Type} [DecidableEq α] (f : Nat → α) (start : Nat) :
    List (List α) → Bool
  | [] => true
  | xs :: rest => decide (xs = (List.range' start xs.length).map f) &&
    pieces f (start + xs.length) rest

theorem flatten {α : Type} [DecidableEq α] (f : Nat → α)
    {xs : List (List α)} (h : pieces f start xs = true) :
    xs.flatten = (List.range' start (xs.map List.length).sum).map f := by
  induction xs generalizing start with
  | nil => simp
  | cons x xs ih =>
    rw [pieces, Bool.and_eq_true, decide_eq_true_eq] at h
    rw [List.flatten_cons, ih h.2, List.map_cons, List.sum_cons,
      ←List.range'_append_1, List.map_append]
    exact congrArg (· ++ _) h.1

theorem inOrder (p : chains.Plan) (base n : Nat) :
    ((List.range n).map (chains.row p base)).reverse = chains.recursive p base n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    simp [List.range_succ, chains.recursive, ih]

-- Executing a builder on previously written storage must return the
-- recursive head, overwrite each word and stay within the supplied extent.
def builds (src opt : Fn) (s : Site) (base : Nat) (returned : Nat)
    (stores : List (List Nat)) (rows : List (List (List Nat))) : Bool :=
  match chains.readStep src with
  | some (b,x,o,tag,cells) =>
    decide (tag = s.plan.tag ∧ cells = chains.terms s.plan ∧
      opt = chains.target b x o s.plan ∧
      returned = chains.head s.plan base s.count ∧
      (stores.map List.length).sum = s.count * (s.plan.fields.length + 1) ∧
      (rows.map List.length).sum = s.count) &&
    pieces (fun i => base + i*8) 0 stores && pieces (chains.row s.plan base) 0 rows
  | none => false

theorem initialized (fits : bytes s ≤ cap) (ok : builds src opt s base result stores rows = true) :
    result = chains.head s.plan base s.count ∧
    rows.flatten.reverse = chains.recursive s.plan base s.count ∧
    ∀ a ∈ stores.flatten, base ≤ a ∧ a + 8 ≤ base + cap := by
  unfold builds at ok
  split at ok
  · simp only [Bool.and_eq_true, decide_eq_true_eq] at ok
    obtain ⟨⟨⟨_, _, _, ret, sw, sr⟩,writes⟩,image⟩ := ok
    rw [flatten _ writes, sw, flatten _ image, sr, ←List.range_eq_range',
      ←List.range_eq_range', inOrder]
    refine ⟨ret,rfl,?_⟩
    intro a ha
    obtain ⟨i,hi,rfl⟩ := List.mem_map.mp ha
    rw [List.mem_range] at hi
    unfold bytes chains.width at fits
    rw [Nat.add_comm 1, ←Nat.mul_assoc] at fits
    omega
  · contradiction

end reuse
