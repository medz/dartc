import dartc.optimize.blocks

namespace localWords
open mir

-- Frame addresses are confined to the block. Every other operation produces
-- one word identified by its definition and observes its operands in order.
-- In particular, a call is observable even when its result is ignored.
inductive Action where
  | omit
  | store (area slot source : Nat)
  | load (area slot : Nat)
  | address (symbol : Nat)
  | direct (symbol arg : Nat)
  | issue (opcode : Nat) (args : List Nat)

abbrev Code := List (Nat × Action)
abbrev Event (α : Type) := Nat × Nat × List α
abbrev Trace (α : Type) := α × List (Event α)
abbrev Slots (α : Type) := Nat → Nat → α

def set (env : Nat → α) (x : Nat) (w : α) := fun i => if i = x then w else env i
def store (slots : Slots α) (a k : Nat) (w : α) :=
  set slots a (set (slots a) k w)

def emit (site op : Nat) (args : List α) (rest : Trace α) : Trace α :=
  (rest.1, (site,op,args) :: rest.2)

def execute (sym : Nat → α) (ret : Nat) (ρ : Nat → α) (slots : Slots α) :
    Code → Trace α
  | [] => (ρ ret, [])
  | (_, .omit) :: ds => execute sym ret ρ slots ds
  | (_, .store a k x) :: ds =>
    execute sym ret ρ (store slots a k (ρ x)) ds
  | (v, .load a k) :: ds => execute sym ret (set ρ v (slots a k)) slots ds
  | (v, .address label) :: ds => execute sym ret (set ρ v (sym label)) slots ds
  | (v, .direct label x) :: ds =>
    emit v 4 [sym label, ρ x] (execute sym ret ρ slots ds)
  | (v, .issue op args) :: ds => emit v op (args.map ρ) (execute sym ret ρ slots ds)

def convert (φ : α → β) (t : Trace α) : Trace β :=
  (φ t.1, t.2.map (fun e => (e.1, e.2.1, e.2.2.map φ)))

theorem change_set (φ : α → β) (ρ : Nat → α) (x w) :
    φ ∘ set ρ x w = set (φ ∘ ρ) x (φ w) := by
  funext y
  by_cases h : y = x <;> simp [set, h]

theorem change_store (φ : α → β) (s : Slots α) (a k v) :
    (fun i => φ ∘ store s a k v i) = store (fun i => φ ∘ s i) a k (φ v) := by
  funext i j
  by_cases h : i = a <;> by_cases q : j = k <;> simp [store, set, h, q]

theorem change_emit (φ : α → β) (s o a) (r : Trace α) :
    convert φ (emit s o a r) = emit s o (a.map φ) (convert φ r) := by
  simp [convert, emit]

/-- Instantiating the inputs and every effect result with arbitrary words
commutes with recording the full trace, including every foreign call. -/
theorem execute_map (φ : α → β) (sym : Nat → α) (ret : Nat) (ρ : Nat → α)
    (slots : Slots α) (code : Code) :
    convert φ (execute sym ret ρ slots code) =
    execute (φ ∘ sym) ret (φ ∘ ρ) (fun i => φ ∘ slots i) code := by
  induction code generalizing ρ slots with
  | nil => simp [convert, execute]
  | cons d tail ih =>
    rcases d with ⟨v,action⟩
    cases action <;>
      simp only [execute, change_emit, ih, change_set, change_store, List.map_map,
        List.map_cons, List.map_nil, Function.comp_apply]

abbrev D := Nat × Op
abbrev Layout := List (Nat × Nat)

def layouts (ds : List D) : Layout := ds.filterMap fun
  | (v,.frame [n]) => some (v,n)
  | _ => none

def count (layout : Layout) (area : Nat) := layout.lookup area
def privateAt (layout : Layout) (area : Nat) := (count layout area).isSome

-- Addresses may only be used as receivers. A reference store (.write)
-- never serves as a scalar store. A write through an alias is ineligible.
def allowed (layout : Layout) (written : List (Nat × Nat)) : Op → Bool
  | .frame [_] => true
  | .other 1 [x] => privateAt layout x
  | .other (k+10) [a,v] =>
    if 10 + k < 1024 then
      (count layout a).any (k < ·) && !privateAt layout v
    else !(privateAt layout a || privateAt layout v)
  | .read a k =>
    !(privateAt layout a) || written.contains (a,k)
  | .other _ args => !(args.any (privateAt layout))
  | _ => false

def safe (layout : Layout) (written : List (Nat × Nat)) : List D → Bool
  | [] => true
  | (_,op) :: ds =>
    let next := match op with
      | .other (k+10) [a,_] => (a,k)::written
      | _ => written
    allowed layout written op && safe layout next ds

-- Tags 2,3 name the native symbols, 4 invokes a pointer, 5,6 are
-- the corresponding direct calls. Other effects keep their exact opcode.
def decode (layout : Layout) : Op → Action
  | .frame [_] | .other 1 [_] => .omit
  | .other 2 [] => .address 0
  | .other 3 [] => .address 1
  | .other 5 [x] => .direct 0 x
  | .other 6 [x] => .direct 1 x
  | .other (k+10) [a,v] =>
    if k+10 < 1024 then .store a k v else .issue (k+10) [a,v]
  | .other n args => .issue n args
  | .read a k =>
    if privateAt layout a then .load a k else .issue (2*k+1025) [a]
  | _ => .omit

def noValue (layout : Layout) (op : Op) : Bool :=
  match decode layout op with
  | .store .. => true
  | .omit => !op.isFrame
  | _ => false

def checked (f : Fn) : Option (Nat × Code) := do
  let [⟨_,_,ds,.ret r⟩] := f | none
  let slots := layouts ds
  let unavailable := (ds.filter fun d => noValue slots d.2).map (·.1)
  guard (!unavailable.contains r && ds.all fun d =>
    d.2.isFrame || !d.2.inputs.any unavailable.contains)
  guard ((defined f).Nodup && !privateAt slots r && safe slots [] ds)
  return (r, ds.map fun (v,op) => (v,decode slots op))

-- Symbols and value ids inhabit distinct sets, irrespective of their
-- actual addresses. The initial contents are unobservable by 'safe'.
def trace (φ : Nat → α) (p : Nat × Code) : Trace α :=
  execute φ p.1 (φ ∘ (· + 2)) (fun _ _ => φ 0) p.2

def accepts (f g : Fn) : Bool :=
  match checked f, checked g with
  | some p, some q => decide (f.head?.map (·.params) = g.head?.map (·.params) ∧ trace id p = trace id q)
  | _,_ => false

theorem realize (φ : Nat → Word) (p : Nat × Code) :
    convert φ (trace id p) = trace φ p := by
  unfold trace
  rw [execute_map]
  rfl

theorem sound (h : accepts f g = true) (φ : Nat → Word) :
    ∃ p q, checked f = some p ∧ checked g = some q ∧ trace φ p = trace φ q := by
  unfold accepts at h
  split at h
  · rename_i p q hp hq
    refine ⟨p,q,hp,hq,?_⟩
    rw [← realize, ← realize φ q, (of_decide_eq_true h).2]
  · contradiction

end localWords
