import dartc.optimize.mir
import dartc.runtime.text

namespace lines
open mir

-- Format, send text and send an integer are the three distinguished
-- operations. All other operations retain their identity and arguments.
abbrev Def := Nat × Op
abbrev Views := List (Nat × Nat)

def source : Def → Option (Nat × Nat)
  | (v,.other 0 [x]) => some (v,x)
  | _ => none

def views (f : Fn) : Views := f.flatMap fun b => b.defs.filterMap source

def hidden (m : Views) (args : List Nat) :=
  args.all fun i => (m.lookup i).isNone

def safe (m : Views) : Def → Bool
  | (_,.other 1 [t]) => (m.lookup t).isSome
  | (_,o) => hidden m o.inputs

def lower (m : Views) : Def → Option Def
  | (_,.other 0 [_]) => none
  | (v,.other 1 [t]) => (m.lookup t).map fun x => (v,.other 2 [x])
  | d => some d

def rendered (m : Views) (b : Block) :=
  {b with defs := b.defs.filterMap (lower m)}

def jumps : End → List Nat
  | .ret _ => []
  | .jump k _ => [k]
  | .branch _ y _ n _ => [y, n]

def forward (f : Fn) : Bool :=
  f.all fun b => (jumps b.term).all fun k => decide (b.id < k)

inductive Path (f : Fn) : Nat → Nat → Prop where
  | step (b : Block) (member : b ∈ f) (edge : k ∈ jumps b.term) : Path f b.id k
  | append (p : Path f i k) (q : Path f k j) : Path f i j

theorem advances (ok : forward f = true) (p : Path f i j) : i < j := by
  induction p with
  | step b member edge =>
    exact of_decide_eq_true (List.all_eq_true.mp (List.all_eq_true.mp ok b member) _ edge)
  | append _ _ ih jh => exact Nat.lt_trans ih jh

def accepts (f g : Fn) : Bool :=
  let m := views f
  f.all (fun b => hidden m b.term.inputs && b.defs.all (safe m)) &&
  decide (g = f.map (rendered m)) && forward f

theorem no_repeat (ok : accepts f g = true) : ¬Path f i i :=
  fun p => Nat.lt_irrefl i (advances (Bool.and_eq_true_iff.mp ok).2 p)

-- Ordinary steps keep their operand names. A line records the integer
-- it renders and the binding of its result, even if unused.
inductive Event where
  | line (id : Nat) (value : Word)
  | step (d : Def)

def event (ints text : Env) : Def → Option Event
  | (_,.other 0 [_]) => none
  | (v,.other 1 [t]) => some (.line v (text t))
  | (v,.other 2 [x]) => some (.line v (ints x))
  | d => some (.step d)

def Owns (m : Views) (ints text : Env) :=
  ∀ t x, m.lookup t = some x → text t = ints x

theorem rendered_event (own : Owns m ints text) (ok : safe m d = true) :
    (lower m d).bind (event ints text) = event ints text d := by
  unfold lower
  split
  · rfl
  · rename_i v t
    simp only [safe, Option.isSome_iff_exists] at ok
    obtain ⟨x, hx⟩ := ok
    simp [hx, event, own t x hx]
  · rfl

theorem events (own : Owns m ints text) (ds : List Def) (ok : ds.all (safe m) = true) :
    (ds.filterMap (lower m)).filterMap (event ints text) =
    ds.filterMap (event ints text) := by
  rw [List.filterMap_filterMap]
  induction ds with
  | nil => rfl
  | cons d ds ih =>
    simp only [List.all_cons, Bool.and_eq_true] at ok
    simp only [List.filterMap_cons, rendered_event own ok.1, ih ok.2]

theorem preserved (ok : accepts f g = true) (hb : b ∈ f)
    (own : Owns (views f) ints text) :
    ∃ c ∈ g, c.id = b.id ∧ c.params = b.params ∧ c.term = b.term ∧
      hidden (views f) c.term.inputs = true ∧
      c.defs.filterMap (event ints text) = b.defs.filterMap (event ints text) := by
  simp only [accepts, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq] at ok
  obtain ⟨ok, _⟩ := ok
  rw [ok.2]
  exact ⟨rendered (views f) b, List.mem_map_of_mem hb, rfl, rfl, rfl,
    (ok.1 b hb).1, events own _ (List.all_eq_true.mpr (ok.1 b hb).2)⟩

theorem no_observer (ok : accepts f g = true) (hb : b ∈ f) (hd : d ∈ b.defs)
    (use : t ∈ d.2.inputs) (privateView : (views f).lookup t = some x) :
    d.2 = .other 1 [t] := by
  have h := List.all_eq_true.mp
    (Bool.and_eq_true_iff.mp (List.all_eq_true.mp (Bool.and_eq_true_iff.mp (Bool.and_eq_true_iff.mp ok).1).1 b hb)).2 d hd
  unfold safe at h
  split at h
  · simp only [Op.inputs, List.mem_singleton] at use
    rw [use]
  · have n := List.all_eq_true.mp h t use
    simp [privateView] at n

structure Request where
  fd : Nat
  bytes : List Nat
  accepted : Nat

def sent (w : Request) := w.bytes.take w.accepted

def complete : List Nat → List Request → Bool
  | left, [] => left.isEmpty
  | left, w :: ws =>
    decide (w.fd = 1 ∧ w.bytes = left ∧ w.accepted ≤ left.length) &&
      complete (left.drop w.accepted) ws

theorem written (ok : complete left ws = true) : ws.flatMap sent = left := by
  induction ws generalizing left with
  | nil => simp [complete] at ok; exact ok.symm
  | cons w ws ih =>
    simp only [complete, Bool.and_eq_true, decide_eq_true_eq] at ok
    simp only [List.flatMap_cons, sent, ok.1.2.1, ih ok.2, List.take_append_drop]

def check (x : Word) (digits : List Nat) (ws : List Request) : Bool :=
  interpolation.decimal digits x && complete (digits ++ [10]) ws

theorem line (ok : check x digits ws = true) :
    command.parse digits = some x ∧ digits.length ≤ 20 ∧
    ws.flatMap sent = digits ++ [10] := by
  have p := Bool.and_eq_true_iff.mp ok
  have q := p.1
  simp only [interpolation.decimal, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at q
  exact ⟨q.2, q.1.1.1, written p.2⟩

end lines
