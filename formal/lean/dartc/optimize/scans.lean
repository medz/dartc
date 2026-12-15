/-
A byte run may replace only the nonzero path of a checked loop.
Reconstruct that path from MIR. Symbolic evaluation must recover each
incoming parameter, except for an increment of exactly one on the index.
-/
import dartc.optimize.bytes
import dartc.optimize.bounds

namespace scan

open mir bounds

inductive Expr where
  | input (x : Nat)
  | one
  | sum (x y : Expr)
  deriving DecidableEq

def value (ρ : Env) : Expr → Word
  | .input x => ρ x
  | .one => 1
  | .sum a b => value ρ a + value ρ b

abbrev Symbols := Nat → Expr

def agrees (ρ : Env) (syms : Symbols) (σ : Env) : Prop := ∀ x, σ x = value ρ (syms x)

def rebind (syms : Symbols) (ps args : List Nat) : Symbols :=
  fun x => syms (source x ps args)

def write (syms : Symbols) (x : Nat) (v : Expr) : Symbols :=
  fun y => if y = x then v else syms y

def run (syms : Symbols) : Defs → Option Symbols
  | [] => some syms
  | (x,.lit v) :: ds => if v == 1 then run (write syms x .one) ds else none
  | (x,.add a b) :: ds => run (write syms x (.sum (syms a) (syms b))) ds
  | _ => none

inductive Pure : Env → Defs → Env → Prop where
  | done : Pure ρ [] ρ
  | lit : Pure (upd ρ x v) ds σ → Pure ρ ((x,.lit v) :: ds) σ
  | add : Pure (upd ρ x (ρ a + ρ b)) ds σ → Pure ρ ((x,.add a b) :: ds) σ

theorem insert (h : agrees ρ syms σ) (v : Expr) (g : v' = value ρ v) :
    agrees ρ (write syms x v) (upd σ x v') := by
  intro y
  simp only [upd,write]
  split
  · exact g
  exact h y

theorem pure_run (h : agrees ρ syms σ) (ok : run syms ds = some finalState) :
    ∃ τ, Pure σ ds τ ∧ agrees ρ finalState τ := by
  induction ds generalizing syms σ with
  | nil => cases ok; exact ⟨σ,.done,h⟩
  | cons d ds ih =>
    rcases d with ⟨x,o⟩
    cases o <;> simp only [run] at ok <;> try contradiction
    · split at ok
      · rename_i eq
        obtain ⟨τ,steps,eqs⟩ := ih (insert h .one (beq_iff_eq.mp eq)) ok
        exact ⟨τ,.lit steps,eqs⟩
      contradiction
    · rename_i a b
      obtain ⟨τ,steps,eqs⟩ := ih (insert (v' := σ a + σ b) h (.sum (syms a) (syms b))
        (by simp only [value,h a,h b])) ok
      exact ⟨τ,.add steps,eqs⟩

structure Loop where
  header : Nat
  read : Nat
  index : Nat
  array : Nat
  start : Nat
  bits : Bool

def expected (l : Loop) (x : Nat) : Expr :=
  if x = l.index then .sum (.input x) .one else .input x

-- A simple path visits at most one block per function block id.
def reach (f : Fn) (goal : Nat) (syms : Symbols) (dst : Nat) (args : List Nat) :
    Nat → Option Symbols
  | 0 => none
  | count+1 =>
    match find f dst with
    | none => none
    | some b =>
      let inputs := rebind syms b.params args
      if b.params.length ≠ args.length then none else
      if dst = goal then some inputs else
      match b.term, run inputs b.defs with
      | .jump n ns, some out => reach f goal out n ns count
      | _, _ => none

def path (f : Fn) (l : Loop) (syms : Symbols) (dst : Nat) (args : List Nat)
    (count : Nat) : Bool :=
  match reach f l.header syms dst args count, find f l.header with
  | some inputs, some b => b.params.all (fun x => decide (inputs x = expected l x))
  | _, _ => false

inductive ToHeader (f : Fn) (head : Nat) :
    Env → Nat → List Nat → Block → Env → Prop where
  | arrive : find f head = some b →
      ToHeader f head ρ head args b (mir.bind ρ b.params (args.map ρ))
  | jump : find f dst = some b → b.term = .jump next xs →
      Pure (mir.bind ρ b.params (args.map ρ)) b.defs σ →
      ToHeader f head σ next xs h τ → ToHeader f head ρ dst args h τ

theorem reached (ok : reach f goal syms dst args count = some terms) (h : agrees ρ syms σ) :
    ∃ head τ, ToHeader f goal σ dst args head τ ∧ find f goal = some head ∧
      agrees ρ terms τ := by
  induction count generalizing syms dst args σ with
  | zero => contradiction
  | succ k ih =>
    rw [reach] at ok
    split at ok
    · contradiction
    rename_i b found
    dsimp only at ok
    split at ok
    · contradiction
    rename_i size
    have init : agrees ρ (rebind syms b.params args) (mir.bind σ b.params (args.map σ)) := by
      intro x
      rw [source_sound σ (by omega)]
      exact h _
    split at ok
    · rename_i test
      subst dst
      cases ok
      exact ⟨b, _, .arrive found, found, init⟩
    split at ok
    · rename_i next xs out jump ran
      obtain ⟨τ,steps,eqs⟩ := pure_run init ran
      obtain ⟨head,finalState,more,atHead,vals⟩ := ih ok eqs
      exact ⟨head,finalState,.jump found jump steps more,atHead,vals⟩
    contradiction

theorem path_sound (ok : path f l syms dst args count = true) (h : agrees ρ syms σ) :
    ∃ head τ, ToHeader f l.header σ dst args head τ ∧ find f l.header = some head ∧
      ∀ x ∈ head.params, τ x = if x = l.index then ρ x + 1 else ρ x := by
  unfold path at ok
  split at ok
  · rename_i inputs b done atHead
    obtain ⟨head,τ,steps,found,eqs⟩ := reached done h
    rw [atHead] at found
    cases found
    refine ⟨_,τ,steps,atHead,?_⟩
    intro x m
    rw [eqs x,of_decide_eq_true (List.all_eq_true.mp ok x m)]
    unfold expected
    split <;> rfl
  contradiction

def successors : End → List Nat
  | .branch _ y _ n _ => [y,n]
  | .jump b _ => [b]
  | .ret _ => []

def sole (f : Fn) (prev dst : Nat) : Bool :=
  (f.flatMap (fun b => (successors b.term).map fun j => (b.id,j))).filter
    (fun edge => edge.2 == dst) == [(prev,dst)]

-- All intermediate blocks and the load have exactly one incoming edge.
def connect (f : Fn) (read prev dst : Nat) : Nat → Bool
  | 0 => false
  | k+1 => sole f prev dst &&
    if dst = read then true else
    match find f dst with
    | some ⟨_,[],[],.jump next []⟩ => connect f read dst next k
    | _ => false

inductive Chain (f : Fn) (read : Nat) : Nat → Nat → Prop where
  | done : sole f prev read = true → Chain f read prev read
  | step : sole f prev dst = true → find f dst = some ⟨bid,[],[],.jump next []⟩ →
      Chain f read dst next → Chain f read prev dst

theorem connected (ok : connect f r prev dst k = true) : Chain f r prev dst := by
  induction k generalizing prev dst with
  | zero => contradiction
  | succ k ih =>
    rw [connect] at ok
    have ⟨edge,rest⟩ := Bool.and_eq_true_iff.mp ok
    split at rest
    · rename_i eq; subst dst; exact .done edge
    split at rest
    · rename_i id next found; exact .step edge found (ih rest)
    contradiction

def gate (s : Size) (l : Loop) (f : Fn) (h : Block) : Bool :=
  match h.defs, h.term with
  | [(x,.other 0 [a,b])],.branch c y [] n [] =>
    x == c &&
    ((a == l.index && b == s.len && connect f l.read l.header y f.length) ||
     (some a == s.last && b == l.index && connect f l.read l.header n f.length))
  | _, _ => false

theorem through (ok : gate s l f h = true) (e : Equations ρ h.defs)
    (fix : Fixed s n ρ) (small : 0 ≤ n.toInt ∧ n.toInt < 2^62)
    (live : (ρ l.index).toInt < n.toInt) :
    ∃ j, pick ρ h.term = .jump j [] ∧ Chain f l.read l.header j := by
  unfold gate at ok
  split at ok
  · rename_i x a b c y no ds t
    rw [ds] at e
    have test : ρ x ≠ 0 ↔ (ρ a).toInt < (ρ b).toInt :=
      e _ _ (List.mem_singleton_self _)
    simp only [Bool.and_eq_true, Bool.or_eq_true, beq_iff_eq] at ok
    rw [ok.1] at test
    rcases ok.2 with ⟨⟨ai,bl⟩,route⟩ | ⟨⟨al,bi⟩,route⟩
    · rw [ai,bl,fix.1] at test
      exact ⟨y, by simp only [t,pick,test.mpr live,↓reduceIte], connected route⟩
    rw [bi] at test
    have eq := fix.2 _ al.symm
    rw [← eq] at small live
    have hi := predecessor _ small.1 small.2
    have low := BitVec.le_toInt (ρ a)
    rw [BitVec.toInt_add_of_not_saddOverflow (by simp [BitVec.saddOverflow]; omega)] at live
    have one : (1 : Word).toInt = 1 := by decide
    have z : ρ c = 0 := Classical.byContradiction fun nz => by
      have := test.mp nz
      omega
    exact ⟨no, by simp only [t,pick,z,↓reduceIte], connected route⟩
  contradiction

def literalBit (f : Fn) (x : Nat) :=
  (f.flatMap Block.defs).any fun d =>
    decide (d = (x,.lit 0) ∨ d = (x,.lit 1))

def allowed (f : Fn) (array : Nat) (o : Op) : Bool :=
  if array ∉ o.inputs then true else
  match o with
  | .other 36 [base,_] => base == array
  | .other 40 [base,_,v] => base == array && literalBit f v
  | .other 53 [base,_,_,_] | .other 54 [base,_,_,_] => base == array
  | _ => false

def flags (f : Fn) (array : Nat) : Bool :=
  f.all fun b => decide (array ∉ b.term.inputs) &&
    b.defs.all fun d => allowed f array d.2

theorem writes (ok : flags f array = true) (m : b ∈ f)
    (st : (sid, Op.other 40 [array,i,v]) ∈ b.defs) :
    ∃ d ∈ f.flatMap Block.defs, d = (v,.lit 0) ∨ d = (v,.lit 1) := by
  have accept := List.all_eq_true.mp (Bool.and_eq_true_iff.mp (List.all_eq_true.mp ok b m)).2 _ st
  simp [allowed, Op.inputs, literalBit] at accept
  obtain ⟨block,m1,a,o,m2,code⟩ := accept
  exact ⟨(a,o),List.mem_flatMap.mpr ⟨block,m1,m2⟩,by simpa using code⟩

theorem stays (h : ∀ j, data j = (0 : Word) ∨ data j = 1) (hv : v = 0 ∨ v = 1)
    (i j : Nat) : upd data i v j = 0 ∨ upd data i v j = 1 := by
  unfold upd
  split
  · exact hv
  exact h j

def usesOnlyBranch (f : Fn) (r v : Nat) : Bool :=
  f.all fun b =>
    b.defs.all (fun d => decide (v ∉ d.2.inputs)) &&
    match b.term with
    | .branch c _ ys _ ns =>
      decide (v ∉ ys ++ ns ∧ (c ≠ v ∨ b.id = r))
    | t => decide (v ∉ t.inputs)

def readPath (l : Loop) (f target : Fn) : Bool :=
  match find f l.read with
  | some ⟨_,[],[(v,.other 36 [a,i])],.branch c y ya n na⟩ =>
    v == c && a == l.array && i == l.index && usesOnlyBranch f l.read v &&
    path f l Expr.input y ya (f.length + 1) &&
    decide (find target l.read = some ⟨l.read,[],[],.jump n na⟩)
  | _ => false

theorem back (ok : readPath l f target = true) (ρ : Env) :
    ∃ v y ya n na head τ,
      find f l.read = some ⟨l.read,[],[(v,.other 36 [l.array,l.index])],.branch v y ya n na⟩ ∧
      find target l.read = some ⟨l.read,[],[],.jump n na⟩ ∧ usesOnlyBranch f l.read v ∧
      ToHeader f l.header ρ y ya head τ ∧ find f l.header = some head ∧
      ∀ x ∈ head.params, τ x = if x = l.index then ρ x + 1 else ρ x := by
  unfold readPath at ok
  split at ok
  · rename_i r v a i c y ya n na h
    have rid : r = l.read := (find_id h).1
    simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at ok
    obtain ⟨⟨⟨⟨⟨vc,aa⟩,ii⟩,uses⟩,ran⟩,dst⟩ := ok
    subst c a i r
    obtain ⟨head,τ,run,found,agree⟩ := path_sound ran (ρ := ρ) (σ := ρ) (fun _ => rfl)
    exact ⟨_,_,_,_,_,_,_,h,dst,uses,run,found,agree⟩
  contradiction

def scanned (s : Size) (l : Loop) (h : Block) : Block :=
  let ps := h.params.map fun p => if p = l.index then l.start else p
  let op := Op.other (if l.bits then 44 else 48) [l.array,l.start,s.len]
  ⟨h.id, ps, (l.index,op) :: h.defs, h.term⟩

def check (s : Size) (tab : Table) (l : Loop) (f target : Fn) : Bool :=
  bounds.check s tab f f && shape target &&
  decide ((l.index,Test.lo) ∈ entry tab l.header ∧
    (l.array,Op.other 32 [s.len]) ∈ f.flatMap Block.defs ∧
    l.start ∉ defined f ∧ l.header ≠ l.read) &&
  (!l.bits || flags f l.array) &&
  target.all (fun b => b.id == l.read || b.id == l.header || decide (find f b.id = some b)) &&
  f.head?.map Block.id == target.head?.map Block.id &&
  readPath l f target &&
  match find f l.header with
  | none => false
  | some h => gate s l f h && decide (l.index ∈ h.params ∧
      find target l.header = some (scanned s l h))

theorem checked (ok : check s tab l f target = true) (atHead : find f l.header = some h)
    (facts : TrueOf n ρ (entry tab l.header)) :
    0 ≤ (ρ l.index).toInt ∧ (l.bits = true → flags f l.array = true) ∧
    gate s l f h ∧ l.index ∈ h.params ∧ find target l.header = some (scanned s l h) ∧
    readPath l f target ∧ ∀ b ∈ target, b.id ≠ l.read → b.id ≠ l.header → find f b.id = some b := by
  simp only [check,atHead,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true] at ok
  obtain ⟨⟨⟨⟨⟨⟨_,positive⟩,bits⟩,same⟩,_⟩,read⟩,gateOk,params⟩ := ok
  refine ⟨facts _ .lo positive.1, fun m => by simpa [m] using bits, gateOk,
    params.1, params.2, read, ?_⟩
  intro b mem r h
  simpa [r,h] using same b mem

-- Composing the nonzero transitions from a serial scan is independent
-- of the number of bytes a particular implementation reads together.
theorem serial (h : bytes.Steps data n i j) (boundary : bytes.Stop data n j)
    (P : Nat → Prop) (start : P i)
    (next : ∀ x, P x → x < n → data x ≠ 0 → P (x+1)) :
    P j ∧ (n ≤ j ∨ data j = 0) := by
  refine ⟨?_,boundary⟩
  clear boundary
  induction h with
  | start => exact start
  | next _ lt nz ih => exact next _ ih lt nz

end scan
