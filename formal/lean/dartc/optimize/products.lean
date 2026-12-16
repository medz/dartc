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
  arguments : List Nat
  target : Nat
  parameters : List Nat
  body : List Line
  fresh : Nat
  copy : List Line

def observe (ρ result : Nat → α) (ds : List Line) (answer : Nat) : Trace α :=
  let a := run result 0 ρ ds
  (a.2.1 answer,a.2.2)

def before (ρ result : Nat → α) (x : Input) : Trace α :=
  observe (leaf.enter ρ x.parameters x.arguments) result x.body x.fresh

def after (ρ result : Nat → α) (x : Input) : Trace α :=
  observe ρ result x.copy x.target

theorem before_map (φ : α → β) (ρ result : Nat → α) (x : Input) :
    before (φ ∘ ρ) (φ ∘ result) x = convert φ (before ρ result x) := by
  simp only [before, observe, enter_map, run_map, liftState, convert, Function.comp_apply]

theorem after_map (φ : α → β) (ρ result : Nat → α) (x : Input) :
    after (φ ∘ ρ) (φ ∘ result) x = convert φ (after ρ result x) := by
  simp only [after, observe, run_map, liftState, convert, Function.comp_apply]

def line : D → Option Line
  | (x,.other op args) => some (x,4*op+3,args)
  | (x,.read p field) => some (x,4*field+1,[p])
  | (x,.new shape) => some (x,2*shape,[])
  | _ => none

-- Only the call is replaced. Its name still supplies every use in this
-- block and its successors. SSA verification checks freshness across blocks.
def splitCall (caller factory expanded : Fn) : Option Input := do
  let (pre,a::post) := caller.span fun blk => !blk.defs.any (·.2.isCall) | none
  let some b := expanded[pre.length]? | none
  let [⟨_,params,inner,.ret fresh⟩] := factory | none
  let (l,(dest,.call args)::r) := a.defs.span fun d => !d.2.isCall | none
  guard (params.length == args.length && inner.any (fun d =>
    d.1 == fresh && match d.2 with | .new _ => true | _ => false))
  guard ((defined caller).Nodup && (defined factory).Nodup && (defined expanded).Nodup)
  let mid := (b.defs.drop l.length).take inner.length
  guard (caller.all fun blk => !blk.term.inputs.contains dest && blk.defs.all fun d =>
    match d.2 with | .read .. => true | op => !op.inputs.contains dest)
  guard (expanded = pre ++ {a with defs := l ++ mid ++ r} :: post)
  return ⟨args,dest,params,← inner.mapM line,fresh,← mid.mapM line⟩

-- Every instruction receives a separate possible result. The trace
-- therefore checks evaluation order as well as formal/actual bindings.
def accepts (caller factory expanded : Fn) : Bool :=
  match splitCall caller factory expanded with
  | some x => decide (before Sum.inl Sum.inr x = after Sum.inl Sum.inr x)
  | none => false

theorem sound (ok : accepts caller factory expanded = true) (ρ : Env)
    (result : Nat → Word) :
    ∃ x, splitCall caller factory expanded = some x ∧
      before ρ result x = after ρ result x := by
  unfold accepts at ok
  split at ok
  · rename_i x hp
    refine ⟨x,hp,?_⟩
    have t := congrArg (convert (Sum.elim ρ result)) (of_decide_eq_true ok)
    rw [← before_map, ← after_map] at t
    exact t
  · contradiction

end products
