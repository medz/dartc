/-
Checks and facts about functions that both loop rewrites use.
-/
import dartc.optimize.mir

namespace mir

/-- The value a transfer returns, directly or through a block that only returns its
parameter. -/
def returned (f : Fn) : End → Option Nat
  | .ret v => some v
  | .jump b [v] =>
    match find f b with
    | some ⟨_, [p], [], .ret q⟩ => if p = q then some v else none
    | _ => none
  | _ => none

def noCalls (ds : List (Nat × Op)) : Bool := ds.all (·.2.isCall == false)

/-- The values the function defines, as parameters or by operations. The verifier
requires each once. -/
def defined (f : Fn) : List Nat := f.flatMap fun blk => blk.params ++ blk.defs.map (·.1)

-- The table preserves order as well as contents. A lookup returns exactly
-- the definition associated with that ID, including across numbering gaps.
def indexMatches (source table : List (Nat × Nat)) : Bool :=
  decide (table = source ∧ (source.map Prod.fst).Nodup)

theorem indexMatches_sound {source table : List (Nat × Nat)}
    (ok : indexMatches source table = true) (k x : Nat) :
    table.lookup k = some x ↔ (k, x) ∈ source := by
  unfold indexMatches at ok
  obtain ⟨rfl, distinct⟩ := of_decide_eq_true ok
  clear ok
  induction table with
  | nil => simp
  | cons p rest ih =>
    obtain ⟨a, y⟩ := p
    simp only [List.map_cons, List.nodup_cons] at distinct
    by_cases eq : k = a
    · subst k
      have absent : (a, x) ∉ rest :=
        fun h => distinct.1 (List.mem_map.mpr ⟨_, h, rfl⟩)
      simp [List.lookup, absent, eq_comm]
    · simp [List.lookup, eq, beq_eq_false_iff_ne.mpr eq, ih distinct.2]

-- Check the observed result without assuming a particular numbering order.
def exactLimit (ids : List Nat) (n : Nat) : Bool :=
  ids.all (· < n) && (n == 0 || ids.contains (n - 1))

theorem exactLimit_sound (ok : exactLimit ids n = true) (cap : Nat) :
    n ≤ cap ↔ ∀ i ∈ ids, i < cap := by
  simp [exactLimit] at ok
  constructor
  · exact fun le i hi => Nat.lt_of_lt_of_le (ok.1 i hi) le
  · intro upper
    rcases ok.2 with rfl | last
    · omega
    · have := upper _ last
      omega

def limits (f : Fn) (block value : Nat) : Bool :=
  exactLimit (f.map Block.id) block && exactLimit (defined f) value

theorem limits_sound (ok : limits f b v = true) (cap : Nat) :
    (b ≤ cap ↔ ∀ i ∈ f.map Block.id, i < cap) ∧
    (v ≤ cap ↔ ∀ i ∈ defined f, i < cap) := by
  simp only [limits, Bool.and_eq_true] at ok
  exact ⟨exactLimit_sound ok.1 cap, exactLimit_sound ok.2 cap⟩

/-- Every value the function names is below `limit`. -/
def bounded (limit : Nat) (f : Fn) : Bool :=
  f.all fun blk =>
    blk.params.all (· < limit) && blk.defs.all (fun d => d.1 < limit && d.2.inputs.all (· < limit)) &&
      blk.term.inputs.all (· < limit)

def fits (f : Fn) (b : Nat) (args : List Nat) : Bool :=
  match find f b with
  | some t => args.length == t.params.length
  | none => true

/-- Every transfer passes an argument for each parameter. -/
def arities (f : Fn) : Bool :=
  f.all fun blk =>
    match blk.term with
    | .ret _ => true
    | .jump b args => fits f b args
    | .branch _ y ya n na => fits f y ya && fits f n na

theorem frameless_mem (h : frameless f = true) (m : blk ∈ f) (md : d ∈ blk.defs) :
    d.2.isFrame = false := by
  simp only [frameless, List.all_eq_true, beq_iff_eq] at h; exact h blk m _ md

theorem noCalls_mem (h : noCalls ds = true) (m : d ∈ ds) : d.2.isCall = false := by
  simp only [noCalls, List.all_eq_true, beq_iff_eq] at h; exact h d m

theorem find_zip {f rest : Fn} (hl : rest.length = f.length)
    (ids : ∀ p ∈ f.zip rest, p.2.id = p.1.id) (h : find f b = some blk) :
    ∃ blk', find rest b = some blk' ∧ (blk, blk') ∈ f.zip rest := by
  induction f generalizing rest with
  | nil => simp [find] at h
  | cons x xs ih =>
    cases rest with
    | nil => simp at hl
    | cons y ys =>
      have hy : y.id = x.id := ids (x, y) (by simp)
      simp only [find, List.find?_cons] at h ⊢
      by_cases e : x.id = b
      · simp only [e, beq_self_eq_true] at h
        cases h
        exact ⟨y, by simp [hy, e], by simp⟩
      · have hb : (x.id == b) = false := by simp [e]
        have hb' : (y.id == b) = false := by simp [hy, e]
        rw [hb] at h
        obtain ⟨blk', h1, h2⟩ := ih (by simpa using hl)
          (fun p hp => ids p (by simp [hp])) h
        exact ⟨blk', by rw [hb']; exact h1, by simp [h2]⟩

theorem find_id (h : find f b = some blk) : blk.id = b ∧ blk ∈ f := by
  have := List.find?_some h
  exact ⟨by simpa using this, List.mem_of_find?_eq_some h⟩

/-- What a transfer that `returned` names returns. -/
theorem returned_run (h : returned f t = some w) (run : Run f step ρ [] t s r s') :
    r = ρ w ∧ s' = s := by
  unfold returned at h
  split at h
  · cases h; cases run; exact ⟨rfl, rfl⟩
  · rename_i b v
    split at h
    · rename_i id p q found
      split at h
      · rename_i pq
        cases h; subst pq
        cases run with
        | jump found' rest =>
          rw [found] at found'; cases found'
          cases rest
          simp [mir.bind, upd_same]
      · simp at h
    · simp at h
  · simp at h

theorem bounded_block (hb : bounded limit f = true) (m : blk ∈ f) :
    (∀ x ∈ blk.params, x < limit) ∧ (∀ d ∈ blk.defs, d.1 < limit ∧ ∀ i ∈ d.2.inputs, i < limit) ∧
      ∀ i ∈ blk.term.inputs, i < limit := by
  simp only [bounded, List.all_eq_true, Bool.and_eq_true, decide_eq_true_eq] at hb
  obtain ⟨⟨p, d⟩, t⟩ := hb blk m
  exact ⟨p, fun e me => ⟨(d e me).1, (d e me).2⟩, t⟩

theorem fits_of (ha : arities f = true) (m : blk ∈ f) :
    match blk.term with
    | .ret _ => True
    | .jump b args => ∀ t, find f b = some t → args.length = t.params.length
    | .branch _ y ya n na => (∀ t, find f y = some t → ya.length = t.params.length) ∧
        ∀ t, find f n = some t → na.length = t.params.length := by
  simp only [arities, List.all_eq_true] at ha
  have := ha blk m
  split <;> rename_i heq <;> simp only [heq, fits, Bool.and_eq_true] at this ⊢
  · intro t ht; simpa [ht] using this
  · exact ⟨fun t ht => by simpa [ht] using this.1, fun t ht => by simpa [ht] using this.2⟩

theorem find_head (h : f.head? = some first) : find f first.id = some first := by
  cases f with
  | nil => simp at h
  | cons x xs => simp at h; subst h; simp [find]

/-- Binding parameters at or above `limit` leaves the values below it as they were. -/
theorem agree_bind_above {xs : List Nat} {vs : List Word} (ρ : Env) (above : ∀ x ∈ xs, limit ≤ x) :
    Agree limit ρ (bind ρ xs vs) := fun x hx =>
  (bind_absent ρ fun m => Nat.lt_irrefl _ (Nat.lt_of_lt_of_le hx (above x m))).symm

end mir
