/-
`constructInLoops` in pub/dartc_optimize/lib/src/constructions.dart turns a function whose
calls of itself are only stored into a field of an object made right after the call into
a loop. The loop makes each object before the next iteration and links it into the field
that the object before left open; a holder made on entry takes the first. `accepts` admits
only that rewrite, and `accepted_returns` proves that whatever the original returns, the
loop returns too, leaving the heap as the original does with one more object, the holder.
`dart run tool/formal.dart` makes Lean decide `accepts` on what `constructInLoops` writes.
-/
import dartc.optimize.blocks
import dartc.optimize.heap

namespace constructions
open mir

/-- The definitions before the first call of the function, the call's value and
arguments, and the definitions after it. -/
def splitCall : List (Nat × Op) → Option (List (Nat × Op) × Nat × List Nat × List (Nat × Op))
  | [] => none
  | (c, o) :: rest =>
    match o with
    | .call args => some ([], c, args, rest)
    | _ => (splitCall rest).map fun (b, c', args, r) => ((c, o) :: b, c', args, r)

/-- The first write of `c`, into a field of `n`: the definitions before it, its value,
its field and the definitions after it. -/
def openWrite (n c : Nat) :
    List (Nat × Op) → Option (List (Nat × Op) × Nat × Nat × List (Nat × Op))
  | [] => none
  | (w, o) :: rest =>
    match o with
    | .write r i x =>
      if x = c then (if r = n then some ([], w, i, rest) else none)
      else (openWrite n c rest).map fun (b, w', i', r') => ((w, o) :: b, w', i', r')
    | _ => (openWrite n c rest).map fun (b, w', i', r') => ((w, o) :: b, w', i', r')

/-- A definition after the made object `n` that writes one of its fields with a value
other than the call's `c`, or makes a literal. -/
def plain (n c : Nat) : Nat × Op → Bool
  | (_, .write o _ x) => o == n && x != c
  | (_, .lit _) => true
  | _ => false

/-- A definition that does not write field `i`. -/
def keeps (i : Nat) : Nat × Op → Bool
  | (_, .write _ j _) => j != i
  | _ => true

/-- A block that returns an object made right after a call of the function, with the
call's result written into one of its fields. -/
structure Arm where
  before : List (Nat × Op)
  call : Nat
  args : List Nat
  made : Nat
  shape : Nat
  pre : List (Nat × Op)
  wrote : Nat
  field : Nat
  post : List (Nat × Op)

def arm (f : Fn) (blk : Block) : Option Arm :=
  match splitCall blk.defs with
  | some (before, c, args, (n, .new k) :: tail) =>
    match openWrite n c tail with
    | some (pre, w, i, post) =>
      if returned f blk.term = some n then some ⟨before, c, args, n, k, pre, w, i, post⟩
      else none
    | none => none
  | _ => none

/-- What follows the made object in the original. -/
def Arm.tail (a : Arm) : List (Nat × Op) := a.pre ++ (a.wrote, .write a.made a.field a.call) :: a.post

def Arm.ids (a : Arm) : List Nat := a.tail.map (·.1)

/-- The block that `constructInLoops` writes for `blk`, which carries the holder in `cv`
and the object with the open field in `hv`, and defines `z` and `res` last. -/
def expected (f : Fn) (first field : Nat) (blk : Block) (cv hv z res : Nat) : Block :=
  match arm f blk with
  | some a =>
    ⟨blk.id, blk.params ++ [cv, hv],
      a.before ++ (a.made, .new a.shape) :: (a.pre ++ a.post) ++ [(res, .write hv field a.made)],
      .jump first (a.args ++ [cv, a.made])⟩
  | none =>
    match blk.term with
    | .ret v =>
      ⟨blk.id, blk.params ++ [cv, hv], blk.defs ++ [(z, .write hv field v), (res, .read cv field)],
        .ret res⟩
    | .jump b args => ⟨blk.id, blk.params ++ [cv, hv], blk.defs, .jump b (args ++ [cv, hv])⟩
    | .branch c y ya n na =>
      ⟨blk.id, blk.params ++ [cv, hv], blk.defs, .branch c y (ya ++ [cv, hv]) n (na ++ [cv, hv])⟩

def carriedOf (blk : Block) : Nat := (blk.params.reverse.drop 1).headD 0
def holeOf (blk : Block) : Nat := blk.params.reverse.headD 0
def prevOf (blk : Block) : Nat := ((blk.defs.reverse.drop 1).headD (0, .lit 0)).1
def lastOf (blk : Block) : Nat := (blk.defs.reverse.headD (0, .lit 0)).1

/-- The values that arms define after their calls, which the loop defines before it goes
on with the next iteration. -/
def lateOf (f : Fn) : List Nat :=
  f.flatMap fun blk => match arm f blk with
    | some a => a.made :: a.ids
    | none => []

/-- Each definition reads a value of `late` only after `known` or an earlier definition
names it. -/
def ordered (late known : List Nat) : List (Nat × Op) → Bool
  | [] => true
  | (x, o) :: rest =>
    o.inputs.all (fun y => !late.contains y || known.contains y) && ordered late (x :: known) rest

/-- `blk'` is the block written for `blk`, with new values at or above `limit`, and `blk`
reads a value an arm defines after its call only after defining it. In an arm,
nothing after the call names what it defines before the jump, the open field is written
last with the call's result, and the call has an argument for each parameter. Other blocks
call nothing. -/
def blockOk (f : Fn) (first : Block) (limit field : Nat) (blk blk' : Block) : Bool :=
  let cv := carriedOf blk'
  blk' == expected f first.id field blk cv (holeOf blk') (prevOf blk') (lastOf blk') &&
    limit ≤ cv && limit ≤ holeOf blk' && cv != holeOf blk' && ordered (lateOf f) [] blk.defs &&
    blk.term.inputs.all (fun y => !(lateOf f).contains y || (blk.defs.map (·.1)).contains y) &&
    match arm f blk with
    | some a =>
      noCalls a.before && a.field == field && a.args.length == first.params.length &&
        (a.pre ++ a.post).all (plain a.made a.call) && a.post.all (keeps field) &&
        decide (a.call :: a.made :: a.ids).Nodup &&
        (a.pre ++ a.post).all (fun d => d.2.inputs.all (!a.ids.contains ·)) &&
        a.args.all (!(a.made :: a.ids).contains ·) && limit ≤ lastOf blk' && lastOf blk' != cv
    | none =>
      noCalls blk.defs &&
        match blk.term with
        | .ret _ => limit ≤ prevOf blk' && prevOf blk' != cv
        | _ => true

/-- `g` is what `constructInLoops` writes for `f` with the open field `field`: an entry
that makes the holder with the shape of an arm's object, so that it has the open field,
then each block of `f` in order as `blockOk` requires. -/
def accepts (limit field : Nat) (f g : Fn) : Bool :=
  decide (defined g).Nodup && bounded limit f && arities f && frameless f &&
    match f, g with
    | first :: _, entry :: rest =>
      !(f.any (·.id == entry.id)) && decide entry.params.Nodup &&
        entry.params.length == first.params.length && entry.params.all (limit ≤ ·) &&
        (match entry.defs, entry.term with
          | [(o, .new k)], .jump b args =>
            limit ≤ o && b == first.id && args == entry.params ++ [o, o] &&
              !entry.params.contains o && f.any fun blk => (arm f blk).any (·.shape == k)
          | _, _ => false) &&
        rest.length == f.length && (f.zip rest).all fun p => blockOk f first limit field p.1 p.2
    | _, _ => false


theorem splitCall_spec (h : splitCall ds = some (b, c, args, r)) :
    ds = b ++ (c, .call args) :: r := by
  induction ds generalizing b with
  | nil => simp [splitCall] at h
  | cons d rest ih =>
    obtain ⟨x, o⟩ := d
    cases o <;> simp only [splitCall, Option.map_eq_some_iff, Prod.mk.injEq] at h <;>
      first
      | (obtain ⟨⟨b', c', a', r'⟩, h1, rfl, rfl, rfl, rfl⟩ := h; simp [ih h1])
      | (obtain ⟨rfl, rfl, rfl, rfl⟩ := h; rfl)

theorem openWrite_spec (h : openWrite n c ds = some (pre, w, i, post)) :
    ds = pre ++ (w, .write n i c) :: post := by
  induction ds generalizing pre with
  | nil => simp [openWrite] at h
  | cons d rest ih =>
    obtain ⟨x, o⟩ := d
    cases o with
    | write r j y =>
      simp only [openWrite] at h
      split at h
      · split at h
        · simp only [Option.some.injEq, Prod.mk.injEq] at h
          obtain ⟨rfl, rfl, rfl, rfl⟩ := h; subst_vars; rfl
        · simp at h
      · simp only [Option.map_eq_some_iff, Prod.mk.injEq] at h
        obtain ⟨⟨b', w', i', r'⟩, h1, rfl, rfl, rfl, rfl⟩ := h; simp [ih h1]
    | _ =>
      simp only [openWrite, Option.map_eq_some_iff, Prod.mk.injEq] at h
      obtain ⟨⟨b', w', i', r'⟩, h1, rfl, rfl, rfl, rfl⟩ := h; simp [ih h1]

theorem arm_spec (h : arm f blk = some a) :
    blk.defs = a.before ++ (a.call, .call a.args) :: (a.made, .new a.shape) :: a.tail ∧
      returned f blk.term = some a.made := by
  unfold arm at h
  split at h
  next before c args n k tail hs =>
    split at h
    next pre w i post ho =>
      split at h
      next hr =>
        simp only [Option.some.injEq] at h; subst h
        rw [splitCall_spec hs, openWrite_spec ho]; exact ⟨rfl, hr⟩
      next => simp at h
    next => simp at h
  next => simp at h

/-- The fields after the writes among `ds`, with values as `ρ` names them. -/
def writes (ρ : Env) (ds : List (Nat × Op)) (fs : Fields) : Fields :=
  ds.foldl (fun fs d => match d.2 with | .write _ i x => setField fs i (ρ x) | _ => fs) fs

theorem writes_append : writes ρ (a ++ b) fs = writes ρ b (writes ρ a fs) := by
  simp [writes, List.foldl_append]

theorem writes_keeps (h : ∀ d ∈ ds, keeps i d = true) :
    writes ρ ds (setField fs i w) = setField (writes ρ ds fs) i w := by
  induction ds generalizing fs with
  | nil => rfl
  | cons d rest ih =>
    obtain ⟨x, o⟩ := d
    have ih' := fun fs => ih (fs := fs) (fun d m => h d (List.mem_cons_of_mem _ m))
    cases o <;> simp only [writes, List.foldl_cons] at ih' ⊢ <;> try exact ih' fs
    rename_i r j y
    have hj : j ≠ i := by simpa [keeps] using h _ (List.mem_cons_self ..)
    rw [← ih']; congr 1; funext m
    simp only [setField]; split <;> split <;> simp_all

theorem writes_congr (h : ∀ d ∈ ds, ∀ x ∈ d.2.inputs, ρ x = ρ' x) :
    writes ρ ds fs = writes ρ' ds fs := by
  induction ds generalizing fs with
  | nil => rfl
  | cons d rest ih =>
    obtain ⟨x, o⟩ := d
    have ih' := fun fs => ih (fs := fs) (fun d m => h d (List.mem_cons_of_mem _ m))
    cases o <;> simp only [writes, List.foldl_cons] at ih' ⊢ <;> try exact ih' _
    rename_i r j y
    rw [h _ (List.mem_cons_self ..) y (by simp [Op.inputs])]; exact ih' _

/-- Running writes into the object at `a` and literals sets its fields and leaves the
names it does not define. -/
theorem tail_run (objs : Objects init step) (kinds : ∀ d ∈ ds, plain n c d = true ∨ d.2 = .write n i c)
    (fresh : ∀ d ∈ ds, ∀ x ∈ d.2.inputs, x ∉ ds.map (·.1)) (kept : n ∉ ds.map (·.1))
    (reads : ∀ d ∈ ds, ∀ x ∈ d.2.inputs, ρ x = ρ₀ x) (at_ : ρ n = a)
    (run : Run f step ρ ds t (t₀, put hh a fs) r s') :
    ∃ ρe, (∀ x ∉ ds.map (·.1), ρe x = ρ x) ∧
      Run f step ρe [] t (t₀, put hh a (writes ρ₀ ds fs)) r s' := by
  induction ds generalizing ρ fs with
  | nil => exact ⟨ρ, fun _ _ => rfl, run⟩
  | cons d rest ih =>
    obtain ⟨x, o⟩ := d
    have hx : x ≠ n := fun e => kept (by simp [e])
    have kinds' := kinds _ (List.mem_cons_self ..)
    have frest : ∀ d ∈ rest, ∀ y ∈ d.2.inputs, y ∉ rest.map (·.1) := fun d m y hy hm =>
      fresh d (List.mem_cons_of_mem _ m) y hy (by simp [hm])
    have upd_reads : ∀ v, ∀ d ∈ rest, ∀ y ∈ d.2.inputs, upd ρ x v y = ρ₀ y := fun v d m y hy => by
      have : y ≠ x := fun e => fresh d (List.mem_cons_of_mem _ m) y hy (by simp [e])
      rw [upd_other _ this]; exact reads d (List.mem_cons_of_mem _ m) y hy
    cases run with
    | call => simp [plain] at kinds'
    | @op _ _ _ v s₁ _ _ _ _ _ notCall does rest' =>
      have go : ∀ fs', s₁ = (t₀, put hh a fs') → ∃ ρe, (∀ y ∉ rest.map (·.1), ρe y = upd ρ x v y) ∧
          Run f step ρe [] t (t₀, put hh a (writes ρ₀ rest fs')) r s' := by
        intro fs' hs
        subst hs
        exact ih (fun d m => kinds d (List.mem_cons_of_mem _ m)) frest
          (fun m => kept (by simp [m])) (upd_reads v) (by rw [upd_other _ hx.symm, at_]) rest'
      have finish : ∀ fs', s₁ = (t₀, put hh a fs') → writes ρ₀ rest fs' = writes ρ₀ ((x, o) :: rest) fs →
          ∃ ρe, (∀ y ∉ ((x, o) :: rest).map (·.1), ρe y = ρ y) ∧
            Run f step ρe [] t (t₀, put hh a (writes ρ₀ ((x, o) :: rest) fs)) r s' := by
        intro fs' hs hw
        obtain ⟨ρe, he, run'⟩ := go fs' hs
        refine ⟨ρe, fun y hy => ?_, hw ▸ run'⟩
        rw [he y (fun m => hy (by simp [m])), upd_other _ (fun e => hy (by simp [e]))]
      cases o with
      | lit w =>
        obtain ⟨-, rfl⟩ := (objs.lit _ _ _ _ _).mp does
        exact finish fs rfl (by simp [writes])
      | write r j y =>
        have hr : r = n := by rcases kinds' with k | k <;> simp_all [plain]
        subst hr
        obtain ⟨fs0, hfs, hs⟩ := (objs.write _ _ _ _ _ _ _ _).mp does
        rw [at_] at hfs hs; simp only [put, ite_true, Option.some.injEq] at hfs; subst hfs
        have hy := reads _ (List.mem_cons_self ..) y (by simp [Op.inputs])
        refine finish (setField fs j (ρ y)) (by rw [hs]; congr 1; funext b; simp only [put]; split <;> simp_all) ?_
        simp [writes, hy]
      | _ => simp [plain] at kinds'


/-- The loop runs writes into the object at `a` and literals, then what follows. -/
theorem tail_build (objs : Objects init step) (kinds : ∀ d ∈ ds, plain n c d = true)
    (fresh : ∀ d ∈ ds, ∀ x ∈ d.2.inputs, x ∉ ds.map (·.1)) (kept : n ∉ ds.map (·.1))
    (reads : ∀ d ∈ ds, ∀ x ∈ d.2.inputs, ρ x = ρ₀ x) (at_ : ρ n = a)
    (cont : ∀ ρe, (∀ x ∉ ds.map (·.1), ρe x = ρ x) →
      Run g step ρe ds₂ t (t₀, put hh a (writes ρ₀ ds fs)) r s') :
    Run g step ρ (ds ++ ds₂) t (t₀, put hh a fs) r s' := by
  induction ds generalizing ρ fs with
  | nil => exact cont ρ fun _ _ => rfl
  | cons d rest ih =>
    obtain ⟨x, o⟩ := d
    have hx : x ≠ n := fun e => kept (by simp [e])
    have kd := kinds _ (List.mem_cons_self ..)
    have frest : ∀ d ∈ rest, ∀ y ∈ d.2.inputs, y ∉ rest.map (·.1) := fun d m y hy hm =>
      fresh d (List.mem_cons_of_mem _ m) y hy (by simp [hm])
    have upd_reads : ∀ v, ∀ d ∈ rest, ∀ y ∈ d.2.inputs, upd ρ x v y = ρ₀ y := fun v d m y hy => by
      have : y ≠ x := fun e => fresh d (List.mem_cons_of_mem _ m) y hy (by simp [e])
      rw [upd_other _ this]; exact reads d (List.mem_cons_of_mem _ m) y hy
    have next : ∀ v fs', Run g step (upd ρ x v) (rest ++ ds₂) t (t₀, put hh a fs') r s' →
        Run g step (upd ρ x v) (rest ++ ds₂) t (t₀, put hh a fs') r s' := fun _ _ h => h
    have step_rest : ∀ v fs', writes ρ₀ ((x, o) :: rest) fs = writes ρ₀ rest fs' →
        Run g step (upd ρ x v) (rest ++ ds₂) t (t₀, put hh a fs') r s' := by
      intro v fs' hw
      refine ih (fun d m => kinds d (List.mem_cons_of_mem _ m)) frest (fun m => kept (by simp [m]))
        (upd_reads v) (by rw [upd_other _ hx.symm, at_]) fun ρe he => ?_
      refine hw ▸ cont ρe fun y hy => ?_
      rw [he y (fun m => hy (by simp [m])), upd_other _ (fun e => hy (by simp [e]))]
    clear next
    cases o with
    | lit w =>
      exact Run.op rfl ((objs.lit _ _ _ _ _).mpr ⟨rfl, rfl⟩) (step_rest w fs (by simp [writes]))
    | write r' j y =>
      have hr : r' = n := (by simpa [plain] using kd : r' = n ∧ _).1
      subst hr
      have hy := reads _ (List.mem_cons_self ..) y (by simp [Op.inputs])
      refine Run.op (v := 0) rfl ((objs.write _ _ _ _ _ _ _ _).mpr ⟨fs, by simp [at_, put], rfl⟩) ?_
      rw [at_, put_put]
      exact step_rest 0 _ (by simp [writes, hy])
    | _ => simp [plain] at kd

/-- Nothing leaves the heap while a function runs. -/
theorem run_grows (objs : Objects init step) (run : Run f step ρ ds t s r s') :
    ∀ a, s.2 a ≠ none → s'.2 a ≠ none := by
  induction run with
  | ret => exact fun _ h => h
  | jump _ _ ih => exact ih
  | yes _ _ _ ih => exact ih
  | no _ _ _ ih => exact ih
  | @op o ρ s v s₁ x ds t r s' _ does _ ih =>
    intro a ha
    obtain ⟨t0, h0⟩ := s; obtain ⟨t1, h1⟩ := s₁
    exact ih a (objs.grows _ _ _ _ _ _ _ a does ha)
  | call _ _ _ ihc ihr => exact fun a ha => ihr a (ihc a ha)

theorem bind_append2 {xs : List Nat} {vs : List Word} (ρ : Env) (hl : xs.length = vs.length) :
    bind ρ (xs ++ [y, z]) (vs ++ [w, u]) = upd (upd (bind ρ xs vs) y w) z u := by
  rw [show xs ++ [y, z] = (xs ++ [y]) ++ [z] by simp, show vs ++ [w, u] = (vs ++ [w]) ++ [u] by simp,
    bind_append _ (by simpa using hl), bind_append _ hl]

/-- Where an original block's definitions stop being kept as they are: at the call. -/
def cut (f : Fn) (blk : Block) : Nat :=
  match arm f blk with
  | some a => a.before.length
  | none => blk.defs.length

/-- Facts `blockOk` gives about an arm and the loop's block for it. -/
theorem shape_arm (h : blockOk f first limit field blk blk' = true) (ha : arm f blk = some a) :
    blk'.id = blk.id ∧ blk'.params = blk.params ++ [carriedOf blk', holeOf blk'] ∧
      limit ≤ carriedOf blk' ∧ limit ≤ holeOf blk' ∧ carriedOf blk' ≠ holeOf blk' ∧
      blk'.defs = a.before ++ (a.made, .new a.shape) :: (a.pre ++ a.post) ++
        [(lastOf blk', .write (holeOf blk') field a.made)] ∧
      blk'.term = .jump first.id (a.args ++ [carriedOf blk', a.made]) ∧ noCalls a.before = true ∧
      a.field = field ∧ a.args.length = first.params.length ∧
      (∀ d ∈ a.pre ++ a.post, plain a.made a.call d = true) ∧ (∀ d ∈ a.post, keeps field d = true) ∧
      (a.call :: a.made :: a.ids).Nodup ∧
      (∀ d ∈ a.pre ++ a.post, ∀ x ∈ d.2.inputs, x ∉ a.ids) ∧ (∀ x ∈ a.args, x ∉ a.made :: a.ids) ∧
      limit ≤ lastOf blk' ∧ lastOf blk' ≠ carriedOf blk' := by
  simp only [blockOk, ha, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq, bne_iff_ne, ne_eq,
    List.all_eq_true, Bool.not_eq_true'] at h
  obtain ⟨⟨⟨⟨⟨⟨e, hc⟩, hh⟩, hne⟩, -⟩, -⟩, ⟨⟨⟨⟨⟨⟨⟨⟨⟨nc, fe⟩, ar⟩, pl⟩, ke⟩, nd⟩, ins⟩, args⟩, hl⟩, hlc⟩⟩ := h
  generalize carriedOf blk' = cv at *
  generalize holeOf blk' = hv at *
  generalize prevOf blk' = z at *
  generalize lastOf blk' = res at *
  subst e
  simp only [expected, ha, true_and]
  exact ⟨hc, hh, hne, nc, fe, ar, pl, ke, nd, fun d m x hx => by simpa using ins d m x hx,
    fun x hx => by simpa using args x hx, hl, hlc⟩

/-- Facts `blockOk` gives about any other block and the loop's block for it. -/
theorem shape_other (h : blockOk f first limit field blk blk' = true) (ha : arm f blk = none) :
    blk'.id = blk.id ∧ blk'.params = blk.params ++ [carriedOf blk', holeOf blk'] ∧
      limit ≤ carriedOf blk' ∧ limit ≤ holeOf blk' ∧ carriedOf blk' ≠ holeOf blk' ∧
      noCalls blk.defs = true ∧
      match blk.term with
      | .ret v => blk'.defs = blk.defs ++ [(prevOf blk', .write (holeOf blk') field v),
            (lastOf blk', .read (carriedOf blk') field)] ∧ blk'.term = .ret (lastOf blk') ∧
          prevOf blk' ≠ carriedOf blk'
      | .jump b args => blk'.defs = blk.defs ∧
          blk'.term = .jump b (args ++ [carriedOf blk', holeOf blk'])
      | .branch c y ya n na => blk'.defs = blk.defs ∧
          blk'.term = .branch c y (ya ++ [carriedOf blk', holeOf blk']) n
            (na ++ [carriedOf blk', holeOf blk']) := by
  simp only [blockOk, ha, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq, bne_iff_ne, ne_eq] at h
  obtain ⟨⟨⟨⟨⟨⟨e, hc⟩, hh⟩, hne⟩, -⟩, -⟩, nc, ht⟩ := h
  generalize carriedOf blk' = cv at *
  generalize holeOf blk' = hv at *
  generalize prevOf blk' = z at *
  generalize lastOf blk' = res at *
  subst e
  simp only [expected, ha]
  refine ⟨?_, ?_, hc, hh, hne, nc, ?_⟩ <;> cases hb : blk.term <;> simp_all


/-- A value an arm defines after its call is read only after it is defined. -/
theorem shape_order (h : blockOk f first limit field blk blk' = true) :
    ordered (lateOf f) [] blk.defs = true ∧
      ∀ y ∈ blk.term.inputs, y ∈ lateOf f → y ∈ blk.defs.map (·.1) := by
  simp only [blockOk, Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true'] at h
  obtain ⟨⟨⟨⟨⟨⟨-, -⟩, -⟩, -⟩, o⟩, t⟩, -⟩ := h
  refine ⟨o, fun y hy hl => ?_⟩
  rcases t y hy with e | e
  · simp [hl] at e
  · simpa using e

theorem ordered_split (h : ordered late known (l₁ ++ d :: l₂) = true) (hy : y ∈ d.2.inputs)
    (hl : y ∈ late) : y ∈ known ∨ y ∈ l₁.map (·.1) := by
  induction l₁ generalizing known with
  | nil =>
    obtain ⟨x, o⟩ := d
    simp only [List.nil_append, ordered, Bool.and_eq_true, List.all_eq_true, Bool.or_eq_true,
      Bool.not_eq_true'] at h
    rcases h.1 y hy with e | e
    · simp [hl] at e
    · exact .inl (by simpa using e)
  | cons e rest ih =>
    obtain ⟨x, o⟩ := e
    simp only [List.cons_append, ordered, Bool.and_eq_true] at h
    rcases ih h.2 with m | m
    · rcases List.mem_cons.mp m with rfl | m
      · exact .inr (by simp)
      · exact .inl m
    · exact .inr (by simp [m])

theorem lateOf_arm (m : blk ∈ f) (ha : arm f blk = some a) : ∀ y ∈ a.made :: a.ids, y ∈ lateOf f :=
  fun y hy => List.mem_flatMap.mpr ⟨blk, m, by simpa [ha] using hy⟩

/-- Two environments that agree below `limit` on what is not late or has been seen. -/
def Near (limit : Nat) (late seen : List Nat) (ρ ρ' : Env) : Prop :=
  ∀ x < limit, (x ∉ late ∨ x ∈ seen) → ρ x = ρ' x

theorem near_of (h : Agree limit ρ ρ') : Near limit late seen ρ ρ' := fun x hx _ => h x hx

theorem near_upd (h : Near limit late [] ρ ρ') : Near limit late [] (upd ρ x v) (upd ρ' x v) :=
  fun y hy hs => by
    by_cases e : y = x
    · subst e; simp [upd_same]
    · rw [upd_other _ e, upd_other _ e]; exact h y hy hs

theorem near_bind {xs : List Nat} {vs : List Word} (h : Near limit late [] ρ ρ') :
    Near limit late [] (bind ρ xs vs) (bind ρ' xs vs) := by
  induction xs generalizing ρ ρ' vs with
  | nil => exact h
  | cons x xs ih => cases vs with
    | nil => exact h
    | cons v vs => exact ih (near_upd h)

theorem near_above (h : Near limit late seen ρ ρ') (hx : limit ≤ x) :
    Near limit late seen ρ (upd ρ' x v) := fun y hy hs => by
  rw [upd_other _ (by omega)]; exact h y hy hs

theorem near_forget (h : Near limit late seen ρ ρ') : Near limit late [] ρ ρ' :=
  fun y hy hs => h y hy (hs.imp id (by simp))

theorem near_seen (h : Near limit late seen ρ ρ') :
    Near limit late (seen ++ [x]) (upd ρ x v) (upd ρ' x v) := fun y hy hs => by
  by_cases e : y = x
  · subst e; simp [upd_same]
  · rw [upd_other _ e, upd_other _ e]
    exact h y hy (hs.imp id fun m => by simpa [e] using m)

theorem shape_params (h : blockOk f first limit field blk blk' = true) :
    blk'.id = blk.id ∧ blk'.params = blk.params ++ [carriedOf blk', holeOf blk'] ∧
      limit ≤ carriedOf blk' ∧ limit ≤ holeOf blk' ∧ carriedOf blk' ≠ holeOf blk' := by
  cases ha : arm f blk with
  | some a => obtain ⟨a1, a2, a3, a4, a5, -⟩ := shape_arm h ha; exact ⟨a1, a2, a3, a4, a5⟩
  | none => obtain ⟨a1, a2, a3, a4, a5, -⟩ := shape_other h ha; exact ⟨a1, a2, a3, a4, a5⟩

theorem cut_arm (ha : arm f blk = some a) : cut f blk = a.before.length := by simp [cut, ha]

/-- Below the cut, the loop's block defines what the original does. -/
theorem kept (h : blockOk f first limit field blk blk' = true) (hk : k < cut f blk) :
    ∃ (h₁ : k < blk.defs.length) (h₂ : k < blk'.defs.length), blk'.defs[k] = blk.defs[k] := by
  cases ha : arm f blk with
  | some a =>
    rw [cut_arm ha] at hk
    obtain ⟨hd, -⟩ := arm_spec ha
    obtain ⟨-, -, -, -, -, hd', -⟩ := shape_arm h ha
    refine ⟨by simp [hd]; omega, by simp [hd']; omega, ?_⟩
    simp only [hd, hd', List.append_assoc, List.getElem_append_left hk]
  | none =>
    simp only [cut, ha] at hk
    obtain ⟨-, -, -, -, -, -, ht⟩ := shape_other h ha
    split at ht <;> obtain ⟨hd', -⟩ := ht <;>
      exact ⟨hk, by simp [hd']; omega, by simp only [hd', List.getElem_append_left hk]⟩

/-- A transfer at the end of a block that is kept as it is. -/
theorem plain_end (hds : [] = blk.defs.drop k) (hk : k ≤ cut f blk) :
    arm f blk = none ∧ k = blk.defs.length := by
  have hlen : blk.defs.length ≤ k := List.drop_eq_nil_iff.mp hds.symm
  cases ha : arm f blk with
  | some a =>
    obtain ⟨hd, -⟩ := arm_spec ha
    rw [cut_arm ha] at hk; simp [hd] at hlen; omega
  | none => simp [cut, ha] at hk; exact ⟨rfl, by omega⟩

/-- The loop's return: it writes the value into the open field and returns the holder's. -/
theorem link_ret (objs : Objects init step) (hP : x a = some fs) (ha : hh a = none)
    (hc : hh c = none) (hcx : x c ≠ none) (hA : ρ hv = a) (hC : ρ cv = c) (hz : cv ≠ z) :
    Run g step ρ [(z, .write hv i y), (res, .read cv i)] (.ret res) (t, join hh x)
      (fieldAt (setAt x a i (ρ y)) c i) (t, join hh (setAt x a i (ρ y))) := by
  refine Run.op (v := 0) rfl ((objs.write _ _ _ _ _ _ _ _).mpr ⟨fs, by rw [hA, join_at ha, hP], rfl⟩) ?_
  rw [hA, put_set hP ha]
  obtain ⟨fc, hfc⟩ := some_of (setAt_some (i := i) (w := ρ y) (a := a) hcx)
  refine Run.op rfl ((objs.read _ _ _ _ _ _ _).mpr
    ⟨fc, by rw [upd_other _ hz, hC, join_at hc, hfc], rfl, rfl⟩) ?_
  have := Run.ret (f := g) (step := step) (ρ := upd (upd ρ z 0) res (fc i)) (v := res)
    (s := (t, join hh (setAt x a i (ρ y))))
  simpa [upd_same, fieldAt, hfc] using this

/-- What the proof takes from `accepts`, and what it needs of the operations. -/
structure Setting (init : Nat → Fields) (step : Semantics (T × Heap)) (f rest g : Fn)
    (first entry : Block) (limit field : Nat) : Prop where
  objs : Objects init step
  loc : Local step
  head : f.head? = some first
  loop : g = entry :: rest
  length : rest.length = f.length
  ok : ∀ p ∈ f.zip rest, blockOk f first limit field p.1 p.2 = true
  fresh : ∀ blk ∈ f, blk.id ≠ entry.id
  bound : bounded limit f = true
  arity : arities f = true
  frames : frameless f = true

theorem Setting.okPair (h : Setting init step f rest g first entry limit field)
    (mem : (blk, blk') ∈ f.zip rest) : blockOk f first limit field blk blk' = true := h.ok _ mem

theorem Setting.lookup (h : Setting init step f rest g first entry limit field)
    (found : find f b = some blk) : ∃ blk', find g b = some blk' ∧ (blk, blk') ∈ f.zip rest := by
  obtain ⟨blk', h1, h2⟩ := find_zip h.length (fun p hp => (shape_params (h.ok p hp)).1) found
  obtain ⟨hid, hm⟩ := find_id found
  refine ⟨blk', ?_, h2⟩
  rw [h.loop]
  have : (entry.id == b) = false := by
    simp only [beq_eq_false_iff_ne]; intro e; exact h.fresh blk hm (hid.trans e.symm)
  simp only [find, List.find?_cons, this]; exact h1


theorem arm_result (hA : x a = some fs) (hn : x n = none) (hc : x c ≠ none) :
    fieldAt (setAt (put (put x n gs) a (setField fs i n)) n i v) c i = fieldAt (setAt x a i n) c i := by
  have hcn : c ≠ n := fun e => hc (e ▸ hn)
  simp only [fieldAt, setAt, put, hcn, ↓reduceIte]
  by_cases e : c = a <;> simp_all

theorem arm_heap (hA : x a = some fs) (hn : x n = none) (h1 : hh n = none) :
    join hh (setAt (put (put x n gs) a (setField fs i n)) n i v) =
      join (put hh n (setField gs i v)) (setAt x a i n) := by
  have han : a ≠ n := fun e => by simp_all
  funext b
  simp only [join, setAt, put]
  by_cases bn : b = n
  · subst bn
    have : ¬b = a := fun e => han e.symm
    simp_all
  · by_cases ba : b = a <;> simp_all

theorem arm_state (ha : hh a = none) (hn : hh n = none) :
    put (put (join hh x) n gs) a fs = join hh (put (put x n gs) a fs) := by
  rw [put_join hn, put_join ha]

/-- A transfer at the end of a block reads what the original's environment holds. -/
theorem term_near (ok : blockOk f first limit field blk blk' = true) (hk : k = blk.defs.length)
    (near : Near limit (lateOf f) ((blk.defs.take k).map (·.1)) ρ ρ')
    (tin : ∀ i ∈ blk.term.inputs, i < limit) : ∀ y ∈ blk.term.inputs, ρ y = ρ' y := by
  intro y hy
  refine near y (tin y hy) ?_
  by_cases hl : y ∈ lateOf f
  · rw [hk, List.take_length]; exact .inr ((shape_order ok).2 y hy hl)
  · exact .inl hl

theorem plain_inputs (h : plain n c d = true) (hy : y ∈ d.2.inputs) : y = n ∨ y ≠ c := by
  obtain ⟨x, o⟩ := d
  cases o with
  | write r i z =>
    simp only [plain, Bool.and_eq_true, beq_iff_eq, bne_iff_ne] at h
    simp only [Op.inputs, List.mem_cons, List.mem_nil_iff, or_false] at hy
    rcases hy with rfl | rfl
    · exact .inl h.1
    · exact .inr h.2
  | lit => simp [Op.inputs] at hy
  | _ => simp [plain] at h

/-- What a definition after the made object reads that is late: what comes before it. -/
theorem tail_reads {blk : Block} {a : Arm} {late : List Nat} {d : Nat × Op} {y : Nat}
    (hd : blk.defs = a.before ++ (a.call, .call a.args) :: (a.made, .new a.shape) :: a.tail)
    (ord : ordered late [] blk.defs = true) (md : d ∈ a.pre ++ a.post) (hy : y ∈ d.2.inputs)
    (hl : y ∈ late) : y ∈ a.before.map (·.1) ∨ y = a.call ∨ y = a.made ∨ y ∈ a.ids := by
  rcases List.mem_append.mp md with mp | mq
  · obtain ⟨p1, p2, e⟩ := List.append_of_mem mp
    have split : blk.defs = (a.before ++ (a.call, .call a.args) :: (a.made, .new a.shape) :: p1) ++
        d :: (p2 ++ (a.wrote, .write a.made a.field a.call) :: a.post) := by
      rw [hd, Arm.tail, e]; simp
    rw [split] at ord
    rcases ordered_split ord hy hl with m | m
    · simp at m
    · simp only [List.map_append, List.map_cons, List.mem_append, List.mem_cons] at m
      rcases m with m | m | m | m
      · exact .inl m
      · exact .inr (.inl m)
      · exact .inr (.inr (.inl m))
      · exact .inr (.inr (.inr (by simp [Arm.ids, Arm.tail, e, m])))
  · obtain ⟨q1, q2, e⟩ := List.append_of_mem mq
    have split : blk.defs = (a.before ++ (a.call, .call a.args) :: (a.made, .new a.shape) :: a.pre ++
        (a.wrote, .write a.made a.field a.call) :: q1) ++ d :: q2 := by
      rw [hd, Arm.tail, e]; simp
    rw [split] at ord
    rcases ordered_split ord hy hl with m | m
    · simp at m
    · simp only [List.map_append, List.map_cons, List.mem_append, List.mem_cons] at m
      rcases m with (m | m | m | m) | m | m
      · exact .inl m
      · exact .inr (.inl m)
      · exact .inr (.inr (.inl m))
      · exact .inr (.inr (.inr (by simp [Arm.ids, Arm.tail, m])))
      · exact .inr (.inr (.inr (by simp [Arm.ids, Arm.tail, m])))
      · exact .inr (.inr (.inr (by simp [Arm.ids, Arm.tail, e, m])))

theorem simulate (h : Setting init step f rest g first entry limit field)
    (run : Run f step ρ ds t s r s') :
    ∀ blk blk' k ρ' (P : Heap), (blk, blk') ∈ f.zip rest → ds = blk.defs.drop k → t = blk.term →
      k ≤ cut f blk → Near limit (lateOf f) ((blk.defs.take k).map (·.1)) ρ ρ' →
      P (ρ' (holeOf blk')) ≠ none →
      P (ρ' (carriedOf blk')) ≠ none → Apart P s'.2 →
      Run g step ρ' (blk'.defs.drop k) blk'.term (s.1, join s.2 P)
        (fieldAt (setAt P (ρ' (holeOf blk')) field r) (ρ' (carriedOf blk')) field)
        (s'.1, join s'.2 (setAt P (ρ' (holeOf blk')) field r)) := by
  induction run with
  | @ret ρ v s =>
    intro blk blk' k ρ' P mem hds ht hk agree hhole hcar apart
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨ha, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, -, -, hterm⟩ := shape_other (h.okPair mem) ha
    simp only [← ht] at hterm
    obtain ⟨hd', ht', hz⟩ := hterm
    have hv : ρ' v = ρ v :=
      (term_near (h.okPair mem) hk' agree tin v (by simp [← ht, End.inputs])).symm
    rw [hd', ht', hk', List.drop_left' rfl]
    obtain ⟨fs, hfs⟩ := some_of hhole
    rw [← hv]
    exact link_ret h.objs hfs (apart _ hhole) (apart _ hcar) hcar rfl rfl hz.symm
  | @jump b blk2 ρ s r s' args found rest ih =>
    intro blk blk' k ρ' P mem hds ht hk agree hhole hcar apart
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨ha, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, -, -, hterm⟩ := shape_other (h.okPair mem) ha
    simp only [← ht] at hterm
    obtain ⟨hd', ht'⟩ := hterm
    rw [hd', ht', hk', List.drop_length]
    obtain ⟨blk2', found', mem2⟩ := h.lookup found
    obtain ⟨-, hp2, hc2, hh2, hne2⟩ := shape_params (h.okPair mem2)
    have fit := fits_of h.arity m
    simp only [← ht] at fit
    have tn := term_near (h.okPair mem) hk' agree tin
    have ain : args.map ρ' = args.map ρ :=
      List.map_congr_left fun i hi => (tn i (by simp [← ht, End.inputs, hi])).symm
    refine Run.jump found' ?_
    simp only [hp2, List.map_append, List.map_cons, List.map_nil]
    rw [bind_append2 _ (by simpa using (fit blk2 found).symm)]
    have := ih blk2 blk2' 0 (upd (upd (bind ρ' blk2.params (args.map ρ')) (carriedOf blk2')
        (ρ' (carriedOf blk'))) (holeOf blk2') (ρ' (holeOf blk'))) P mem2 List.drop_zero.symm rfl
      (Nat.zero_le _)
      (by rw [ain]; exact near_above (near_above (near_bind (near_forget agree)) hc2) hh2)
      (by simpa [upd_same] using hhole) (by rw [upd_other _ hne2, upd_same]; exact hcar) apart
    simpa [upd_same, upd_other _ hne2] using this
  | @yes ρ y blk2 s r s' c ya n na holds found rest ih =>
    intro blk blk' k ρ' P mem hds ht hk agree hhole hcar apart
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨ha, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, -, -, hterm⟩ := shape_other (h.okPair mem) ha
    simp only [← ht] at hterm
    obtain ⟨hd', ht'⟩ := hterm
    rw [hd', ht', hk', List.drop_length]
    obtain ⟨blk2', found', mem2⟩ := h.lookup found
    obtain ⟨-, hp2, hc2, hh2, hne2⟩ := shape_params (h.okPair mem2)
    have fit := fits_of h.arity m
    simp only [← ht] at fit
    have tn := term_near (h.okPair mem) hk' agree tin
    have ain : ya.map ρ' = ya.map ρ :=
      List.map_congr_left fun i hi => (tn i (by simp [← ht, End.inputs, hi])).symm
    refine Run.yes (by rwa [← tn c (by simp [← ht, End.inputs])]) found' ?_
    simp only [hp2, List.map_append, List.map_cons, List.map_nil]
    rw [bind_append2 _ (by simpa using (fit.1 blk2 found).symm)]
    have := ih blk2 blk2' 0 (upd (upd (bind ρ' blk2.params (ya.map ρ')) (carriedOf blk2')
        (ρ' (carriedOf blk'))) (holeOf blk2') (ρ' (holeOf blk'))) P mem2 List.drop_zero.symm rfl
      (Nat.zero_le _)
      (by rw [ain]; exact near_above (near_above (near_bind (near_forget agree)) hc2) hh2)
      (by simpa [upd_same] using hhole) (by rw [upd_other _ hne2, upd_same]; exact hcar) apart
    simpa [upd_same, upd_other _ hne2] using this
  | @no ρ n blk2 s r s' c y ya na fails found rest ih =>
    intro blk blk' k ρ' P mem hds ht hk agree hhole hcar apart
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, -, tin⟩ := bounded_block h.bound m
    obtain ⟨ha, hk'⟩ := plain_end hds hk
    obtain ⟨-, -, -, -, -, -, hterm⟩ := shape_other (h.okPair mem) ha
    simp only [← ht] at hterm
    obtain ⟨hd', ht'⟩ := hterm
    rw [hd', ht', hk', List.drop_length]
    obtain ⟨blk2', found', mem2⟩ := h.lookup found
    obtain ⟨-, hp2, hc2, hh2, hne2⟩ := shape_params (h.okPair mem2)
    have fit := fits_of h.arity m
    simp only [← ht] at fit
    have tn := term_near (h.okPair mem) hk' agree tin
    have ain : na.map ρ' = na.map ρ :=
      List.map_congr_left fun i hi => (tn i (by simp [← ht, End.inputs, hi])).symm
    refine Run.no (by rwa [← tn c (by simp [← ht, End.inputs])]) found' ?_
    simp only [hp2, List.map_append, List.map_cons, List.map_nil]
    rw [bind_append2 _ (by simpa using (fit.2 blk2 found).symm)]
    have := ih blk2 blk2' 0 (upd (upd (bind ρ' blk2.params (na.map ρ')) (carriedOf blk2')
        (ρ' (carriedOf blk'))) (holeOf blk2') (ρ' (holeOf blk'))) P mem2 List.drop_zero.symm rfl
      (Nat.zero_le _)
      (by rw [ain]; exact near_above (near_above (near_bind (near_forget agree)) hc2) hh2)
      (by simpa [upd_same] using hhole) (by rw [upd_other _ hne2, upd_same]; exact hcar) apart
    simpa [upd_same, upd_other _ hne2] using this
  | @op o ρ s v s₁ x ds t r s' notCall does rest ih =>
    intro blk blk' k ρ' P mem hds ht hk agree hhole hcar apart
    have ok := h.okPair mem
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, din, -⟩ := bounded_block h.bound m
    obtain ⟨-, -, hc, hh, -⟩ := shape_params ok
    have hk' : k < cut f blk := by
      rcases Nat.lt_or_eq_of_le hk with lt | eq
      · exact lt
      exfalso
      cases ha : arm f blk with
      | some a =>
        obtain ⟨hd, -⟩ := arm_spec ha
        rw [cut_arm ha] at eq
        rw [hd, eq, List.drop_left' rfl] at hds
        simp only [List.cons.injEq, Prod.mk.injEq] at hds
        rw [hds.1.2] at notCall; simp [Op.isCall] at notCall
      | none =>
        simp only [cut, ha] at eq
        rw [eq, List.drop_length] at hds; simp at hds
    obtain ⟨h1, h2, he⟩ := kept ok hk'
    rw [List.drop_eq_getElem_cons h1, List.cons.injEq] at hds
    obtain ⟨hxo, hds1⟩ := hds
    rw [List.drop_eq_getElem_cons h2, he, ← hxo]
    have xin := din (x, o) (by rw [hxo]; exact List.getElem_mem h1)
    have nf := frameless_mem h.frames m (hxo ▸ List.getElem_mem h1)
    have ord := (shape_order ok).1
    rw [← List.take_append_drop k blk.defs, List.drop_eq_getElem_cons h1, ← hxo] at ord
    have reads : ∀ i ∈ o.inputs, ρ i = ρ' i := fun i hi => by
      refine agree i (xin.2 i hi) ?_
      by_cases hl : i ∈ lateOf f
      · rcases ordered_split ord hi hl with m | m
        · simp at m
        · exact .inr m
      · exact .inl hl
    have does' := h.loc _ _ _ _ _ _ nf does reads
    have seen : (blk.defs.take (k + 1)).map (·.1) = (blk.defs.take k).map (·.1) ++ [x] := by
      rw [List.take_add_one, List.getElem?_eq_getElem h1, ← hxo]; simp
    obtain ⟨t0, h0⟩ := s; obtain ⟨t1, h1'⟩ := s₁
    have framed := h.objs.frame _ _ _ _ _ _ _ P nf does'
      (apart_mono apart (run_grows h.objs rest))
    have ux : ∀ y, limit ≤ y → upd ρ' x v y = ρ' y := fun y hy => upd_other _ (by have := xin.1; omega)
    have := ih blk blk' (k + 1) (upd ρ' x v) P mem hds1 ht hk' (seen ▸ near_seen agree)
      (by rw [ux _ hh]; exact hhole) (by rw [ux _ hc]; exact hcar) apart
    rw [ux _ hh, ux _ hc] at this
    exact Run.op notCall framed this
  | @call blk0 ρ s v s₁ x ds t r s' args entry callee rest ihc ihr =>
    intro blk blk' k ρ' P mem hds ht hk agree hhole hcar apart
    have ok := h.okPair mem
    have m := (List.of_mem_zip mem).1
    obtain ⟨-, din, -⟩ := bounded_block h.bound m
    cases ha : arm f blk with
    | none =>
      exfalso
      obtain ⟨-, -, -, -, -, nc, -⟩ := shape_other ok ha
      have : (x, Op.call args) ∈ blk.defs := List.mem_of_mem_drop (hds ▸ List.mem_cons_self ..)
      simpa [Op.isCall] using noCalls_mem nc this
    | some a =>
      obtain ⟨hd, hret⟩ := arm_spec ha
      obtain ⟨-, -, hc, hh, hne, hd', ht', nc, fe, ar, pl, ke, nd, ins, argsOut, hl, hlc⟩ :=
        shape_arm ok ha
      have ord := (shape_order ok).1
      have hk' : k = a.before.length := by
        rw [cut_arm ha] at hk
        rcases Nat.lt_or_eq_of_le hk with lt | eq
        · exfalso
          rw [hd, List.drop_append_of_le_length (by omega), List.drop_eq_getElem_cons lt,
            List.cons_append, List.cons.injEq] at hds
          have := noCalls_mem nc (hds.1 ▸ List.getElem_mem lt)
          simp [Op.isCall] at this
        · exact eq
      have seenEq : (blk.defs.take k).map (·.1) = a.before.map (·.1) := by
        rw [hd, hk', List.take_left' rfl]
      rw [seenEq] at agree
      have ids_tail : ∀ d ∈ a.tail, d.1 ∈ a.ids := fun d md => List.mem_map_of_mem md
      have mem_tail : ∀ d ∈ a.pre ++ a.post, d ∈ a.tail := fun d md => by
        simp only [Arm.tail, List.mem_append, List.mem_cons] at md ⊢
        rcases md with md | md
        · exact .inl md
        · exact .inr (.inr md)
      have tail_defs : ∀ d ∈ a.tail, d ∈ blk.defs := fun d md => by simp [hd, md]
      have nd' := List.nodup_cons.mp nd
      have nd'' := List.nodup_cons.mp nd'.2
      have callIn := din (a.call, .call a.args) (by simp [hd])
      have madeIn := din (a.made, .new a.shape) (by simp [hd])
      rw [hd, hk', List.drop_left' rfl] at hds
      simp only [List.cons.injEq, Prod.mk.injEq, Op.call.injEq] at hds
      obtain ⟨⟨rfl, rfl⟩, rfl⟩ := hds
      rw [Option.some.inj (entry.symm.trans h.head)] at callee ihc
      obtain ⟨t0, h0⟩ := s; obtain ⟨t1, h1⟩ := s₁; obtain ⟨t2, h2⟩ := s'
      cases rest with
      | @op _ _ _ an s₂ _ _ _ _ _ _ does2 rest2 =>
      obtain ⟨hfree, rfl⟩ := (h.objs.new _ _ _ _ _ _).mp does2
      -- The original writes the fields after the call returns.
      have kinds : ∀ d ∈ a.tail, plain a.made a.call d = true ∨ d.2 = .write a.made a.field a.call := by
        intro d md
        simp only [Arm.tail, List.mem_append, List.mem_cons] at md
        rcases md with md | md | md
        · exact .inl (pl d (by simp [md]))
        · exact .inr (by rw [md])
        · exact .inl (pl d (by simp [md]))
      have fresh_tail : ∀ d ∈ a.tail, ∀ y ∈ d.2.inputs, y ∉ a.tail.map (·.1) := by
        intro d md y hy
        simp only [Arm.tail, List.mem_append, List.mem_cons] at md
        rcases md with md | md | md
        · exact ins d (by simp [md]) y hy
        · rw [md] at hy; simp only [Op.inputs, List.mem_cons, List.mem_nil_iff, or_false] at hy
          rcases hy with rfl | rfl
          · exact nd''.1
          · exact fun e => nd'.1 (List.mem_cons_of_mem _ e)
        · exact ins d (by simp [md]) y hy
      obtain ⟨ρe, he, run3⟩ := tail_run h.objs kinds fresh_tail nd''.1 (fun _ _ _ _ => rfl)
        (upd_same _ _ _) rest2
      rw [← ht] at hret
      obtain ⟨hr, hs⟩ := returned_run hret run3
      rw [he _ nd''.1, upd_same] at hr
      simp only [Prod.mk.injEq] at hs
      obtain ⟨rfl, rfl⟩ := hs
      have hr' := hr.symm
      subst hr'
      -- The loop makes the object first.
      have grow0 := run_grows h.objs callee
      have h0n : h0 an = none := by
        cases e : h0 an with
        | none => rfl
        | some _ => exact absurd hfree (grow0 an (by simp [e]))
      have Pn : P an = none := by
        cases e : P an with
        | none => rfl
        | some _ => exact absurd (apart an (by simp [e])) (by simp [put])
      obtain ⟨fsA, hA⟩ := some_of hhole
      have apart1 : Apart P h1 := apart_mono apart fun b hb => put_some hb
      have h0A : h0 (ρ' (holeOf blk')) = none := apart_mono apart1 grow0 _ hhole
      have h0C : h0 (ρ' (carriedOf blk')) = none := apart_mono apart1 grow0 _ hcar
      have below : ∀ y ∈ blk.defs, y.1 < limit := fun y my => (din y my).1
      have madeLow := madeIn.1
      have ρg := upd ρ' a.made an
      rw [hd', ht', hk', List.append_assoc a.before, List.drop_left, List.cons_append]
      refine Run.op (v := an) rfl ((h.objs.new _ _ _ _ _ _).mpr ⟨by rw [join_at h0n, Pn], rfl⟩) ?_
      have sub : ∀ y ∈ (a.pre ++ a.post).map (·.1), y ∈ a.ids := by
        intro y hy
        obtain ⟨d, md, rfl⟩ := List.mem_map.mp hy
        exact ids_tail d (mem_tail d md)
      refine tail_build h.objs pl (fun d md y hy hm => ins d md y hy (sub y hm))
        (fun hm => nd''.1 (sub _ hm)) (ρ₀ := upd ρ' a.made an) (fun _ _ _ _ => rfl) (upd_same _ _ _)
        fun ρe' he' => ?_
      have late := lateOf_arm m ha
      -- What the loop leaves in the environment, at and above `limit`, and of the object.
      have outside : ∀ y, limit ≤ y → ρe' y = ρ' y := fun y hy => by
        rw [he' y fun hm => ?_, upd_other _ (by omega)]
        obtain ⟨d, md, e⟩ := List.mem_map.mp hm
        have := below d (tail_defs d (mem_tail d md)); omega
      have madeE : ρe' a.made = an := by rw [he' _ (fun hm => nd''.1 (sub _ hm)), upd_same]
      have hAn : ρ' (holeOf blk') ≠ an := fun e => hhole (e ▸ Pn)
      refine Run.op (v := 0) rfl ((h.objs.write _ _ _ _ _ _ _ _).mpr ⟨fsA, ?_, rfl⟩) ?_
      · rw [outside _ hh]; simp only [put, hAn, ↓reduceIte]; rw [join_at h0A, hA]
      rw [outside _ hh, madeE, arm_state h0A h0n]
      obtain ⟨first', found', mem0⟩ := h.lookup (find_head h.head)
      obtain ⟨-, hp0, hc0, hh0, hne0⟩ := shape_params (h.okPair mem0)
      refine Run.jump found' ?_
      simp only [hp0, List.map_append, List.map_cons, List.map_nil]
      rw [bind_append2 _ (by simp [ar])]
      have zlow : ∀ y, y < limit → y ∉ a.ids → y ≠ a.made →
          upd ρe' (lastOf blk') 0 y = ρ' y := fun y hy hi hm => by
        rw [upd_other _ (by omega), he' y (fun mm => hi (sub _ mm)), upd_other _ hm]
      have zc : upd ρe' (lastOf blk') 0 (carriedOf blk') = ρ' (carriedOf blk') := by
        rw [upd_other _ hlc.symm, outside _ hc]
      have zm : upd ρe' (lastOf blk') 0 a.made = an := by rw [upd_other _ (by omega), madeE]
      have callSplit : blk.defs = a.before ++ (a.call, .call a.args) :: ((a.made, .new a.shape) :: a.tail) := hd
      have zargs : a.args.map (upd ρe' (lastOf blk') 0) = a.args.map ρ := List.map_congr_left fun y hy => by
        have yo := argsOut y hy
        have yl := callIn.2 y (by simpa [Op.inputs] using hy)
        rw [zlow y yl (fun mm => yo (List.mem_cons_of_mem _ mm)) (fun e => yo (by simp [e]))]
        refine (agree y yl ?_).symm
        by_cases hl : y ∈ lateOf f
        · have o2 := ord; rw [callSplit] at o2
          rcases ordered_split o2 (by simpa [Op.inputs] using hy) hl with mm | mm
          · simp at mm
          · exact .inr mm
        · exact .inl hl
      rw [zc, zm, zargs]
      have base : Near limit (lateOf f) [] ρ (upd ρe' (lastOf blk') 0) := fun y hy hs => by
        have hl : y ∉ lateOf f := by simpa using hs
        rw [zlow y hy (fun mm => hl (late y (List.mem_cons_of_mem _ mm)))
          (fun e => hl (late y (by simp [e])))]
        exact agree y hy (.inl hl)
      have apart2 : Apart (put (put P an (writes (upd ρ' a.made an) (a.pre ++ a.post) (init a.shape)))
          (ρ' (holeOf blk')) (setField fsA field an)) h1 := fun b hb => by
        simp only [put] at hb
        split at hb
        · subst_vars; exact apart1 _ hhole
        · split at hb
          · subst_vars; exact hfree
          · exact apart1 b hb
      have key := ihc first first' 0 _ _ mem0 List.drop_zero.symm rfl (Nat.zero_le _)
        (near_above (near_above (near_bind base) hc0) hh0)
        (by rw [upd_same]; exact put_some put_self) (by rw [upd_other _ hne0, upd_same]; exact put_some (put_some hcar))
        apart2
      rw [upd_same, upd_other _ hne0, upd_same, List.drop_zero, arm_result hA Pn hcar,
        arm_heap hA Pn hfree] at key
      -- The original's fields are the loop's with the call's result in the open field.
      have congr : ∀ d ∈ a.pre ++ a.post, ∀ y ∈ d.2.inputs,
          upd (upd ρ a.call v) a.made an y = upd ρ' a.made an y := by
        intro d md y hy
        by_cases ym : y = a.made
        · subst ym; simp [upd_same]
        rw [upd_other _ ym, upd_other _ ym]
        have yc : y ≠ a.call := (plain_inputs (pl d md) hy).resolve_left ym
        rw [upd_other _ yc]
        have yl := (din d (tail_defs d (mem_tail d md))).2 y hy
        refine agree y yl ?_
        by_cases hl : y ∈ lateOf f
        · rcases tail_reads hd ord md hy hl with mm | mm | mm | mm
          · exact .inr mm
          · exact absurd mm yc
          · exact absurd mm ym
          · exact absurd mm (ins d md y hy)
        · exact .inl hl
      have fields : writes (upd (upd ρ a.call v) a.made an) a.tail (init a.shape) =
          setField (writes (upd ρ' a.made an) (a.pre ++ a.post) (init a.shape)) field v := by
        have cm : a.call ≠ a.made := fun e => nd'.1 (by simp [e])
        rw [Arm.tail, writes_append, fe]
        change writes _ a.post (setField _ field (upd (upd ρ a.call v) a.made an a.call)) = _
        rw [writes_keeps ke, upd_other _ cm, upd_same, ← writes_append, writes_congr congr]
      rw [fields]; exact key


/-- A function the checker accepts returns what the original returns, for every semantics
in which operations do to objects what `Objects` says and read only their inputs. The heap
it leaves is the original's with one more object, the holder, at any address the original
leaves free. -/
theorem accepted_returns (objs : Objects init step) (loc : Local step)
    (h : accepts limit field f g = true) (ret : Returns f step args (t, h₀) r (t', h'))
    (room : h' a = none) :
    ∃ fs, Returns g step args (t, h₀) r (t', join h' (put (fun _ => none) a fs)) := by
  obtain ⟨first, head, len, run⟩ := ret
  cases f with
  | nil => simp at head
  | cons first0 fs =>
  cases g with
  | nil => simp [accepts] at h
  | cons entry rest =>
  simp only [List.head?_cons, Option.some.injEq] at head
  subst head
  rw [accepts] at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', List.any_eq_false, beq_iff_eq,
    decide_eq_true_eq, List.all_eq_true] at h
  obtain ⟨⟨⟨⟨-, bound⟩, arity⟩, frames⟩, ⟨⟨⟨⟨⟨fresh, nodup⟩, elen⟩, eabove⟩, shape⟩, rlen⟩, ok⟩ := h
  split at shape
  next o k0 b jargs hdefs hterm =>
    simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq, Bool.not_eq_true'] at shape
    obtain ⟨⟨⟨⟨oabove, rfl⟩, rfl⟩, onot⟩, -⟩ := shape
    replace onot : o ∉ entry.params := by simpa using onot
    have hs : Setting init step (first0 :: fs) rest (entry :: rest) first0 entry limit field :=
      ⟨objs, loc, rfl, rfl, rlen, ok, fun blk m e => fresh blk m e, bound, arity, frames⟩
    obtain ⟨first', found', mem0⟩ := hs.lookup (find_head (f := first0 :: fs) rfl)
    obtain ⟨-, hp0, hc0, hh0, hne0⟩ := shape_params (hs.okPair mem0)
    have h0a : h₀ a = none := apart_mono (x := put (fun _ => none) a (init 0))
      (fun b hb => by simp only [put] at hb; split at hb <;> simp_all) (run_grows objs run) a put_self
    refine ⟨setField (init k0) field r, entry, rfl, by omega, ?_⟩
    rw [hdefs, hterm]
    refine Run.op (v := a) rfl ((objs.new _ _ _ _ _ _).mpr ⟨h0a, rfl⟩) (Run.jump found' ?_)
    have reads : entry.params.map (upd (bind (fun _ => 0) entry.params args) o a) = args := by
      rw [List.map_congr_left fun x m => upd_other _ (fun e => onot (by rw [← e]; exact m))]
      exact bind_reads _ nodup (by omega)
    simp only [hp0, List.map_append, List.map_cons, List.map_nil, upd_same]
    rw [reads, bind_append2 _ (by omega)]
    have holder : put h₀ a (init k0) = join h₀ (put (fun _ => none) a (init k0)) := by
      funext b; simp only [put, join]; split <;> simp_all
    rw [holder]
    have := simulate hs run first0 first' 0
      (upd (upd (bind (upd (bind (fun _ => 0) entry.params args) o a) first0.params args)
        (carriedOf first') a) (holeOf first') a) (put (fun _ => none) a (init k0)) mem0
      List.drop_zero.symm rfl (Nat.zero_le _)
      (near_of (agree_upd_above (agree_upd_above (agree_bind
        (agree_upd_above (agree_bind_above (vs := args) _ eabove) oabove)) hc0) hh0))
      (by rw [upd_same]; exact put_self) (by rw [upd_other _ hne0, upd_same]; exact put_self)
      (fun b hb => by simp only [put] at hb; split at hb <;> simp_all)
    rw [upd_same, upd_other _ hne0, upd_same, List.drop_zero] at this
    have last : setAt (put (fun _ => none) a (init k0)) a field r =
        put (fun _ => none) a (setField (init k0) field r) := by
      funext b; simp only [setAt, put]; split <;> simp_all
    rw [last] at this
    simpa [fieldAt, put, setField] using this
  next => simp at shape

end constructions
