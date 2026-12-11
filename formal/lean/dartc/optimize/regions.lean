/-
`storedParameters` in pub/dartc_lowering/lib/src/regions.dart finds the functions that store
references only into objects they make and into parameters it names; those that name none
retain nothing they make. `regions` there finds stretches of calls to them after which
nothing made since the stretch began is used, and lowering moves the cursor back over what
was made. `stores_kept` proves that a function `storesOk` admits gives no object that existed
when it was called a reference it did not hold, other than the arguments it names.
`region_garbage` proves that at the end of a stretch `regionOk` admits, the objects that
existed at its start name only each other, and only values the stretch made, which nothing
reads after it, name anything made since. Everything made during the stretch is garbage.
`dart run tool/formal.dart` makes Lean decide both checkers on what `storedParameters` and
`regions` find.
-/
import dartc.optimize.mir

namespace regions

/-- A value names an object by its address or is a scalar, as MIR's types say. -/
inductive Val where
  | ref (address : Nat)
  | num (bits : mir.Word)
  deriving DecidableEq

abbrev Env := Nat → Val
abbrev Fields := Nat → Val
abbrev Heap := Nat → Option Fields

def upd (ρ : Env) (x : Nat) (v : Val) : Env := fun y => if y = x then v else ρ y

def bind (ρ : Env) : List Nat → List Val → Env
  | x :: xs, v :: vs => bind (upd ρ x v) xs vs
  | _, _ => ρ

def put (h : Heap) (a : Nat) (fs : Fields) : Heap := fun b => if b = a then some fs else h b

inductive Op where
  /-- An object made on the heap or in the frame. -/
  | new
  | write (receiver field value : Nat) (reference : Bool)
  | read (receiver field : Nat)
  /-- Arithmetic, comparisons and literals, which make scalars. -/
  | scalar (args : List Nat)
  | call (target : Nat) (args : List Nat) (reference : Bool)
  /-- An operation that stores no reference into an object, such as a read of a library
  variable or a write of a cell, which holds scalars. -/
  | other (args : List Nat)
  /-- A call through a closure, a call of a function without a body or a write of a
  library variable, which may do anything. -/
  | escape (args : List Nat)
  deriving DecidableEq

def Op.inputs : Op → List Nat
  | .new => []
  | .write o _ v _ => [o, v]
  | .read o _ => [o]
  | .scalar args | .call _ args _ | .other args | .escape args => args

structure Block where
  id : Nat
  params : List Nat
  defs : List (Nat × Op)
  term : mir.End
  deriving DecidableEq

/-- A function's blocks, the first its entry. -/
abbrev Fn := List Block

/-- Functions by number. -/
abbrev Program := List (Nat × Fn)

def assoc (l : List (Nat × α)) (t : Nat) : Option α := (l.find? (·.1 == t)).map (·.2)

def find (f : Fn) (b : Nat) : Option Block := f.find? (·.id == b)

/-- What an operation other than a call does from an environment and a heap. A write that
MIR does not type as a reference stores a scalar. -/
inductive Step : Op → Env → Heap → Val → Heap → Prop
  | new (free : h a = none) : Step .new ρ h (.ref a) (put h a fun _ => .num 0)
  | write (at_ : ρ o = .ref a) (found : h a = some fs) (typed : r = false → ∃ w, ρ v = .num w) :
      Step (.write o i v r) ρ h (.num 0) (put h a fun j => if j = i then ρ v else fs j)
  | read (at_ : ρ o = .ref a) (found : h a = some fs) : Step (.read o i) ρ h (fs i) h
  | scalar : Step (.scalar args) ρ h (.num w) h
  | other : Step (.other args) ρ h v h
  | escape : Step (.escape args) ρ h v h'

/-- Running definitions and then a transfer of `f` returns a value and a heap. A call runs
the callee's entry from its arguments; one that MIR does not type as returning a reference
returns a scalar. -/
inductive Run (P : Program) : Fn → Env → List (Nat × Op) → mir.End → Heap → Val → Heap → Prop
  | ret : Run P f ρ [] (.ret v) h (ρ v) h
  | jump (found : find f b = some blk)
      (rest : Run P f (bind ρ blk.params (args.map ρ)) blk.defs blk.term h r h') :
      Run P f ρ [] (.jump b args) h r h'
  | yes (holds : ρ c ≠ .num 0) (found : find f y = some blk)
      (rest : Run P f (bind ρ blk.params (ya.map ρ)) blk.defs blk.term h r h') :
      Run P f ρ [] (.branch c y ya n na) h r h'
  | no (fails : ρ c = .num 0) (found : find f n = some blk)
      (rest : Run P f (bind ρ blk.params (na.map ρ)) blk.defs blk.term h r h') :
      Run P f ρ [] (.branch c y ya n na) h r h'
  | op (does : Step o ρ h v h₁) (rest : Run P f (upd ρ x v) ds t h₁ r h') :
      Run P f ρ ((x, o) :: ds) t h r h'
  | call (callee : assoc P g = some fg) (entry : fg.head? = some blk)
      (body : Run P fg (bind (fun _ => .num 0) blk.params (args.map ρ)) blk.defs blk.term h v h₁)
      (typed : k = false → ∃ w, v = .num w) (rest : Run P f (upd ρ x v) ds t h₁ r h') :
      Run P f ρ ((x, .call g args k) :: ds) t h r h'

/-- Definitions run without their block's transfer. -/
inductive Steps (P : Program) : Env → List (Nat × Op) → Heap → Env → Heap → Prop
  | nil : Steps P ρ [] h ρ h
  | op (does : Step o ρ h v h₁) (rest : Steps P (upd ρ x v) ds h₁ ρ' h') :
      Steps P ρ ((x, o) :: ds) h ρ' h'
  | call (callee : assoc P g = some fg) (entry : fg.head? = some blk)
      (body : Run P fg (bind (fun _ => .num 0) blk.params (args.map ρ)) blk.defs blk.term h v h₁)
      (typed : k = false → ∃ w, v = .num w) (rest : Steps P (upd ρ x v) ds h₁ ρ' h') :
      Steps P ρ ((x, .call g args k) :: ds) h ρ' h'

/-! The checkers. -/

def entryParams (f : Fn) : List Nat := (f.head?.map (·.params)).getD []

def entryId (f : Fn) : Option Nat := f.head?.map (·.id)

def freshIds (f : Fn) : List Nat :=
  f.flatMap fun blk => (blk.defs.filter (·.2 == .new)).map (·.1)

def targets : mir.End → List Nat
  | .ret _ => []
  | .jump b _ => [b]
  | .branch _ y _ n _ => [y, n]

/-- Entry parameters keep their arguments and made values their objects: no transfer goes
back to the entry, and no definition or other block's parameter rebinds either. -/
def ownOk (f : Fn) : Bool :=
  decide (entryParams f).Nodup &&
    f.all fun blk =>
      (targets blk.term).all (fun b => some b != entryId f) &&
        blk.defs.all (fun d => !(entryParams f).contains d.1 &&
          (d.2 == .new || !(freshIds f).contains d.1)) &&
        (some blk.id == entryId f ||
          blk.params.all fun p => !(entryParams f).contains p && !(freshIds f).contains p)

/-- `o` names an object the function made or a parameter in `S`. -/
def into (f : Fn) (S : List Nat) (o : Nat) : Bool :=
  (freshIds f).contains o || S.any fun j => (entryParams f)[j]? == some o

def opOk (P : Program) (W : List (Nat × List Nat)) (f : Fn) (S : List Nat) : Op → Bool
  | .escape _ => false
  | .write o _ _ true => into f S o
  | .call g args _ =>
    match assoc W g with
    | some T => (assoc P g).isSome && T.all fun j => (args[j]?.map (into f S)).getD false
    | none => false
  | _ => true

/-- Each function of `W` stores references only into what it makes and its parameters that
`W` names, and calls only functions of `W` with those for the parameters they store into. -/
def storesOk (P : Program) (W : List (Nat × List Nat)) : Bool :=
  W.all fun (t, S) =>
    match assoc P t with
    | some f => ownOk f && f.all fun blk => blk.defs.all fun d => opOk P W f S d.2
    | none => false

/-- The functions in `R` store into no parameter. -/
def retainsOk (W : List (Nat × List Nat)) (R : List Nat) : Bool :=
  R.all fun t => assoc W t == some []

def stretchOp (R : List Nat) : Op → Bool
  | .scalar _ => true
  | .call g _ _ => R.contains g
  | _ => false

def stretch (blk : Block) (s e : Nat) : List (Nat × Op) := (blk.defs.drop s).take (e + 1 - s)

/-- The references the definitions make. -/
def madeIn (ds : List (Nat × Op)) : List Nat :=
  ds.filterMap fun d => match d.2 with
    | .call _ _ true => some d.1
    | _ => none

/-- No definition outside the stretch, no transfer and no other block reads `m`. -/
def unread (f : Fn) (blk : Block) (s e m : Nat) : Bool :=
  (blk.defs.take s ++ blk.defs.drop (e + 1)).all (fun d => !d.2.inputs.contains m) &&
    !blk.term.inputs.contains m &&
    f.all fun b => b.id == blk.id ||
      (b.defs.all (fun d => !d.2.inputs.contains m) && !b.term.inputs.contains m)

/-- The definitions from `s` to `e` of `blk` are scalar operations and calls of functions in
`R`, and no reference they make is read after them. -/
def regionOk (R : List Nat) (f : Fn) (blk : Block) (s e : Nat) : Bool :=
  s ≤ e && e < blk.defs.length && (stretch blk s e).all (stretchOp R ·.2) &&
    (madeIn (stretch blk s e)).all (unread f blk s e)

/-- What `regions` finds for each function and block, by start and end. -/
def regionsOk (P : Program) (W : List (Nat × List Nat)) (R : List Nat)
    (regs : List (Nat × Nat × Nat × Nat)) : Bool :=
  storesOk P W && retainsOk W R &&
    regs.all fun (t, b, s, e) =>
      match assoc P t with
      | some f => match find f b with
        | some blk => f.contains blk && regionOk R f blk s e
        | none => false
      | none => false

/-! Environments and lookups. -/

theorem upd_same (ρ : Env) (x : Nat) (v : Val) : upd ρ x v x = v := by simp [upd]

theorem upd_other (ρ : Env) (h : y ≠ x) : upd ρ x v y = ρ y := by simp [upd, h]

theorem bind_absent {xs : List Nat} {vs : List Val} (ρ : Env) (absent : x ∉ xs) :
    bind ρ xs vs x = ρ x := by
  induction xs generalizing ρ vs with
  | nil => simp [bind]
  | cons z zs ih =>
    cases vs with
    | nil => simp [bind]
    | cons w ws =>
      simp only [List.mem_cons, not_or] at absent
      simp only [bind]
      rw [ih _ absent.2, upd_other _ absent.1]

theorem bind_at {ps : List Nat} {vs : List Val} {j p : Nat} (ρ : Env) (nodup : ps.Nodup)
    (hp : ps[j]? = some p) : bind ρ ps vs p = (vs[j]?).getD (ρ p) := by
  induction ps generalizing ρ vs j with
  | nil => simp at hp
  | cons q qs ih =>
    simp only [List.nodup_cons] at nodup
    cases vs with
    | nil => simp [bind]
    | cons v vs =>
      cases j with
      | zero =>
        simp only [List.getElem?_cons_zero, Option.some.injEq] at hp
        subst hp
        simp [bind, bind_absent _ nodup.1, upd_same]
      | succ j =>
        simp only [List.getElem?_cons_succ] at hp
        have pq : p ≠ q := fun e => nodup.1 (e ▸ List.mem_of_getElem? hp)
        simp only [bind, List.getElem?_cons_succ]
        rw [ih _ nodup.2 hp, upd_other _ pq]

theorem assoc_mem (h : assoc l t = some x) : (t, x) ∈ l := by
  simp only [assoc, Option.map_eq_some_iff] at h
  obtain ⟨⟨t', x'⟩, hf, rfl⟩ := h
  have := List.find?_some hf
  simp only [beq_iff_eq] at this
  subst this
  exact List.mem_of_find?_eq_some hf

theorem find_mem (h : find f b = some blk) : blk ∈ f ∧ blk.id = b :=
  ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

/-! What a function that `storesOk` admits does to the objects it is given. -/

/-- Every object of `h` is still on `h'`. -/
def Grows (h h' : Heap) : Prop := ∀ a fs, h a = some fs → ∃ fs', h' a = some fs'

/-- The object at `a` holds on `h'` only references it held on `h`. -/
def Kept (h h' : Heap) (a : Nat) : Prop :=
  ∀ fs, h a = some fs → ∃ fs', h' a = some fs' ∧ ∀ i b, fs' i = .ref b → fs i = .ref b

/-- An object that existed at the call and is no argument for a parameter in `S`. -/
def Protected (H : Heap) (S : List Nat) (argv : List Val) (a : Nat) : Prop :=
  (∃ fs, H a = some fs) ∧ ∀ j ∈ S, argv[j]? ≠ some (Val.ref a)

/-- Entry parameters still name their arguments, and values made by `new` name objects
made since the call. -/
structure Inv (f : Fn) (H : Heap) (argv : List Val) (ρ : Env) : Prop where
  params : ∀ (j p a : Nat), (entryParams f)[j]? = some p → ρ p = .ref a → argv[j]? = some (.ref a)
  fresh : ∀ (x a : Nat), x ∈ freshIds f → ρ x = .ref a → H a = none

theorem grows_refl : Grows h h := fun _ fs e => ⟨fs, e⟩

theorem grows_trans (g₁ : Grows h h₁) (g₂ : Grows h₁ h₂) : Grows h h₂ := fun a fs e =>
  let ⟨_, e₁⟩ := g₁ a fs e; g₂ a _ e₁

theorem kept_refl : Kept h h a := fun fs e => ⟨fs, e, fun _ _ x => x⟩

theorem kept_trans (k₁ : Kept h h₁ a) (k₂ : Kept h₁ h₂ a) : Kept h h₂ a := fun fs e =>
  let ⟨fs₁, e₁, r₁⟩ := k₁ fs e
  let ⟨fs₂, e₂, r₂⟩ := k₂ fs₁ e₁
  ⟨fs₂, e₂, fun i b x => r₁ i b (r₂ i b x)⟩

theorem put_grows (free : h a = none ∨ ∃ fs, h a = some fs) : Grows h (put h a fs') := by
  intro b fs e
  by_cases ba : b = a
  · subst ba; exact ⟨fs', by simp [put]⟩
  · exact ⟨fs, by simp [put, ba, e]⟩

theorem put_kept (ba : b ≠ a) : Kept h (put h a fs') b := fun fs e =>
  ⟨fs, by simp [put, ba, e], fun _ _ x => x⟩

theorem into_unprotected (inv : Inv f H argv ρ) (hi : into f S o = true) (at_ : ρ o = .ref a) :
    ¬ Protected H S argv a := by
  intro ⟨⟨fs, hH⟩, notArg⟩
  simp only [into, Bool.or_eq_true, List.contains_iff_mem, List.any_eq_true, beq_iff_eq] at hi
  rcases hi with fr | ⟨j, js, hj⟩
  · simp [inv.fresh o a fr at_] at hH
  · exact notArg j js (inv.params j o a hj at_)

/-- What `storesOk` says of a function of `W`. -/
theorem stores_of (ok : storesOk P W = true) (hw : assoc W t = some S) (hp : assoc P t = some f) :
    ownOk f = true ∧ ∀ blk ∈ f, ∀ d ∈ blk.defs, opOk P W f S d.2 = true := by
  simp only [storesOk, List.all_eq_true] at ok
  have := ok _ (assoc_mem hw)
  simp only [hp, Bool.and_eq_true, List.all_eq_true] at this
  exact this

theorem own_of (own : ownOk f = true) : (entryParams f).Nodup ∧ ∀ blk ∈ f,
    (∀ b ∈ targets blk.term, some b ≠ entryId f) ∧
    (∀ d ∈ blk.defs, d.1 ∉ entryParams f ∧ (d.2 ≠ .new → d.1 ∉ freshIds f)) ∧
    (some blk.id ≠ entryId f → ∀ p ∈ blk.params, p ∉ entryParams f ∧ p ∉ freshIds f) := by
  simp only [ownOk, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true, bne_iff_ne, ne_eq,
    Bool.not_eq_true', Bool.or_eq_true, beq_iff_eq] at own
  refine ⟨own.1, fun blk m => ?_⟩
  obtain ⟨⟨t, d⟩, p⟩ := own.2 blk m
  refine ⟨t, fun x xm => ⟨?_, fun hn => ?_⟩, fun hn q qm => ?_⟩
  · have := (d x xm).1; simpa using this
  · rcases (d x xm).2 with e | e
    · exact absurd e hn
    · simpa using e
  · rcases p with e | e
    · exact absurd e hn
    · have := e q qm; simp_all

theorem inv_upd (inv : Inv f H argv ρ) (sub : Grows H h) (notParam : x ∉ entryParams f)
    (fresh : x ∈ freshIds f → ∃ a, v = .ref a ∧ h a = none) : Inv f H argv (upd ρ x v) := by
  refine ⟨fun j p a hp e => ?_, fun y a hy e => ?_⟩
  · have px : p ≠ x := fun e' => notParam (e' ▸ List.mem_of_getElem? hp)
    rw [upd_other _ px] at e; exact inv.params j p a hp e
  · by_cases yx : y = x
    · subst yx
      obtain ⟨a', rfl, ha⟩ := fresh hy
      rw [upd_same] at e; cases e
      cases hH : H a with
      | none => rfl
      | some fs => obtain ⟨_, e'⟩ := sub a fs hH; simp [e'] at ha
    · rw [upd_other _ yx] at e; exact inv.fresh y a hy e

theorem inv_bind (inv : Inv f H argv ρ)
    (apart : ∀ p ∈ ps, p ∉ entryParams f ∧ p ∉ freshIds f) : Inv f H argv (bind ρ ps vs) := by
  refine ⟨fun j p a hp e => ?_, fun y a hy e => ?_⟩
  · rw [bind_absent _ (fun m => (apart p m).1 (List.mem_of_getElem? hp))] at e
    exact inv.params j p a hp e
  · rw [bind_absent _ (fun m => (apart y m).2 hy)] at e
    exact inv.fresh y a hy e

/-- A call's entry starts with the invariant. -/
theorem inv_entry (own : ownOk g = true) (entry : g.head? = some blk) :
    Inv g H argv (bind (fun _ => .num 0) blk.params argv) := by
  obtain ⟨nodup, each⟩ := own_of own
  have ep : entryParams g = blk.params := by simp [entryParams, entry]
  have bm : blk ∈ g := List.mem_of_mem_head? entry
  refine ⟨fun j p a hp e => ?_, fun y a hy e => ?_⟩
  · rw [ep] at hp nodup
    rw [bind_at _ nodup hp] at e
    cases hv : argv[j]? with
    | none => simp [hv] at e
    | some v => simp only [hv, Option.getD_some] at e; rw [e]
  · simp only [freshIds, List.mem_flatMap, List.mem_map, List.mem_filter] at hy
    obtain ⟨b, bm', d, ⟨dm, -⟩, rfl⟩ := hy
    have notP := ((each b bm').2.1 d dm).1
    rw [ep] at notP
    rw [bind_absent _ notP] at e; cases e

/-- A function of `W` runs without giving an object that existed at its call and that is no
argument for a parameter it stores into a reference that object did not hold. -/
theorem run_kept (ok : storesOk P W = true) (run : Run P f ρ ds tm h r h') :
    ∀ t S H argv, assoc W t = some S → assoc P t = some f →
      (∀ d ∈ ds, ∃ blk ∈ f, d ∈ blk.defs) → (∃ blk ∈ f, blk.term = tm) →
      Inv f H argv ρ → Grows H h →
      Grows h h' ∧ ∀ a, Protected H S argv a → Kept h h' a := by
  induction run with
  | ret => exact fun _ _ _ _ _ _ _ _ _ _ => ⟨grows_refl, fun _ _ => kept_refl⟩
  | @jump f b blk ρ h r h' args found rest ih =>
    intro t S H argv hw hp _ ⟨tb, tbm, tbt⟩ inv sub
    obtain ⟨own, _⟩ := stores_of ok hw hp
    obtain ⟨-, each⟩ := own_of own
    obtain ⟨bm, bid⟩ := find_mem found
    have ne : some blk.id ≠ entryId f := by
      rw [bid]; exact (each tb tbm).1 b (by simp [tbt, targets])
    exact ih t S H argv hw hp (fun d m => ⟨blk, bm, m⟩) ⟨blk, bm, rfl⟩
      (inv_bind inv ((each blk bm).2.2 ne)) sub
  | @yes ρ f y blk h r h' c ya n na _ found rest ih =>
    intro t S H argv hw hp _ ⟨tb, tbm, tbt⟩ inv sub
    obtain ⟨own, _⟩ := stores_of ok hw hp
    obtain ⟨-, each⟩ := own_of own
    obtain ⟨bm, bid⟩ := find_mem found
    have ne : some blk.id ≠ entryId f := by
      rw [bid]; exact (each tb tbm).1 y (by simp [tbt, targets])
    exact ih t S H argv hw hp (fun d m => ⟨blk, bm, m⟩) ⟨blk, bm, rfl⟩
      (inv_bind inv ((each blk bm).2.2 ne)) sub
  | @no ρ f n blk h r h' c y ya na _ found rest ih =>
    intro t S H argv hw hp _ ⟨tb, tbm, tbt⟩ inv sub
    obtain ⟨own, _⟩ := stores_of ok hw hp
    obtain ⟨-, each⟩ := own_of own
    obtain ⟨bm, bid⟩ := find_mem found
    have ne : some blk.id ≠ entryId f := by
      rw [bid]; exact (each tb tbm).1 n (by simp [tbt, targets])
    exact ih t S H argv hw hp (fun d m => ⟨blk, bm, m⟩) ⟨blk, bm, rfl⟩
      (inv_bind inv ((each blk bm).2.2 ne)) sub
  | @op o ρ h v h₁ f x ds tm r h' does rest ih =>
    intro t S H argv hw hp within term inv sub
    obtain ⟨own, ops⟩ := stores_of ok hw hp
    obtain ⟨-, each⟩ := own_of own
    obtain ⟨blk, bm, dm⟩ := within _ List.mem_cons_self
    have hop := ops blk bm _ dm
    obtain ⟨notP, notF⟩ := (each blk bm).2.1 _ dm
    -- What the step does to the heap and to objects that must keep their references.
    have step : Grows h h₁ ∧ ∀ a, Protected H S argv a → Kept h h₁ a := by
      cases does with
      | @new _ _ a free =>
        refine ⟨put_grows (.inl free), fun b ⟨⟨fs, hb⟩, _⟩ => put_kept fun e => ?_⟩
        obtain ⟨_, e'⟩ := sub b fs hb
        rw [e, free] at e'; cases e'
      | @write _ _ fs r _ i vv a at_ found typed =>
        refine ⟨put_grows (.inr ⟨fs, found⟩), fun b pb => ?_⟩
        by_cases ba : b = a
        · subst ba
          cases r with
          | true => exact absurd pb (into_unprotected inv (by simpa [opOk] using hop) at_)
          | false =>
            obtain ⟨w, hw'⟩ := typed rfl
            intro fs' e; rw [found] at e; cases e
            refine ⟨fun j => if j = i then ρ vv else fs j, by simp [put], fun j c x => ?_⟩
            by_cases ji : j = i
            · simp [ji, hw'] at x
            · simpa [ji] using x
        · exact put_kept ba
      | read => exact ⟨grows_refl, fun _ _ => kept_refl⟩
      | scalar => exact ⟨grows_refl, fun _ _ => kept_refl⟩
      | other => exact ⟨grows_refl, fun _ _ => kept_refl⟩
      | escape => simp [opOk] at hop
    have fresh : x ∈ freshIds f → ∃ a, v = .ref a ∧ h a = none := by
      intro xf
      cases does with
      | @new _ _ a free => exact ⟨a, rfl, free⟩
      | _ => exact absurd xf (notF (by simp))
    obtain ⟨g₁, k₁⟩ := step
    obtain ⟨g₂, k₂⟩ := ih t S H argv hw hp (fun d m => within d (List.mem_cons_of_mem _ m)) term
      (inv_upd inv sub notP fresh) (grows_trans sub g₁)
    exact ⟨grows_trans g₁ g₂, fun a pa => kept_trans (k₁ a pa) (k₂ a pa)⟩
  | @call g fg blk h v h₁ k f ρ x ds tm r h' args callee entry body typed rest ihb ihr =>
    intro t S H argv hw hp within term inv sub
    obtain ⟨own, ops⟩ := stores_of ok hw hp
    obtain ⟨-, each⟩ := own_of own
    obtain ⟨b, bm, dm⟩ := within _ List.mem_cons_self
    have hop := ops b bm _ dm
    obtain ⟨notP, notF⟩ := (each b bm).2.1 _ dm
    simp only [opOk] at hop
    split at hop
    next T hT =>
      simp only [Bool.and_eq_true, Option.isSome_iff_exists, List.all_eq_true] at hop
      obtain ⟨-, args_ok⟩ := hop
      obtain ⟨ownG, -⟩ := stores_of ok hT callee
      obtain ⟨g₁, k₁⟩ := ihb g T h (args.map ρ) hT callee
        (fun d m => ⟨blk, List.mem_of_mem_head? entry, m⟩)
        ⟨blk, List.mem_of_mem_head? entry, rfl⟩ (inv_entry ownG entry) grows_refl
      have keep : ∀ a, Protected H S argv a → Kept h h₁ a := by
        intro a pa
        refine k₁ a ⟨?_, fun j jT e => ?_⟩
        · obtain ⟨fs, hH⟩ := pa.1; exact sub a fs hH
        · have aj := args_ok j jT
          cases hy : args[j]? with
          | none => simp [hy] at aj
          | some y =>
            simp only [hy, Option.map_some, Option.getD_some] at aj
            simp only [List.getElem?_map, hy, Option.map_some, Option.some.injEq] at e
            exact into_unprotected inv aj e pa
      obtain ⟨g₂, k₂⟩ := ihr t S H argv hw hp (fun d m => within d (List.mem_cons_of_mem _ m))
        term (inv_upd inv sub notP (fun xf => absurd xf (notF (by simp))))
        (grows_trans sub g₁)
      exact ⟨grows_trans g₁ g₂, fun a pa => kept_trans (keep a pa) (k₂ a pa)⟩
    next => simp at hop

/-- A call of a function that `W` says stores into no parameter gives no object that existed
at the call a reference it did not hold. -/
theorem stores_kept (ok : storesOk P W = true) (hw : assoc W t = some [])
    (callee : assoc P t = some g) (entry : g.head? = some blk)
    (body : Run P g (bind (fun _ => .num 0) blk.params argv) blk.defs blk.term h v h') :
    Grows h h' ∧ ∀ a, (∃ fs, h a = some fs) → Kept h h' a := by
  obtain ⟨ownG, -⟩ := stores_of ok hw callee
  obtain ⟨gr, k⟩ := run_kept ok body t [] h argv hw callee
    (fun d m => ⟨blk, List.mem_of_mem_head? entry, m⟩) ⟨blk, List.mem_of_mem_head? entry, rfl⟩
    (inv_entry ownG entry) grows_refl
  exact ⟨gr, fun a ha => k a ⟨ha, by simp⟩⟩

/-! Stretches. -/

/-- The objects of `h0` hold on `h` only references to objects of `h0`. -/
def Inside (h0 h : Heap) : Prop :=
  ∀ a fs, h0 a = some fs → ∃ fs', h a = some fs' ∧ ∀ i b, fs' i = .ref b → ∃ g, h0 b = some g

theorem steps_inside (ok : storesOk P W = true) (hR : retainsOk W R = true)
    (all : ∀ d ∈ ds, stretchOp R d.2 = true) (run : Steps P ρ ds h ρ' h') :
    ∀ h0 M, Inside h0 h → (∀ x b, ρ x = .ref b → h0 b = none → x ∈ M) →
      Inside h0 h' ∧ ∀ x b, ρ' x = .ref b → h0 b = none → x ∈ M ++ madeIn ds := by
  induction run with
  | nil => intro h0 M i n; exact ⟨i, by simpa [madeIn] using n⟩
  | @op o ρ h v h₁ x ds ρ' h' does rest ih =>
    intro h0 M i n
    have so := all _ List.mem_cons_self
    have scalar : (∃ w, v = .num w) ∧ h₁ = h ∧ madeIn ((x, o) :: ds) = madeIn ds := by
      cases does <;> first | (exact ⟨⟨_, rfl⟩, rfl, rfl⟩) | (simp [stretchOp] at so)
    obtain ⟨⟨w, rfl⟩, rfl, hm⟩ := scalar
    obtain ⟨i', n'⟩ := ih (fun d m => all d (List.mem_cons_of_mem _ m)) h0 M i fun y b e hb => by
      by_cases yx : y = x
      · subst yx; simp [upd_same] at e
      · rw [upd_other _ yx] at e; exact n y b e hb
    exact ⟨i', by rw [hm]; exact n'⟩
  | @call g fg blk h v h₁ k ρ x ds ρ' h' args callee entry body typed rest ih =>
    intro h0 M i n
    have so := all _ List.mem_cons_self
    simp only [stretchOp, List.contains_iff_mem] at so
    have hw : assoc W g = some [] := by
      simp only [retainsOk, List.all_eq_true, beq_iff_eq] at hR; exact hR g so
    obtain ⟨-, kept⟩ := stores_kept ok hw callee entry body
    have i₁ : Inside h0 h₁ := by
      intro a fs e
      obtain ⟨fs', e', r'⟩ := i a fs e
      obtain ⟨fs'', e'', r''⟩ := kept a ⟨fs', e'⟩ fs' e'
      exact ⟨fs'', e'', fun j b x => r' j b (r'' j b x)⟩
    cases k with
    | true =>
      obtain ⟨i', n'⟩ := ih (fun d m => all d (List.mem_cons_of_mem _ m)) h0 (M ++ [x]) i₁
        fun y b e hb => by
          by_cases yx : y = x
          · subst yx; simp
          · rw [upd_other _ yx] at e; simp [n y b e hb]
      exact ⟨i', fun y b e hb => by simpa [madeIn] using n' y b e hb⟩
    | false =>
      obtain ⟨w, rfl⟩ := typed rfl
      obtain ⟨i', n'⟩ := ih (fun d m => all d (List.mem_cons_of_mem _ m)) h0 M i₁
        fun y b e hb => by
          by_cases yx : y = x
          · subst yx; simp [upd_same] at e
          · rw [upd_other _ yx] at e; exact n y b e hb
      exact ⟨i', fun y b e hb => by simpa [madeIn] using n' y b e hb⟩

theorem run_split (run : Run P f ρ (ds ++ rest) tm h r h') :
    ∃ ρ₁ h₁, Steps P ρ ds h ρ₁ h₁ ∧ Run P f ρ₁ rest tm h₁ r h' := by
  induction ds generalizing ρ h with
  | nil => exact ⟨ρ, h, .nil, run⟩
  | cons d ds ih =>
    obtain ⟨x, o⟩ := d
    simp only [List.cons_append] at run
    cases run with
    | op does rest' =>
      obtain ⟨ρ₁, h₁, s, r'⟩ := ih rest'
      exact ⟨ρ₁, h₁, .op does s, r'⟩
    | call callee entry body typed rest' =>
      obtain ⟨ρ₁, h₁, s, r'⟩ := ih rest'
      exact ⟨ρ₁, h₁, .call callee entry body typed s, r'⟩

/-- A block that runs through a stretch `regionOk` admits: the objects that existed at the
stretch's start hold at its end only references to each other, only values the stretch
made name objects made since, and nothing after the stretch reads those. So everything made
during the stretch is garbage once it ends. -/
theorem region_garbage (ok : storesOk P W = true) (hR : retainsOk W R = true)
    (reg : regionOk R f blk s e = true) (run : Run P f ρ blk.defs blk.term h r h') :
    ∃ ρs hs ρe he, Steps P ρ (blk.defs.take s) h ρs hs ∧
      Steps P ρs (stretch blk s e) hs ρe he ∧
      Run P f ρe (blk.defs.drop (e + 1)) blk.term he r h' ∧
      ((∀ a fs i b, hs a = some fs → fs i = .ref b → ∃ g, hs b = some g) →
        (∀ x b, ρs x = .ref b → ∃ g, hs b = some g) →
        Inside hs he ∧ ∀ x b, ρe x = .ref b → hs b = none → x ∈ madeIn (stretch blk s e)) ∧
      ∀ m ∈ madeIn (stretch blk s e), unread f blk s e m = true := by
  simp only [regionOk, Bool.and_eq_true] at reg
  obtain ⟨⟨⟨se, el⟩, ops⟩, unr⟩ := reg
  simp only [decide_eq_true_eq] at se el
  simp only [List.all_eq_true] at ops unr
  have split : blk.defs = blk.defs.take s ++ (stretch blk s e ++ blk.defs.drop (e + 1)) := by
    have d : blk.defs.drop (e + 1) = (blk.defs.drop s).drop (e + 1 - s) := by
      rw [List.drop_drop]; congr 1; omega
    rw [stretch, d, List.take_append_drop, List.take_append_drop]
  rw [split] at run
  obtain ⟨ρs, hs, s₁, r₁⟩ := run_split run
  obtain ⟨ρe, he, s₂, r₂⟩ := run_split r₁
  refine ⟨ρs, hs, ρe, he, s₁, s₂, r₂, fun closed names => ?_, unr⟩
  have := steps_inside ok hR ops s₂ hs [] (fun a fs e => ⟨fs, e, fun i b x => closed a fs i b e x⟩)
    (fun x b e hb => by obtain ⟨g, hg⟩ := names x b e; simp [hg] at hb)
  simpa using this

end regions
