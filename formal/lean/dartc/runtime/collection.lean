import Std

namespace collection

-- The arena starts on a page boundary. Fold the start into the table
-- address once. The owner itself need only be word aligned.
def markCell (base table owner : Nat) := table + (owner - base) / 16

theorem rebase (base table owner : Nat) (page : base % 16 = 0)
    (inside : base ≤ owner) (above : base ≤ table) :
    table - base / 16 + owner / 16 = markCell base table owner := by
  unfold markCell
  omega

-- The collector supplies the first mark address, independently of the
-- address calculation in the barrier. A repeated write must test it again.
def barrier (base table owner : Nat) (reads : List Nat) : Bool :=
  decide (base % 16 = 0 ∧ base ≤ owner ∧ base ≤ table ∧
    reads = List.replicate 2 (markCell base table owner))

theorem barrier_sound {base table owner reads}
    (ok : barrier base table owner reads = true) :
    reads = [table - base / 16 + owner / 16, markCell base table owner] := by
  obtain ⟨page, inside, above, rfl⟩ := of_decide_eq_true ok
  rw [rebase base table owner page inside above]
  rfl

-- All n reference fields belong to the caller across this call. The first
-- is required by its scope, the rest by their explicit post-call uses.
-- Live locations and both banks on the left are obtained from the code.
-- The right banks and the sequence of reads come from the map and walker.
structure FramePlan where
  n : Nat
  inputs : List Nat
  live : List Nat
  inner : List Nat
  innerMap : List Nat
  outer : List Nat
  outerMap : List Nat

def coversFrame (p : FramePlan) (reads : List Nat) : Bool :=
  decide (p.inputs = (List.range p.n).map (fun i => 8 * (i + 1)) ∧
    p.live.length = p.n + 1 ∧ p.live.Nodup ∧ p.live.Perm reads ∧
    p.inner = p.innerMap ∧ p.outer = p.outerMap)

theorem coversFrame_sound {p : FramePlan} {reads : List Nat}
    (ok : coversFrame p reads = true) :
    (∀ i, i < p.n → p.inputs[i]? = some (8 * (i + 1)) ∧
      ∃ slot, p.live[i]? = some slot ∧ slot ∈ reads) ∧
    reads.Nodup ∧ (∀ slot, slot ∈ p.live ↔ slot ∈ reads) ∧
    (∀ i : Nat, p.inner[i]? = p.innerMap[i]?) ∧
    (∀ i : Nat, p.outer[i]? = p.outerMap[i]?) := by
  simp only [coversFrame, decide_eq_true_eq] at ok
  rcases ok with ⟨inputs, size, unique, perm, inner, outer⟩
  refine ⟨?_, perm.nodup_iff.mp unique, fun _ => perm.mem_iff,
    fun _ => by rw [inner], fun _ => by rw [outer]⟩
  intro i h
  have inside : i < p.live.length := by omega
  exact ⟨by simp [inputs, h],
    p.live[i], List.getElem?_eq_getElem inside, perm.mem_iff.mp (List.getElem_mem inside)⟩

-- The result is observed at the reads of the collector. The input graph
-- and the locations the caller keeps live are fixed before tracing.
abbrev Edge := Nat × Nat

inductive Reachable (roots : List Nat) (edges : List Edge) : Nat → Prop where
  | root (h : x ∈ roots) : Reachable roots edges x
  | field (parent : Reachable roots edges x) (h : (x,y) ∈ edges) :
    Reachable roots edges y

structure Observation where
  read : List Nat
  visited : List Nat
  before : List (List Nat)
  after : List (List Nat)

def Kept (out : Observation) (x : Nat) : Prop :=
  x < out.before.length ∧ out.after[x]? = out.before[x]?

instance (out : Observation) (x : Nat) : Decidable (Kept out x) :=
  inferInstanceAs (Decidable (_ ∧ _))

-- Root names are distinct. Reading a slot twice cannot compensate for a
-- live slot omitted from the map. Edges can point back into a cycle.
def accepts (roots : List Nat) (edges : List Edge) (out : Observation) : Bool :=
  decide (out.read.length = roots.length) &&
  roots.all (fun r => decide (r ∈ out.read)) &&
  out.read.all (fun r => decide (r ∈ out.visited)) &&
  edges.all (fun e => decide (e.1 ∈ out.visited → e.2 ∈ out.visited)) &&
  out.visited.all (fun r => decide (Kept out r))

theorem accepts_sound {roots : List Nat} {edges : List Edge} {out : Observation}
    (ok : accepts roots edges out = true) :
    (∀ x ∈ roots, x ∈ out.read) ∧
    ∀ x, Reachable roots edges x → x ∈ out.visited ∧ Kept out x := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at ok
  rcases ok with ⟨⟨⟨⟨_, read⟩, seen⟩, closed⟩, kept⟩
  refine ⟨read, ?_⟩
  intro x hx
  have visited : x ∈ out.visited := by
    induction hx with
    | root h => exact seen _ (read _ h)
    | field _ h ih => exact closed _ h ih
  exact ⟨visited, kept _ visited⟩

-- Half-open byte ranges. A successful refill can give any part of its
-- interval to the caller, so check the limit as well as the actual grant.
abbrev Span := Nat × Nat

def reusable (capacity : Nat) (live : List Span) (free : Span) : Bool :=
  decide (free.1 < free.2 ∧ free.2 ≤ capacity) &&
    live.all (fun r => decide (free.2 ≤ r.1 ∨ r.2 ≤ free.1))

theorem reusable_sound {capacity : Nat} {live : List Span} {free : Span}
    (ok : reusable capacity live free = true) :
    free.1 < free.2 ∧ ∀ b, free.1 ≤ b → b < free.2 →
      b < capacity ∧ ∀ r ∈ live, ¬ (r.1 ≤ b ∧ b < r.2) := by
  simp only [reusable, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at ok
  refine ⟨ok.1.1, ?_⟩
  intro b lo hi
  refine ⟨Nat.lt_of_lt_of_le hi ok.1.2, ?_⟩
  intro r hr
  have := ok.2 r hr
  omega

end collection
