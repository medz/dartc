import dartc.optimize.localWords
import dartc.optimize.leaf

namespace products
open mir localWords

-- Number the results in evaluation order. A fresh allocation and the
-- constructor are separate effects. Their names and arguments are observed
-- even when the constructed object only supplies one scalar field.
abbrev Line := Nat × Nat × List Nat
abbrev State (α : Type) := Nat × (Nat → α) × List (Event α)

def run (result : Nat → α) (i : Nat) (ρ : Nat → α) : List Line → State α
  | [] => (i,ρ,[])
  | (x,op,inputs) :: ds =>
    let rest := run result (i+1) (set ρ x (result i)) ds
    (rest.1,rest.2.1,(i,op,inputs.map ρ)::rest.2.2)

def liftState (φ : α → β) (st : State α) : State β :=
  (st.1, φ ∘ st.2.1, st.2.2.map fun e => (e.1,e.2.1,e.2.2.map φ))

theorem run_map (φ : α → β) (result : Nat → α) (i ρ ds) :
    run (φ ∘ result) i (φ ∘ ρ) ds = liftState φ (run result i ρ ds) := by
  induction ds generalizing i ρ with
  | nil => rfl
  | cons d ds ih =>
    rcases d with ⟨x,k,inputs⟩
    simp only [run, Function.comp_apply, ← change_set, ih, liftState, List.map_cons, List.map_map]

theorem enter_map (φ : α → β) (ρ : Nat → α) (ps xs) :
    leaf.enter (φ ∘ ρ) ps xs = φ ∘ leaf.enter ρ ps xs := by
  induction ps generalizing xs with
  | nil => rfl
  | cons p ps ih =>
    cases xs with
    | nil => rfl
    | cons =>
      simp only [leaf.enter, ih, Function.comp_apply]
      exact (change_set φ _ _ _).symm

structure Input where
  first : List Line
  arguments : List Nat
  target : Nat
  last : List Line
  answer : Nat
  parameters : List Nat
  body : List Line
  fresh : Nat

def before (ρ result : Nat → α) (x : Input) : Trace α :=
  let a := run result 0 ρ x.first
  let b := run result a.1 (leaf.enter a.2.1 x.parameters x.arguments) x.body
  let c := run result b.1 (set a.2.1 x.target (b.2.1 x.fresh)) x.last
  (c.2.1 x.answer, a.2.2 ++ b.2.2 ++ c.2.2)

def after (ρ result : Nat → α) (ds : List Line) (answer : Nat) : Trace α :=
  let a := run result 0 ρ ds
  (a.2.1 answer,a.2.2)

theorem before_map (φ : α → β) (ρ result : Nat → α) (x : Input) :
    before (φ ∘ ρ) (φ ∘ result) x = convert φ (before ρ result x) := by
  simp only [before, run_map, liftState, enter_map, Function.comp_apply,
    ← change_set, convert, List.map_append]

theorem after_map (φ : α → β) (ρ result : Nat → α) (ds r) :
    after (φ ∘ ρ) (φ ∘ result) ds r = convert φ (after ρ result ds r) := by
  simp only [after, run_map, liftState, convert, Function.comp_apply]

def line : D → Option Line
  | (x,.other op args) => some (x,4*op+3,args)
  | (x,.read a k) => some (x,4*k+1,[a])
  | (x,.new shape) => some (x,2*shape,[])
  | _ => none

def readOnly (target fields : Nat) (d : D) : Bool :=
  match d.2 with
  | .read x k => x != target || k < fields
  | op => !op.inputs.contains target

def splitCall (caller factory : Fn) : Option Input := do
  let [⟨_,_,ds,.ret answer⟩] := caller | none
  let [⟨_,params,inner,.ret fresh⟩] := factory | none
  let (l,(dest,.call args)::r) := ds.span fun d => !d.2.isCall | none
  let (_,.other _ (self::_))::(obj,.new shape)::_ := inner.reverse | none
  guard (self == obj && obj == fresh && params.length == args.length)
  guard (answer != dest && r.all (readOnly dest shape))
  guard ((defined caller).Nodup && (defined factory).Nodup)
  return ⟨← l.mapM line,args,dest,← r.mapM line,answer,params,← inner.mapM line,fresh⟩

def assembled (expanded : Fn) : Option (List Line × Nat) := do
  let [⟨_,_,ds,.ret answer⟩] := expanded | none
  guard (defined expanded).Nodup
  return (← ds.mapM line,answer)

-- Every instruction receives a separate possible result. The trace
-- therefore checks evaluation order as well as formal/actual bindings.
def accepts (caller factory expanded : Fn) : Bool :=
  match splitCall caller factory, assembled expanded with
  | some x, some (ds,r) =>
    decide (caller.head?.map (·.params) = expanded.head?.map (·.params) ∧
      before Sum.inl Sum.inr x = after Sum.inl Sum.inr ds r)
  | _,_ => false

theorem sound (ok : accepts caller factory expanded = true) (ρ : Env)
    (result : Nat → Word) :
    ∃ x ds r, splitCall caller factory = some x ∧ assembled expanded = some (ds,r) ∧
      before ρ result x = after ρ result ds r := by
  unfold accepts at ok
  split at ok
  · rename_i x ds r hp hq
    refine ⟨x,ds,r,hp,hq,?_⟩
    have t := congrArg (convert (Sum.elim ρ result)) (of_decide_eq_true ok).2
    rw [← before_map, ← after_map] at t
    exact t
  · contradiction

end products
