import dartc.optimize.blocks

namespace initial
open mir

-- Project allocation calls to their two operands. An indirect call,
-- re-entry, other collection or direct use of heap state is a hazard.
def requests (b : Block) : List (List Nat) :=
  b.defs.filterMap fun d => match d.2 with
    | .call args => some args
    | _ => none

def targets : End → List Nat
  | .ret _ => []
  | .jump b _ => [b]
  | .branch _ y _ n _ => [y, n]

def quiet (f : Fn) : Bool :=
  f.all fun b => requests b == [] && b.defs.all (! ·.2.isFrame)

def accepts (entry : Block) (rest : Fn) (others : List Fn) (bytes : Nat) : Bool :=
  16 ≤ bytes && bytes ≤ 2^33 &&
  entry.defs.all (! ·.2.isFrame) && quiet rest && others.all quiet &&
  (entry :: rest).all (fun b => decide (entry.id ∉ targets b.term)) &&
  match requests entry with
  | [[_, size]] =>
    (entry.defs.takeWhile (! ·.2.isCall)).any fun d => match d.2 with
      | .lit n => d.1 == size && n.toNat == bytes
      | _ => false
  | _ => false

def eligible (body : Fn) (others : List Fn) (bytes : Nat) : Bool :=
  match body with
  | [] => false
  | head :: rest => accepts head rest others bytes

-- Any finite prefix, including prefixes of nonterminating loops.
inductive Walk (f : Fn) : Nat → List (List Nat) → Prop where
  | stop : Walk f pc []
  | last (h : b ∈ f) : Walk f b.id (requests b)
  | step (h : b ∈ f) (next : n ∈ targets b.term) (tail : Walk f n xs) :
    Walk f b.id (requests b ++ xs)

theorem quiet_path (safe : quiet f = true) (path : Walk f pc xs) : xs = [] := by
  simp only [quiet, List.all_eq_true, Bool.and_eq_true, beq_iff_eq] at safe
  induction path with
  | stop => rfl
  | last h => exact (safe _ h).1
  | step h _ _ ih => rw [(safe _ h).1, ih]; rfl

theorem one (ok : accepts entry rest others bytes = true) :
    16 ≤ bytes ∧ bytes ≤ 2^33 ∧
    (∀ f ∈ others, ∀ pc xs, Walk f pc xs → xs = []) ∧
    (∀ pc xs, Walk (entry :: rest) pc xs →
      xs.length ≤ 1 ∧ (pc ≠ entry.id → xs = [])) := by
  simp only [accepts, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    Bool.not_eq_true'] at ok
  obtain ⟨⟨⟨⟨⟨⟨lo, hi⟩, _⟩, safe⟩, callees⟩, edges⟩, size⟩ := ok
  refine ⟨lo, hi, fun f hf _ _ => quiet_path (callees f hf), ?_⟩
  have single : (requests entry).length = 1 := by
    split at size
    · rename_i _ _ h; rw [h]; rfl
    · contradiction
  simp only [quiet, List.all_eq_true, Bool.and_eq_true, beq_iff_eq] at safe
  have localStep (b : Block) (h : b ∈ entry :: rest) :
      (requests b).length ≤ 1 ∧ (b.id ≠ entry.id → requests b = []) := by
    rcases List.mem_cons.mp h with rfl | h
    · exact ⟨by omega, fun ne => absurd rfl ne⟩
    · simp [(safe _ h).1]
  intro pc xs path
  induction path with
  | stop => simp
  | last h => exact localStep _ h
  | step h next _ ih =>
    have ne := ne_of_mem_of_not_mem next (edges _ h)
    rw [ih.2 ne, List.append_nil]
    exact localStep _ h

-- No reachable block can hide a re-entry or another collection effect.
theorem closed (ok : accepts entry rest others bytes = true) :
    frameless (entry :: rest) = true ∧
    ∀ f ∈ others, frameless f = true := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true] at ok
  obtain ⟨⟨⟨⟨⟨_, front⟩, tail⟩, other⟩, _⟩, _⟩ := ok
  have safe (f : Fn) (h : quiet f = true) : frameless f = true := by
    simp only [quiet, List.all_eq_true, Bool.and_eq_true, Bool.not_eq_true'] at h
    simp only [frameless, List.all_eq_true, beq_iff_eq]
    exact fun b hb => (h b hb).2
  refine ⟨?_, fun f hf => safe f (other f hf)⟩
  rw [frameless, List.all_cons, Bool.and_eq_true]
  refine ⟨?_, safe rest tail⟩
  simpa only [List.all_eq_true, Bool.not_eq_true', beq_iff_eq] using front

-- System call results and all memory writes from the emitted allocator.
-- On MAP_FAILED there must be no access through the returned address.
structure Trace where
  maps : List (List Int)
  writes : List (Int × Nat × Int)
  aborts : Nat
  result : Option Int
  deriving DecidableEq

def checks (linux : Bool) (bytes : Nat) (tag base : Int) (t : Trace) : Bool :=
  t.maps == [[0, Int.ofNat bytes, 3, if linux then 34 else 4098, -1, 0]] &&
  if base == -1 then t.writes == [] && t.aborts == 1 && t.result == none
  else t.writes == [(base,8,tag)] && t.aborts == 0 && t.result == some base

theorem mapped (ok : accepts entry rest others bytes = true)
    (run : checks linux bytes tag base t = true) (h : base ≠ -1) :
    t.result = some base ∧ t.writes = [(base,8,tag)] ∧
    ∀ w ∈ t.writes, base ≤ w.1 ∧ w.1 + w.2.1 ≤ base + bytes := by
  have lo := (one ok).1
  simp [checks, h] at run
  obtain ⟨_, ⟨writes, _⟩, result⟩ := run
  refine ⟨result, writes, ?_⟩
  rw [writes]
  simp; omega

theorem failed (run : checks linux bytes tag (-1) t = true) :
    t.writes = [] ∧ t.aborts = 1 ∧ t.result = none := by
  simp [checks] at run
  exact ⟨run.2.1.1, run.2.1.2, run.2.2⟩

end initial
