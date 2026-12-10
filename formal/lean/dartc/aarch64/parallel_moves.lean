/-
`sequenceMoves` in pub/dartc_aarch64/lib/src/moves.dart orders a parallel assignment.
`accepted_trace` proves that `accepts` admits only sequences that perform it, and
`dart run tool/formal.dart` makes Lean check `accepts` on what `sequenceMoves` writes.
-/
import Std

namespace parallel_moves

abbrev Word := BitVec 64
abbrev Loc := Nat
abbrev Store := Loc → Word
def scratch : Loc := 16

inductive Src where
  | loc (at_ : Loc)
  | lit (bits : Word)
  deriving DecidableEq, Repr, Inhabited

structure Move where
  dst : Loc
  src : Src
  deriving DecidableEq, Repr, Inhabited

def Src.read (mem : Store) : Src → Word
  | .loc l => mem l
  | .lit w => w

def put (mem : Loc → α) (l : Loc) (v : α) (k : Loc) := if k = l then v else mem k
def emit (mem : Store) (a : Move) := put mem a.dst (a.src.read mem)
def redirect (l : Loc) (a : Move) : Move :=
  {a with src := if a.src = .loc l then .loc scratch else a.src}

abbrev sources (p : List Move) := p.map Move.src
abbrev dests (p : List Move) := p.map Move.dst
def Ready (p : List Move) (a : Move) := Src.loc a.dst ∉ sources p
def Valid (p : List Move) := (dests p).Nodup ∧ scratch ∉ dests p

/-- The emitter defers literal writes. This preserves both readiness and scratch liveness. -/
theorem reads_with_deferred_literals (p literals : List Move) (l : Loc)
    (onlyLiterals : ∀ a ∈ literals, ∃ w, a.src = .lit w) :
    Src.loc l ∈ sources (p ++ literals) ↔ Src.loc l ∈ sources p := by
  simp only [sources, List.map_append, List.mem_append]
  apply or_iff_left _
  intro read
  obtain ⟨a, ha, hs⟩ := List.mem_map.mp read
  obtain ⟨w, hw⟩ := onlyLiterals a ha
  rw [hw] at hs
  cases hs

private theorem removed_sublist (b t : List α) (a : α) :
    (b ++ t).Sublist (b ++ a :: t) :=
  (List.Sublist.refl b).append (List.Sublist.cons a (List.Sublist.refl t))

/-- Discard a self-copy, place a ready move, or save a source in a free scratch register. -/
inductive Step : List Move → Store → List Move → Store → Prop where
  | identity (before after : List Move) (l : Loc) (m : Store) :
      Step (before ++ ⟨l, .loc l⟩ :: after) m (before ++ after) m
  | place (before after : List Move) (a : Move) (m : Store)
      (ready : Ready (before ++ a :: after) a) :
      Step (before ++ a :: after) m (before ++ after) (emit m a)
  | save (p : List Move) (m : Store) (l : Loc)
      (used : Src.loc l ∈ sources p) (free : Src.loc scratch ∉ sources p) :
      Step p m (p.map (redirect l)) (put m scratch (m l))

/-- A stalled plan with distinct destinations has exactly their locations as sources. -/
theorem sources_when_stalled (valid : Valid p) (stalled : ∀ a ∈ p, ¬Ready p a)
    (used : s ∈ sources p) : ∃ l ∈ dests p, s = .loc l := by
  let ds := (dests p).map Src.loc
  have sub : ds ⊆ sources p := by
    intro v hv
    obtain ⟨l, hl, rfl⟩ := List.mem_map.mp hv
    obtain ⟨a, ha, rfl⟩ := List.mem_map.mp hl
    exact Classical.not_not.mp (stalled a ha)
  have nd : ds.Nodup := valid.1.map Src.loc (fun _ _ h e => h (Src.loc.inj e))
  apply Classical.byContradiction
  intro h
  have absent : s ∉ ds := by
    intro present
    obtain ⟨l, hl, eq⟩ := List.mem_map.mp present
    exact h ⟨l, hl, eq.symm⟩
  have larger := (List.nodup_cons.mpr ⟨absent, nd⟩).length_le_of_subset
    (l₂ := sources p) (by intro k hk; rcases List.mem_cons.mp hk with rfl | hk
                          · exact used
                          · exact sub hk)
  simp [ds] at larger
  omega

def rank (p : List Move) := 2 * p.length + if Src.loc scratch ∈ sources p then 0 else 1

theorem decreases (step : Step p m q n) : rank q < rank p := by
  cases step with
  | identity b t l _ =>
    simp only [rank, List.length_append, List.length_cons]
    split <;> split <;> omega
  | place b t a _ _ =>
    simp only [rank, List.length_append, List.length_cons]
    split <;> split <;> omega
  | save p _ l used free =>
    obtain ⟨a, ha, hs⟩ := List.mem_map.mp used
    have live : Src.loc scratch ∈ sources (p.map (redirect l)) :=
      List.mem_map.mpr ⟨redirect l a, List.mem_map.mpr ⟨a, ha, rfl⟩, by simp [redirect, hs]⟩
    simp only [rank, ite_eq_left live, ite_eq_right free, List.length_map]
    omega

theorem progress (valid : Valid p) (nonempty : p ≠ []) (m : Store) :
    ∃ q n, Step p m q n := by
  by_cases h : ∃ a ∈ p, Ready p a
  · obtain ⟨a, ha, ready⟩ := h
    obtain ⟨before, after, rfl⟩ := List.append_of_mem ha
    exact ⟨_, _, .place before after a m ready⟩
  · have stalled : ∀ a ∈ p, ¬ Ready p a := by grind
    obtain ⟨a, ha⟩ := List.exists_mem_of_ne_nil _ nonempty
    have used : a.src ∈ sources p := List.mem_map.mpr ⟨a, ha, rfl⟩
    obtain ⟨l, _, hs⟩ := sources_when_stalled valid stalled used
    have free : Src.loc scratch ∉ sources p := by
      intro live
      obtain ⟨k, hk, he⟩ := sources_when_stalled valid stalled live
      exact valid.2 (Src.loc.inj he ▸ hk)
    exact ⟨_, _, .save p m l (hs ▸ used) free⟩

theorem valid_after (valid : Valid p) (step : Step p m q n) : Valid q := by
  cases step with
  | identity b t l _ =>
    have sub := removed_sublist b t (⟨l, .loc l⟩ : Move)
    exact ⟨valid.1.sublist (sub.map Move.dst), fun h => valid.2 ((sub.map Move.dst).subset h)⟩
  | place b t a _ _ =>
    have sub := removed_sublist b t a
    exact ⟨valid.1.sublist (sub.map Move.dst), fun h => valid.2 ((sub.map Move.dst).subset h)⟩
  | save p _ l _ _ => simpa [Valid, List.map_map, Function.comp_def, redirect] using valid

/-- At a destination, pending sources still mean the intended value. Once settled,
    that value is already in memory. This also covers locations outside the plan. -/
def Obligation (p : List Move) (m : Store) (k : Loc) (v : Word) :=
  (∀ a ∈ p, a.dst = k → a.src.read m = v) ∧ (k ∉ dests p → m k = v)

private theorem read_put {s : Src} {m : Store} (h : s ≠ .loc l) : s.read (put m l v) = s.read m := by
  cases s <;> simp_all [Src.read, put]

theorem preserve (step : Step p m q n) (visible : k ≠ scratch)
    (h : Obligation p m k v) : Obligation q n k v := by
  cases step with
  | identity b t l m =>
    constructor
    · intro a ha eq
      apply h.1 a _ eq
      exact (removed_sublist b t _).subset ha
    · intro absent
      by_cases eq : l = k
      · have here : (⟨l, .loc l⟩ : Move) ∈ b ++ ⟨l, .loc l⟩ :: t := by simp
        simpa [Src.read, eq] using h.1 _ here eq
      · exact h.2 (by simpa [Ne.symm eq] using absent)
  | place b t a m ready =>
    have here : a ∈ b ++ a :: t := by simp
    constructor
    · intro x hx hd
      have old := (removed_sublist b t a).subset hx
      have noRead : x.src ≠ .loc a.dst := fun eq => ready (List.mem_map.mpr ⟨x, old, eq⟩)
      exact (read_put noRead).trans (h.1 x old hd)
    · intro absent
      by_cases isDst : k = a.dst
      · simpa [emit, put, isDst] using h.1 a here isDst.symm
      · have oldAbsent : k ∉ dests (b ++ a :: t) := by simpa [isDst] using absent
        simpa [emit, put, isDst] using h.2 oldAbsent
  | save p m l _ free =>
    constructor
    · intro x hx hd
      obtain ⟨a, ha, rfl⟩ := List.mem_map.mp hx
      have original := h.1 a ha hd
      by_cases hs : a.src = .loc l
      · simpa [redirect, hs, Src.read, put] using original
      · have noRead : a.src ≠ .loc scratch := fun eq => free (List.mem_map.mpr ⟨a, ha, eq⟩)
        simpa [redirect, hs, read_put noRead] using original
    · intro absent
      apply (show put m scratch (m l) k = m k by simp [put, visible]).trans
      apply h.2
      simpa [List.map_map, Function.comp_def, redirect] using absent

inductive Run : List Move → Store → Store → Prop where
  | done (m : Store) : Run [] m m
  | next : Step p m q n → Run q n out → Run p m out

theorem terminates (p : List Move) (m : Store) (valid : Valid p) : ∃ out, Run p m out := by
  by_cases empty : p = []
  · subst p; exact ⟨m, .done m⟩
  · obtain ⟨q, n, step⟩ := progress valid empty m
    obtain ⟨out, rest⟩ := terminates q n (valid_after valid step)
    exact ⟨out, .next step rest⟩
termination_by rank p
decreasing_by exact decreases step

theorem result (run : Run p m out) (visible : k ≠ scratch) (h : Obligation p m k v) :
    out k = v := by
  induction run with
  | done => exact h.2 (by simp)
  | next step _ ih => exact ih (preserve step visible h)

private theorem unique_dst {p : List Move} (nd : (dests p).Nodup)
    (ha : a ∈ p) (hb : b ∈ p) (eq : a.dst = b.dst) : a = b := by
  induction p with
  | nil => simp at ha
  | cons f t ih =>
    have ⟨fresh, rest⟩ := List.nodup_cons.mp nd
    rcases List.mem_cons.mp ha with rfl | hAt <;> rcases List.mem_cons.mp hb with rfl | hBt
    · rfl
    · exact False.elim (fresh (List.mem_map.mpr ⟨b, hBt, eq.symm⟩))
    · exact False.elim (fresh (List.mem_map.mpr ⟨a, hAt, eq⟩))
    · exact ih rest hAt hBt

theorem original_sources (valid : Valid p) (run : Run p m out) (ha : a ∈ p) :
    out a.dst = a.src.read m := by
  have member : a.dst ∈ dests p := List.mem_map.mpr ⟨a, ha, rfl⟩
  apply result run (fun e => valid.2 (e ▸ member))
  exact ⟨fun b hb eq => (unique_dst valid.1 hb ha eq) ▸ rfl, fun h => False.elim (h member)⟩

theorem untouched (run : Run p m out) (visible : k ≠ scratch) (absent : k ∉ dests p) :
    out k = m k := result run visible
      ⟨fun a ha eq => False.elim (absent (List.mem_map.mpr ⟨a, ha, eq⟩)), fun _ => rfl⟩

/-- Independent translation validation. Initial symbols stand for arbitrary words. -/
def Src.symbol (env : Loc → Src) : Src → Src
  | .loc l => env l
  | .lit w => .lit w

def symbolic (env : Loc → Src) (a : Move) := put env a.dst (a.src.symbol env)
def symbols (trace : List Move) := trace.foldl symbolic Src.loc
def publicLoc (l : Loc) := l ≠ scratch ∧ l ≠ 17
instance (l : Loc) : Decidable (publicLoc l) := inferInstanceAs (Decidable (_ ∧ _))

def accepts (p trace : List Move) : Bool :=
  decide (dests p).Nodup &&
  p.all (fun a => decide (publicLoc a.dst) && (match a.src with
    | .loc l => decide (publicLoc l) | .lit _ => true) && decide (symbols trace a.dst = a.src)) &&
  (dests trace).all (fun k => decide (¬publicLoc k ∨ k ∈ dests p ∨ symbols trace k = .loc k))

private theorem simulation (trace : List Move) (env : Loc → Src) (m : Store) :
    ∀ k, ((trace.foldl symbolic env) k).read m =
      trace.foldl emit (fun l => (env l).read m) k := by
  induction trace generalizing env with
  | nil => intro k; rfl
  | cons a t ih =>
    have update : (fun l => (symbolic env a l).read m) =
        emit (fun l => (env l).read m) a := by
      funext l
      by_cases e : l = a.dst
      · cases hs : a.src <;> simp [symbolic, put, emit, e, hs, Src.symbol, Src.read]
      · simp [symbolic, put, emit, e]
    simpa only [List.foldl_cons, update] using ih (symbolic env a)

private theorem no_write (trace : List Move) (m : Store) (k : Loc) (h : k ∉ dests trace) :
    trace.foldl emit m k = m k := by
  induction trace generalizing m with
  | nil => rfl
  | cons a t ih =>
    simp only [dests, List.map_cons, List.mem_cons, not_or] at h
    exact (ih (emit m a) h.2).trans (by simp [emit, put, h.1])

/-- Every accepted machine trace realizes the parallel assignment on all public locations. -/
theorem accepted_trace (ok : accepts p trace = true) (m : Store) :
    (∀ a ∈ p, trace.foldl emit m a.dst = a.src.read m) ∧
    (∀ k, publicLoc k → k ∉ dests p → trace.foldl emit m k = m k) := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at ok
  have sim (k : Loc) : (symbols trace k).read m = trace.foldl emit m k := simulation trace Src.loc m k
  constructor
  · intro a ha
    rw [← sim, (ok.1.2 a ha).2]
  · intro k visible absent
    by_cases written : k ∈ dests trace
    · have eq := (ok.2 k written).resolve_left (not_not_intro visible)
      rw [← sim, eq.resolve_left absent]; rfl
    · exact no_write trace m k written

end parallel_moves
