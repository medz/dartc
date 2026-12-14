/-
Check index facts at every block entry against all incoming MIR edges.
Use the signed interpretation of an int. A successful byte allocation
has a nonnegative length below 2^62. No other integer is assumed small.
-/
import dartc.optimize.blocks

namespace bounds

open mir

inductive Test where
  | lo | hi | lt
  deriving DecidableEq, Repr

abbrev Claims := List (Nat × Test)
abbrev Defs := List (Nat × Op)

structure Size where
  len : Nat
  last : Option Nat
  deriving Repr

def holds (n w : Word) : Test → Prop
  | .lo => 0 ≤ w.toInt
  | .hi => w.toInt < 2^62
  | .lt => w.toInt < n.toInt

def TrueOf (n : Word) (ρ : Env) (xs : Claims) : Prop :=
  ∀ x k, (x,k) ∈ xs → holds n (ρ x) k

def Fixed (s : Size) (n : Word) (ρ : Env) : Prop :=
  ρ s.len = n ∧ ∀ p, s.last = some p → ρ p + 1 = n

/-- Equations in the environment on reaching a transfer. SSA verification
ensures each operand still denotes the value used at its definition. -/
def Eqn (ρ : Env) (x : Nat) : Op → Prop
  | .lit v => ρ x = v
  | .add a b => ρ x = ρ a + ρ b
  | .other 0 [a,b] => (ρ x ≠ 0 ↔ (ρ a).toInt < (ρ b).toInt)
  | .other 4 [a,b] => (ρ x ≠ 0 ↔ ρ a = ρ b)
  | .other 32 [l] => 0 ≤ (ρ l).toInt ∧ (ρ l).toInt < 2^62
  | _ => True

def Equations (ρ : Env) (ds : Defs) : Prop :=
  ∀ x o, (x,o) ∈ ds → Eqn ρ x o

def add (xs : Claims) (x : Nat) (k : Test) (whenTrue : Bool) : Claims :=
  if whenTrue then (x,k) :: xs else xs

theorem TrueOf.add (h : TrueOf n ρ xs) (ok : t = true → holds n (ρ x) k) :
    TrueOf n ρ (add xs x k t) := by
  intro y j mem
  unfold bounds.add at mem
  split at mem
  · rename_i ht
    rcases List.mem_cons.mp mem with e | m
    · cases e; exact ok ht
    exact h _ _ m
  exact h _ _ mem

def safe (xs : Claims) (x : Nat) : Bool :=
  decide ((x,.lo) ∈ xs ∧ (x,.hi) ∈ xs)

theorem safe_sum (a b : Word) (ha : 0 ≤ a.toInt ∧ a.toInt < 2^62)
    (hb : 0 ≤ b.toInt ∧ b.toInt < 2^62) : 0 ≤ (a+b).toInt := by
  rw [BitVec.toInt_add_of_not_saddOverflow]
  · omega
  · simp [BitVec.saddOverflow]; omega

theorem predecessor (w : Word) (lo : 0 ≤ (w+1).toInt) (hi : (w+1).toInt < 2^62) :
    w.toInt < 2^62 := by
  rw [← BitVec.add_sub_cancel w 1]
  generalize w+1 = u at *
  rw [BitVec.toInt_sub_of_not_ssubOverflow]
  · simp; omega
  · simp [BitVec.ssubOverflow]; omega

theorem following (w : Word) (hi : w.toInt < 2^62) :
    w.toInt < (w+1).toInt := by
  rw [BitVec.toInt_add_of_not_saddOverflow]
  · simp; omega
  · have := BitVec.le_toInt w
    simp [BitVec.saddOverflow]; omega

def learn (s : Size) (xs : Claims) (d : Nat × Op) : Claims :=
  let (x, o) := d
  match o with
  | .lit w => add (add xs x .lo (0 ≤ w.toInt)) x .hi (w.toInt < 2^62)
  | .add a b => add xs x .lo (safe xs a && safe xs b)
  | .other 32 [l] =>
    if l = s.len then
      let ys := (l,.lo) :: (l,.hi) :: xs
      match s.last with
      | some p => (p,.hi) :: ys
      | none => ys
    else xs
  | _ => xs

theorem TrueOf.safe (h : TrueOf n ρ xs) (ok : safe xs x = true) :
    0 ≤ (ρ x).toInt ∧ (ρ x).toInt < 2^62 :=
  ⟨h x .lo (of_decide_eq_true ok).1, h x .hi (of_decide_eq_true ok).2⟩

theorem learn_sound (fix : Fixed s n ρ) (h : TrueOf n ρ xs)
    (eq : Eqn ρ x o) : TrueOf n ρ (learn s xs (x,o)) := by
  simp only [learn]
  split
  · rename_i w
    change ρ x = w at eq
    exact (h.add (by rw [eq]; exact of_decide_eq_true)).add
      (by rw [eq]; exact of_decide_eq_true)
  · change ρ x = _ at eq
    apply h.add
    intro g
    rw [eq]
    exact safe_sum _ _ (h.safe (Bool.and_eq_true_iff.mp g).1) (h.safe (Bool.and_eq_true_iff.mp g).2)
  · rename_i l
    split
    · rename_i e
      have g : TrueOf n ρ ((l,.lo) :: (l,.hi) :: xs) :=
        (h.add (x := l) (k := .hi) (t := true) (fun _ => eq.2)).add
          (x := l) (k := .lo) (t := true) (fun _ => eq.1)
      split
      · rename_i p hp
        apply g.add (x := p) (k := .hi) (t := true)
        intro _
        have hl : ρ l = ρ p + 1 := by rw [e, fix.1, fix.2 p hp]
        rw [show Eqn ρ x (.other 32 [l]) =
          (0 ≤ (ρ l).toInt ∧ (ρ l).toInt < 2^62) from rfl, hl] at eq
        exact predecessor _ eq.1 eq.2
      exact g
    exact h
  · exact h

def exitFacts (s : Size) (ds : Defs) (xs : Claims) : Claims :=
  ds.foldl (learn s) (xs.filter fun c => decide (c.1 ∉ ds.map Prod.fst))

def Defines (ds : Defs) (entry exit : Env) : Prop :=
  Equations exit ds ∧ ∀ x, x ∉ ds.map Prod.fst → exit x = entry x

theorem exit_sound (fix : Fixed s n ρ) (h : TrueOf n before xs)
    (eval : Defines ds before ρ) : TrueOf n ρ (exitFacts s ds xs) := by
  have fold (ys : Claims) (rows : Defs) (good : TrueOf n ρ ys)
      (eq : Equations ρ rows) : TrueOf n ρ (rows.foldl (learn s) ys) := by
    induction rows generalizing ys with
    | nil => exact good
    | cons d rest ih =>
      rcases d with ⟨x,o⟩
      exact ih _ (learn_sound fix good (eq x o (by simp))) (fun i op m => eq i op (by simp [m]))
  apply fold _ _ _ eval.1
  intro x k m
  simp only [List.mem_filter, decide_eq_true_eq] at m
  rw [eval.2 x m.2]
  exact h _ _ m.1

def literal (ds : Defs) (x : Nat) (w : Word) := decide ((x, Op.lit w) ∈ ds)

theorem lit (e : Equations ρ ds) (h : literal ds x w = true) : ρ x = w :=
  e x (.lit w) (of_decide_eq_true h)

def less (ds : Defs) (v : Nat) : Option (Nat × Nat) :=
  ds.findSome? fun d =>
    match d.2 with
    | .other 0 [a,b] => if d.1 == v then some (a,b) else none
    | _ => none

theorem cmp (e : Equations ρ ds) (h : less ds c = some (a,b)) :
    ρ c ≠ 0 ↔ (ρ a).toInt < (ρ b).toInt := by
  obtain ⟨⟨x,o⟩,mem,found⟩ := List.exists_of_findSome?_eq_some h
  dsimp only at found
  split at found
  · split at found
    · rename_i eq
      cases found
      rw [← beq_iff_eq.mp eq]
      exact e x (.other 0 [_,_]) mem
    contradiction
  contradiction

def assumeEdge (s : Size) (ds : Defs) (xs : Claims) (c : Nat) (yes : Bool) : Claims :=
  match less ds c with
  | none => xs
  | some (a,b) =>
    if yes then
      if b = s.len then (a,.lt) :: add xs a .hi (decide ((b,.hi) ∈ xs)) else xs
    else
      let ys := add xs a .lo (literal ds b 0)
      if s.last = some a ∧ (a,.hi) ∈ xs then (b,.lt) :: (b,.hi) :: ys else ys

theorem assume_sound (fix : Fixed s n ρ) (e : Equations ρ ds)
    (h : TrueOf n ρ xs) (p : yes = true ↔ ρ c ≠ 0) :
    TrueOf n ρ (assumeEdge s ds xs c yes) := by
  unfold assumeEdge
  split
  · exact h
  · rename_i a b hc
    have cond := p.trans (cmp e hc)
    split
    · rename_i yes
      have ab := cond.mp yes
      split
      · rename_i bs
        apply TrueOf.add (x := a) (k := .lt) (t := true)
        · apply h.add
          intro gate
          exact Int.lt_trans ab (h b .hi (of_decide_eq_true gate))
        · intro _
          rw [bs,fix.1] at ab
          exact ab
      exact h
    · rename_i no
      have ab := Int.le_of_not_gt (mt cond.mpr no)
      have g : TrueOf n ρ (add xs a .lo (literal ds b 0)) := by
        apply h.add
        intro z
        rw [lit e z] at ab
        simpa [holds] using ab
      split
      · rename_i as
        have hi : (ρ a).toInt < 2^62 := h a .hi as.2
        have an := following (ρ a) hi
        rw [fix.2 _ as.1] at an
        exact (g.add (x := b) (k := .hi) (t := true) (fun _ => Int.lt_of_le_of_lt ab hi)).add
          (x := b) (k := .lt) (t := true) (fun _ => Int.lt_of_le_of_lt ab an)
      exact g

-- Follow an equality-to-zero chain backwards in definition order.
def pick (ρ : Env) : End → End
  | .branch c y ya n na => if ρ c = 0 then .jump n na else .jump y ya
  | t => t

def strip (ds : Defs) (t : End) (d : Nat × Op) : End :=
  match t, d with
  | .branch c y ya b ba, (v, .other 4 [x,z]) =>
    if v == c && literal ds z 0 then .branch x b ba y ya else t
  | _, _ => t

def normalize (ds : Defs) (t : End) : End := ds.reverse.foldl (strip ds) t

theorem normalize_sound (e : Equations ρ ds) :
    pick ρ (normalize ds t) = pick ρ t := by
  have stripOne (t : End) (d : Nat × Op) (m : d ∈ ds) : pick ρ (strip ds t d) = pick ρ t := by
    unfold strip
    split
    · rename_i c y ya b ba v x z
      split
      · rename_i g
        have ⟨vc, zero⟩ := Bool.and_eq_true_iff.mp g
        have eq : ρ v ≠ 0 ↔ ρ x = ρ z := e v (.other 4 [x,z]) m
        rw [lit e zero, beq_iff_eq.mp vc] at eq
        by_cases h : ρ c = 0
        · simp only [pick, mt eq.mpr (fun ne => ne h), h, ↓reduceIte]
        · simp only [pick, eq.mp h, h, ↓reduceIte]
      rfl
    rfl
  unfold normalize
  generalize h : ds.reverse = rows
  have sub : ∀ d ∈ rows, d ∈ ds := by simp [← h]
  clear h
  induction rows generalizing t with
  | nil => rfl
  | cons d rest ih =>
    rw [List.foldl_cons, ih (fun v m => sub v (by simp [m])), stripOne _ _ (sub d (by simp))]

def simplify (s : Size) (ds : Defs) (xs : Claims) (t : End) : End :=
  match t with
  | .branch c y ya b ba =>
    match less ds c with
    | some (a,j) =>
      if (a,.lo) ∈ xs ∧ literal ds j 0 then .jump b ba
      else if (a,.lt) ∈ xs ∧ j = s.len then .jump y ya
      else t
    | none => t
  | _ => t

theorem simplify_sound (fix : Fixed s n ρ) (h : TrueOf n ρ xs) (e : Equations ρ ds) :
    pick ρ (simplify s ds xs t) = pick ρ t := by
  unfold simplify
  split
  · rename_i c y ya b ba
    split
    · rename_i a j found
      have test := cmp e found
      split
      · rename_i g
        have lo : 0 ≤ (ρ a).toInt := h _ _ g.1
        rw [lit e g.2] at test
        have z : ρ c = 0 := Classical.byContradiction fun gt =>
          (Int.not_lt.mpr lo) (by simpa using test.mp gt)
        simp [pick,z]
      split
      · rename_i g
        have lt : (ρ a).toInt < n.toInt := h _ _ g.1
        rw [g.2,fix.1] at test
        simp only [pick, test.mpr lt, ↓reduceIte]
      rfl
    rfl
  rfl

-- Rebind simultaneously. A block parameter reads the incoming argument's
-- facts, even when that argument itself names another parameter.
def source (x : Nat) : List Nat → List Nat → Nat
  | p :: ps, a :: args => if x ∈ ps then source x ps args else if x = p then a else x
  | _, _ => x


theorem source_sound (ρ : Env) (len : ps.length = args.length) :
    mir.bind ρ ps (args.map ρ) x = ρ (source x ps args) := by
  have aux (init : Env) (agree : x ∉ ps → init x = ρ x) :
      mir.bind init ps (args.map ρ) x = ρ (source x ps args) := by
    induction ps generalizing init args with
    | nil => exact agree (by simp)
    | cons p ps ih =>
      cases args with
      | nil => contradiction
      | cons a rest =>
        have ll := Nat.succ.inj len
        simp only [List.map_cons, mir.bind, source]
        split
        · rename_i hx
          exact ih ll _ (fun hn => False.elim (hn hx))
        rename_i hx
        rw [bind_absent _ hx,upd]
        split
        · rfl
        · rename_i hp; exact agree (by simp [hp,hx])
  exact aux _ (fun _ => rfl)

abbrev Table := List (Nat × Claims)

def entry (tab : Table) (id : Nat) : Claims := (tab.lookup id).getD []

def admits (f : Fn) (tab : Table) (xs : Claims) (dst : Nat) (args : List Nat) : Bool :=
  match find f dst with
  | some b => b.params.length == args.length &&
    (entry tab dst).all fun (x,k) => decide ((source x b.params args,k) ∈ xs)
  | none => false

theorem pass (ad : admits f tab xs dst args = true) (h : TrueOf n ρ xs)
    (found : find f dst = some b) :
    TrueOf n (mir.bind ρ b.params (args.map ρ)) (entry tab dst) := by
  simp only [admits, found, Bool.and_eq_true, beq_iff_eq, List.all_eq_true,
    decide_eq_true_eq] at ad
  intro x k m
  rw [source_sound ρ ad.1]
  exact h _ _ (ad.2 (x,k) m)

def edges (s : Size) (f : Fn) (tab : Table) (ds : Defs) (xs : Claims) : End → Bool
  | .ret _ => true
  | .jump b args => admits f tab xs b args
  | .branch c y ya b ba =>
    admits f tab (assumeEdge s ds xs c true) y ya &&
    admits f tab (assumeEdge s ds xs c false) b ba

theorem edge_sound (ad : edges s f tab ds xs t = true) (fix : Fixed s n ρ)
    (e : Equations ρ ds) (h : TrueOf n ρ xs) (go : pick ρ t = .jump dst args)
    (found : find f dst = some b) :
    TrueOf n (mir.bind ρ b.params (args.map ρ)) (entry tab dst) := by
  cases t with
  | ret => contradiction
  | jump => cases go; exact pass ad h found
  | branch c y ya j ja =>
    simp only [pick] at go
    have ⟨yes,no⟩ := Bool.and_eq_true_iff.mp ad
    split at go
    · rename_i z; cases go
      exact pass no (assume_sound fix e h (by simp only [z, ne_eq]; simp)) found
    rename_i nz; cases go
    exact pass yes (assume_sound fix e h (⟨fun _ => nz, fun _ => rfl⟩)) found

def post (s : Size) (tab : Table) (b : Block) :=
  exitFacts s b.defs (entry tab b.id)

def computed (s : Size) (tab : Table) (b : Block) :=
  simplify s b.defs (post s tab b) (normalize b.defs b.term)

def pureTest : Op → Bool
  | .lit _ | .other 0 [_,_] | .other 4 [_,_] => true
  | _ => false

/-- The only missing definitions may be pure tests whose results have
no remaining use. The MIR verifier checks dominance of all retained uses. -/
def kept (s : Size) (tab : Table) (target : Fn) (b : Block) : Bool :=
  match find target b.id with
  | none => true
  | some a =>
    decide (a.params = b.params ∧ a.term = computed s tab b ∧
      a.defs = b.defs.filter (fun d => decide (d.1 ∈ a.defs.map Prod.fst))) &&
    b.defs.all fun d => pureTest d.2 || decide (d.1 ∈ a.defs.map Prod.fst)

def validSize (s : Size) (b : Block) : Bool :=
  decide (s.len ∈ b.params ++ b.defs.map Prod.fst) &&
  match s.last with
  | none => true
  | some p => b.defs.any fun (id,o) =>
    match o with
    | .add a j => id == s.len && a == p && literal b.defs j 1
    | _ => false

theorem size_sound (ok : validSize s b = true) (e : Equations ρ b.defs) :
    Fixed s (ρ s.len) ρ := by
  refine ⟨rfl, ?_⟩
  intro p hp
  simp only [validSize, hp, Bool.and_eq_true, List.any_eq_true] at ok
  obtain ⟨⟨x,o⟩,m,g⟩ := ok.2
  dsimp only at g
  split at g
  · rename_i a j
    simp only [Bool.and_eq_true, beq_iff_eq] at g
    have v : ρ x = ρ a + ρ j := e x (.add a j) m
    rw [g.1.1, g.1.2, lit e g.2] at v
    exact v.symm
  contradiction

def closed (f : Fn) (t : End) : Bool :=
  match t with
  | .ret _ => true
  | .jump b _ => (find f b).isSome
  | .branch _ y _ n _ => (find f y).isSome && (find f n).isSome

def shape (f : Fn) : Bool :=
  decide ((defined f).Nodup ∧ (f.map Block.id).Nodup) && arities f &&
    f.all (fun b => closed f b.term)

/-- A non-entry block can write neither the length nor its predecessor.
No other value has to be loop invariant. -/
def stable (s : Size) (b : Block) : Bool :=
  (b.params ++ b.defs.map Prod.fst).all fun x =>
    x != s.len && s.last != some x

def once (f : Fn) (s : Size) : Bool :=
  f.tail.all (stable s) && f.all fun b =>
    match b.term, f.head? with
    | .branch _ y _ n _, some a => y != a.id && n != a.id
    | .jump j _, some a => j != a.id
    | _, _ => true

def check (s : Size) (tab : Table) (f target : Fn) : Bool :=
  shape f && shape target && once f s &&
  (match f.head?, target.head? with
  | some b, some a => validSize s b && b.id == a.id && (entry tab b.id).isEmpty
  | _, _ => false) &&
  target.all (fun a => (find f a.id).isSome) &&
  f.all (fun b => edges s f tab b.defs (post s tab b) (normalize b.defs b.term) &&
                    kept s tab target b)

theorem checked (ok : check s tab f target = true) (src : b ∈ f)
    (fix : Fixed s n ρ) (h : TrueOf n before (entry tab b.id))
    (eval : Defines b.defs before ρ) :
    (∀ dst args next, pick ρ b.term = .jump dst args → find f dst = some next →
      TrueOf n (mir.bind ρ next.params (args.map ρ)) (entry tab dst)) ∧
    (∀ a, find target b.id = some a →
      a.params = b.params ∧ pick ρ a.term = pick ρ b.term ∧
      a.defs = b.defs.filter (fun d => decide (d.1 ∈ a.defs.map Prod.fst)) ∧
      ∀ d ∈ b.defs, d.1 ∉ a.defs.map Prod.fst → pureTest d.2) := by
  have ⟨edgesOk,same⟩ := Bool.and_eq_true_iff.mp
    (List.all_eq_true.mp (Bool.and_eq_true_iff.mp ok).2 b src)
  have good : TrueOf n ρ (post s tab b) := exit_sound fix h eval
  constructor
  · intro dst args next go found
    exact edge_sound edgesOk fix eval.1 good ((normalize_sound eval.1).trans go) found
  intro a found
  simp only [kept, found, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    Bool.or_eq_true] at same
  refine ⟨same.1.1, ?_, same.1.2.2, fun d m no => (same.2 d m).resolve_right no⟩
  rw [same.1.2.1, computed, simplify_sound fix good eval.1, normalize_sound eval.1]

theorem initial (ok : check s tab f target = true) (src : f.head? = some b)
    (e : Equations ρ b.defs) (before : Env) :
    Fixed s (ρ s.len) ρ ∧ TrueOf (ρ s.len) before (entry tab b.id) := by
  simp only [check,src,Bool.and_eq_true] at ok
  have g := ok.1.1.2
  cases ht : target.head? with
  | none => simp [ht] at g
  | some a =>
    simp only [ht,Bool.and_eq_true, List.isEmpty_iff] at g
    refine ⟨size_sound g.1.1 e, ?_⟩
    simp [TrueOf,g.2]

theorem fixed_step (ok : stable s b = true) (fixed : Fixed s n ρ)
    (eval : Defines b.defs (mir.bind ρ b.params args) σ) : Fixed s n σ := by
  have same (x : Nat) (hx : x = s.len ∨ s.last = some x) : σ x = ρ x := by
    have free : x ∉ b.params ++ b.defs.map Prod.fst := by
      intro m
      have checks := Bool.and_eq_true_iff.mp (List.all_eq_true.mp ok x m)
      exact hx.elim (bne_iff_ne.mp checks.1) (bne_iff_ne.mp checks.2)
    rw [eval.2 _ (fun m => free (List.mem_append_right _ m)),
      bind_absent _ (fun m => free (List.mem_append_left _ m))]
  exact ⟨(same _ (.inl rfl)).trans fixed.1,
    fun p m => by rw [same _ (.inr m), fixed.2 _ m]⟩

-- Count all missing block entries or as-yet unremoved fact bits.
-- A first arrival costs more than any intersection. At equal capacity,
-- taking a block without a new arrival removes it from the pending set.
def potential (limit : Nat) : Option Claims → Nat
  | none => limit + 1
  | some xs => xs.length

theorem firstArrival (fits : xs.length ≤ limit) :
    potential limit (some xs) < potential limit none := Nat.lt_succ_of_le fits

theorem intersection {xs ys : Claims} (gone : ¬ (∀ x ∈ xs, x ∈ ys)) :
    potential limit (some (xs.filter (fun x => decide (x ∈ ys)))) <
      potential limit (some xs) := by
  have less := List.length_filter_le (fun x => decide (x ∈ ys)) xs
  apply Nat.lt_of_le_of_ne less
  intro eq
  have same := List.length_filter_eq_length_iff.mp eq
  exact gone (fun x m => of_decide_eq_true (same x m))

end bounds
