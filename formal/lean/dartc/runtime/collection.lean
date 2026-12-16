import Std

namespace collection

-- Every reference entering a trace names a new object or a survivor
-- of the preceding full trace. A remembered owner keeps its color.
def header (tag color armed : Nat) := tag + (256 * color + armed) * 2^32

theorem header_fields (tag color armed : Nat)
    (small : tag < 2^32) (live : color ≤ 2) (kind : armed ≤ 1) :
    header tag color armed < 2^64 ∧ header tag color armed % 2^32 = tag ∧
    header tag color armed / 2^32 % 256 = armed ∧
    header tag color armed / 2^40 % 256 = color := by
  unfold header
  omega

-- Fresh allocation overwrites the whole header. Alternating the two
-- nonzero colors therefore leaves no incoming object marked in a new pass.
theorem flip (prior incoming : Nat) (valid : prior = 1 ∨ prior = 2)
    (formed : incoming = 0 ∨ incoming = prior) :
    (3 - prior = 1 ∨ 3 - prior = 2) ∧ incoming ≠ 3 - prior ∧
    (incoming = prior ↔ incoming ≠ 0) := by omega

-- Reference writes between traces, starting with a fresh or marked
-- header. Only the first store into a marked owner can publish work.
def pushesFor (owner : Nat) : Nat → Nat → List Nat
  | _, 0 => []
  | flag, n+1 => (if flag = 0 then [] else [owner]) ++ pushesFor owner 0 n

theorem once (owner flag n : Nat) :
    pushesFor owner flag n = if flag = 0 ∨ n = 0 then [] else [owner] := by
  induction n generalizing flag with
  | zero => simp [pushesFor]
  | succ n ih => simp [pushesFor, ih]

-- Once the first store has run, any number of stores through the
-- same receiver before collection leave the work stack unchanged.
theorem coalesce (owner flag n : Nat) :
    pushesFor owner flag (n+1) = pushesFor owner flag 1 := by simp [once]

-- A young object cannot enter the work stack until marking sets its
-- flag. Only a queued old owner can have a clear flag on that stack.
def barrier (a b owner color : Nat) (paired : Bool)
    (fields writes reads flags colors pushes : List Nat) : Bool :=
  let unit := if paired then [owner+24,owner+8] else [owner+8]
  decide (a + 8 ≤ b ∧ (owner = a ∨ owner = b) ∧ writes = [a+4,b+4] ∧
    fields = unit ++ unit ++ unit ∧
    reads = [owner+4,owner+4] ∧ flags = [0,1,0,0,1] ∧
    (color = 1 ∨ color = 2) ∧ colors = [0,color,color,color,color] ∧
    pushes = pushesFor owner 0 1 ++ pushesFor owner 1 2)

theorem barrier_sound
    (h : barrier a b owner c pair fields writes reads flags colors pushes = true) :
    owner + 4 ∈ writes ∧ reads = [owner+4,owner+4] ∧
    flags = [0,1,0,0,1] ∧ pushes = [owner] ∧
    colors.tail = List.replicate 4 c ∧ c ≠ 0 := by
  obtain ⟨_, same, rfl, _, rfl, rfl, pos, rfl, rfl⟩ := of_decide_eq_true h
  have nz : c ≠ 0 := by omega
  rcases same with rfl|rfl <;> simp [nz, once, List.replicate]

-- For a sequence of word operations with no deferred comparisons or
-- rematerialized literals, a result can disappear only when nothing
-- reads it and the operation has no effect or lifetime obligation.
def needed (defs reads effects kept : List Nat) : Bool :=
  decide (kept = defs.filter fun d => decide (d ∈ reads ∨ d ∈ effects))

theorem needed_sound {defs reads effects kept : List Nat}
    (h : needed defs reads effects kept = true) :
    kept.Sublist defs ∧
    (∀ i ∈ defs, i ∈ kept ↔ i ∈ reads ∨ i ∈ effects) ∧
    ∀ (before after : Nat → BitVec 64),
      (∀ i, i ∉ defs ∨ i ∈ kept → before i = after i) →
      reads.map before = reads.map after := by
  unfold needed at h
  have eq := of_decide_eq_true h
  refine ⟨by rw [eq]; exact List.filter_sublist, ?_, ?_⟩
  · intro i hi
    simp [eq, hi]
  · intro before after same
    apply List.map_congr_left
    intro i read
    apply same
    by_cases defined : i ∈ defs
    · exact Or.inr (by simp [eq, defined, read])
    · exact Or.inl defined

-- A receiver or a field supplied as a managed argument must be loaded
-- from the source field. If it stays live it survives root selection.
def referenceCall (field actual : Nat) (read : Bool) (offset : Nat)
    (callee mir lir : Bool) (arg : Nat) (tracked : List Nat) : Bool :=
  decide (field = actual ∧ read = true ∧ offset = 8 * (actual + 1) ∧
    callee = true ∧ mir = true ∧ lir = true ∧ arg ∈ tracked)

theorem referenceCall_sound {field actual offset arg : Nat}
    {read callee mir lir : Bool} {tracked : List Nat}
    (h : referenceCall field actual read offset callee mir lir arg tracked = true)
    (live : List Nat) (used : arg ∈ live) :
    offset = 8 * (field + 1) ∧ callee = mir ∧ mir = lir ∧ lir = true ∧
    arg ∈ live.filter (fun v => decide (v ∈ tracked)) := by
  unfold referenceCall at h
  obtain ⟨rfl, _, rfl, rfl, rfl, rfl, member⟩ := of_decide_eq_true h
  simp [used, member]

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
  slots : List Nat

-- The middle frame lies between two frame records, 4096 bytes apart.
-- Only locations there are spills. The other references live in the
-- callee's saves or in the synthetic outer caller.
def spillDistances (live : List Nat) : List Nat :=
  (live.filter (fun addr => 4096 < addr && addr < 8192)).map (8192 - ·)

def coversFrame (p : FramePlan) (reads : List Nat) : Bool :=
  decide (p.inputs = (List.range p.n).map (fun i => 8 * (i + 1)) ∧
    p.live.length = p.n + 1 ∧ p.live.Nodup ∧ p.live.Perm reads ∧
    p.inner = p.innerMap ∧ p.outer = p.outerMap ∧
    p.slots.Pairwise (· < ·) ∧ p.slots.Perm (spillDistances p.live))

theorem coversFrame_sound {p : FramePlan} {reads : List Nat}
    (ok : coversFrame p reads = true) :
    (∀ i, i < p.n → p.inputs[i]? = some (8 * (i + 1)) ∧
      ∃ slot, p.live[i]? = some slot ∧ slot ∈ reads) ∧
    reads.Nodup ∧ (∀ slot, slot ∈ p.live ↔ slot ∈ reads) ∧
    (∀ i : Nat, p.inner[i]? = p.innerMap[i]?) ∧
    (∀ i : Nat, p.outer[i]? = p.outerMap[i]?) ∧
    p.slots.Pairwise (· < ·) ∧
    (∀ d, d ∈ p.slots ↔ d ∈ spillDistances p.live) := by
  simp only [coversFrame, decide_eq_true_eq] at ok
  rcases ok with ⟨inputs, size, unique, perm, inner, outer, ordered, spills⟩
  refine ⟨?_, perm.nodup_iff.mp unique, fun _ => perm.mem_iff,
    fun _ => by rw [inner], fun _ => by rw [outer], ordered, fun _ => spills.mem_iff⟩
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
  color : Nat

def recolor (color : Nat) : List Nat → List Nat
  | [] => []
  | w :: payload => header (w % 2^32) color 1 :: payload

theorem payload_preserved (valid : color = 1 ∨ color = 2) :
    (recolor color (w :: payload)).tail = payload ∧
    (recolor color (w :: payload)).head! % 2^32 = w % 2^32 := by
  have h := header_fields (w % 2^32) color 1 (by omega) (by omega) (by decide)
  exact ⟨rfl, h.2.1⟩

def Kept (out : Observation) (x : Nat) : Prop :=
  x < out.before.length ∧ (out.color = 1 ∨ out.color = 2) ∧
    out.after[x]? = out.before[x]?.map (recolor out.color)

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

-- Roots include all published frames and non-stack owners. A full
-- collection with no roots can reissue the entire grant, even in the
-- presence of cycles. A region cannot restore the preceding cursor.
def reissue (roots : List Nat) (base limit prior cursor stop grant : Nat) : Bool :=
  decide (roots = [] ∧ base < limit ∧ cursor = base ∧
    stop = limit ∧ grant = (prior + 1) % 2^64)

theorem reissue_sound {roots base limit prior cursor stop grant}
    (ok : reissue roots base limit prior cursor stop grant = true)
    (edges : List Edge) :
    (∀ x, ¬Reachable roots edges x) ∧
    (∀ b, cursor ≤ b ∧ b < stop ↔ base ≤ b ∧ b < limit) ∧
    grant ≠ prior := by
  obtain ⟨rfl, lt, rfl, rfl, rfl⟩ := of_decide_eq_true ok
  refine ⟨?_, fun _ => Iff.rfl, by omega⟩
  intro x hx
  induction hx with
  | root h => simp at h
  | field _ _ ih => exact ih

-- An allocation that cannot retain a prior object can also consume a
-- prefix while renewing. All addresses below are relative to the mapping.
structure Issued where
  result : Nat
  header : Nat
  start : Nat
  cursor : Nat
  limit : Nat
  epoch : Nat
  probes : List (Nat × Bool)
  accesses : List Nat
  maps : List Nat

-- The distance is the unsigned result of subtracting the base.
-- Dividing by eight leaves a nonnegative signed quotient even for
-- addresses below the base, whose distance wraps around.
def inside (limit distance : Nat) : Bool :=
  decide (distance % 8 = 0 ∧ distance / 8 < limit / 8)

theorem inside_sound (aligned : limit % 8 = 0) (word : distance < 2^64) :
    distance / 8 < 2^63 ∧
    (inside limit distance = true ↔ distance % 8 = 0 ∧ distance < limit) := by
  simp only [inside, decide_eq_true_eq]
  omega

def issued (tag size prior last : Nat) (s : Issued) : Bool :=
  decide (0 < size ∧ size ≤ 2^33 ∧ last ≤ 2^33 ∧
    s.maps = (if last = 0 then [2^33] else []) ∧
    (∀ stop ∈ s.accesses, stop ≤ 40) ∧
    s.result = 0 ∧ s.header = tag ∧ s.start = 0 ∧
    s.cursor = size ∧ s.epoch = (prior + 1) % 2^64 ∧
    s.limit = max (max last 65536) size ∧ s.limit % 8 = 0 ∧
    ∀ p ∈ s.probes, p.1 < 2^64 ∧ p.2 = inside s.limit p.1)

theorem issued_sound {tag size prior last s}
    (ok : issued tag size prior last s = true) :
    s.cursor = s.result + size ∧ s.result = s.start ∧ s.epoch ≠ prior ∧
    last ≤ s.limit ∧ s.cursor ≤ s.limit ∧ s.limit ≤ 2^33 ∧
    (∀ i, i < max (max last 65536) size ↔ (s.result ≤ i ∧ i < s.cursor) ∨
                        (s.cursor ≤ i ∧ i < s.limit)) ∧
    (∀ stop ∈ s.accesses, stop ≤ 40) ∧
    (∀ p ∈ s.probes, p.2 = true ↔ p.1 % 8 = 0 ∧ p.1 < s.limit) := by
  obtain ⟨_, cap, priorBound, _, bounded, origin, _, _, next, epoch, hi, align, seen⟩ :=
    of_decide_eq_true ok
  refine ⟨by omega, by omega, by omega, by omega, by omega, by omega, ?_, bounded, ?_⟩
  · intro i; omega
  · intro p member
    obtain ⟨word, test⟩ := seen p member
    rw [test]
    exact (inside_sound align word).2

def rejected (requests failed : List Nat) (mapFailed : Bool) : Bool :=
  decide (failed = requests.filter (fun n => 2^33 < n) ∧ mapFailed = true)

theorem rejection_sound {requests failed mapFailed}
    (h : rejected requests failed mapFailed = true) :
    ∀ n ∈ requests, n ∈ failed ↔ 2^33 < n := by
  obtain ⟨rfl, _⟩ := of_decide_eq_true h
  intro n m
  simp [m]

end collection
