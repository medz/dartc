import dartc.optimize.blocks

/- A certificate for closed scalar call trees. Calls enter a smaller stack
   bound. Within a frame, the unsigned value of the counter and then the
   remaining forward blocks decrease. A zero test also covers wrapping int64. -/
namespace scalars
open mir

inductive Guard where | nonzero | positive | atLeastOne
  deriving DecidableEq

def continues (g : Guard) (n : Word) : Bool :=
  match g with
  | .nonzero => n != 0
  | .positive => BitVec.slt 0 n
  | .atLeastOne => !(n.slt 1)

structure Point where
  stack : Nat
  remaining : Nat
  deriving DecidableEq

inductive Arc where
  | unsafeOp
  | access (body : Fn) (base slot size : Nat)
  | call (src dst : Point) (frame : Nat)
  | flow (src dst : Point)
  | again (src dst : Point) (g : Guard)
  deriving DecidableEq

def valid : Arc → Bool
  | .unsafeOp => false
  | .access body base slot size =>
    slot < size && body.any fun b => b.defs.any fun d => d.1 == base && d.2.isFrame
  | .call a b frame => decide (0 < frame ∧ frame + b.stack ≤ a.stack)
  | .flow a b => decide (a.stack = b.stack ∧ b.remaining < a.remaining)
  | .again a b _ => decide (a.stack = b.stack)

abbrev State := Point × Word

/-- Total storage along an active chain of native frames. -/
inductive Frames (edges : List Arc) : Point → Nat → Prop
  | done : Frames edges a 0
  | call (e : Arc.call a b bytes ∈ edges) (rest : Frames edges b n) :
      Frames edges a (bytes + n)

theorem fits (h : edges.all valid = true) (path : Frames edges a n) :
    n ≤ a.stack := by
  induction path with
  | done => exact Nat.zero_le _
  | call e _ ih =>
    have ok := List.all_eq_true.mp h _ e
    simp only [valid, decide_eq_true_eq] at ok
    exact Nat.le_trans (Nat.add_le_add_left ih _) ok.2

/-- Direct calls and indirect calls are alternatives in one frame. -/
def callPeak (calls : List Nat) (bytes : Nat) : Bool :=
  decide (bytes = calls.foldr Nat.max 0)

theorem callPeak_sound (ok : callPeak calls bytes = true) (limit : Nat) :
    bytes ≤ limit ↔ ∀ d ∈ calls, d ≤ limit := by
  simp only [callPeak, decide_eq_true_eq] at ok
  subst bytes
  induction calls with
  | nil => simp
  | cons d ds ih => simp [Nat.max_le, ih]

/-- The calling thread joins one scalar invocation at a time. Its heap
    services run outside dispatch. Check the least bound on both paths. -/
def ownerPeak (heap dispatch : Nat) (workers : List Nat) (peak : Nat) : Bool :=
  decide (peak = max heap (dispatch + workers.foldr Nat.max 0))

theorem ownerPeak_sound (h : ownerPeak heap dispatch workers peak = true) :
    heap ≤ peak ∧ dispatch ≤ peak ∧ ∀ w ∈ workers, dispatch + w ≤ peak := by
  simp only [ownerPeak, decide_eq_true_eq] at h
  subst peak
  refine ⟨Nat.le_max_left .., Nat.le_trans (Nat.le_add_right ..) (Nat.le_max_right ..), ?_⟩
  intro w hw
  apply Nat.le_trans _ (Nat.le_max_right ..)
  apply Nat.add_le_add_left
  have ok : callPeak workers (workers.foldr Nat.max 0) = true := by
    simp [callPeak]
  exact (callPeak_sound ok _).mp (Nat.le_refl _) w hw

inductive Step (edges : List Arc) : State → State → Prop
  | call (e : Arc.call a b frame ∈ edges) : Step edges (b, m) (a, n)
  | flow (e : Arc.flow a b ∈ edges) : Step edges (b, n) (a, n)
  | again (e : Arc.again a b g ∈ edges) (test : continues g n = true) :
      Step edges (b, n-1) (a, n)

def rank (s : State) := (s.1.stack, s.2.toNat, s.1.remaining)

theorem descent (h : continues g n = true) : (n-1).toNat < n.toNat := by
  rw [← BitVec.lt_def]
  cases g <;> simp only [continues] at h <;> bv_decide

theorem terminates (h : edges.all valid = true) : WellFounded (Step edges) := by
  have wf := (Prod.lex Nat.lt_wfRel (Prod.lex Nat.lt_wfRel Nat.lt_wfRel)).wf
  refine Subrelation.wf ?_ (InvImage.wf rank wf)
  simp only [List.all_eq_true] at h
  intro dst src step
  cases step with
  | call e =>
    have hb := h _ e
    simp only [valid, decide_eq_true_eq] at hb
    apply Prod.Lex.left
    exact Nat.lt_of_lt_of_le (Nat.lt_add_of_pos_left hb.1) hb.2
  | flow e =>
    have hb := h _ e
    simp only [valid, decide_eq_true_eq] at hb
    simp only [InvImage, rank, hb.1]
    exact Prod.Lex.right _ (Prod.Lex.right _ hb.2)
  | again e test =>
    have hb := h _ e
    simp only [valid, decide_eq_true_eq] at hb
    simp only [InvImage, rank, hb]
    exact Prod.Lex.right _ (Prod.Lex.left _ _ (descent test))

-- The back edge can be a tail call (header at entry) or a jump after
-- accumulator formation. Its block has the tested arm as its only entry.
structure Loop where
  header : Nat
  step : Nat
  index : Nat

structure Fact where
  name : Nat
  frame : Nat
  bound : Nat
  body : Fn
  loop : Option Loop
  widths : List (Nat × Nat)

def point (f : Fact) (b : Nat) : Point :=
  ⟨f.bound, f.body.length - f.body.findIdx (·.id == b)⟩

def opAt (b : Block) (x : Nat) : Option Op :=
  (b.defs.find? (·.1 == x)).map Prod.snd

def targets : End → List Nat
  | .ret _ => []
  | .jump b _ => [b]
  | .branch _ y _ n _ => [y, n]

def test (head : Block) (step n : Nat) : Option Guard := do
  let .branch c yes _ no _ := head.term | none
  guard (yes ≠ no)
  match ← opAt head c with
  | .other 0 [a, b] =>
    if a = n && no = step && opAt head b == some (.lit 1) then some .atLeastOne
    else if b = n && yes = step && opAt head a == some (.lit 0) then some .positive
    else none
  | .other 4 [a, b] =>
    guard (no = step)
    guard ((a == n && opAt head b == some (.lit 0)) ||
           (b == n && opAt head a == some (.lit 0)))
    some .nonzero
  | _ => none

def decreases (b : Block) (n next : Nat) : Bool :=
  match opAt b next with
  | some (.other 8 [a, k]) => a == n && opAt b k == some (.lit 1)
  | some (.add a k) => (a == n && opAt b k == some (.lit (-1))) ||
                       (k == n && opAt b a == some (.lit (-1)))
  | _ => false

-- The distance to an invariant bound is a countdown. A true signed
-- comparison rules out both a zero distance and counter overflow.
theorem ascending (i stop : Word) (h : i.slt stop = true) :
    continues .nonzero (stop - i) = true ∧
    stop - (i + 1) = (stop - i) - 1 ∧
    (stop - (i + 1)).toNat < (stop - i).toNat ∧
    (i + 1).slt i = false := by
  have pos : continues .nonzero (stop - i) = true := by
    simp only [continues]; bv_decide
  have dec : stop - (i + 1) = (stop - i) - 1 := by grind
  exact ⟨pos, dec, by rw [dec]; exact descent pos, by bv_decide⟩

def increasing (first head b : Block) (index n next : Nat) : Option Nat := do
  let .jump header values := first.term | none
  guard (header = head.id)
  let start ← values[index]?
  guard (opAt first start == some (.lit 0))
  let .branch c yes _ no _ := head.term | none
  guard (yes = b.id ∧ no ≠ yes)
  let .other 0 [counter, stop] ← opAt head c | none
  guard (counter = n)
  let .add left right ← opAt b next | none
  guard (left = n ∧ opAt b right = some (.lit 1))
  if first.params.contains stop then return stop
  let .lit _ ← opAt head stop <|> opAt first stop | none
  return stop

def repeatArc (f : Fact) (b : Block) (to : Nat) (args : List Nat) : Option Arc := do
  let some l := f.loop | none
  let first ← f.body.head?
  guard (l.step ≠ first.id ∧ b.id = l.step ∧ to = l.header)
  guard (f.body.all fun other =>
    other.id == l.header || !(targets other.term).contains l.step)
  let head ← find f.body l.header
  let n ← head.params[l.index]?
  let next ← args[l.index]?
  if (increasing first head b l.index n next).isSome then
    return .again (point f b.id) (point f to) .nonzero
  let g ← test head l.step n
  guard (decreases b n next)
  return .again (point f b.id) (point f to) g

def edges (fs : List Fact) (f : Fact) (b : Block) : List Arc := Id.run do
  let here := point f b.id
  let mut out := []
  for (id, op) in b.defs do
    match op with
    | .lit _ | .add .. | .frame _ => pure ()
    | .read base slot | .write base slot _ =>
      let some (_, size) := f.widths.find? (·.1 == base) | return [.unsafeOp]
      out := .access f.body base slot size :: out
    | .other tag args =>
      if tag % 4 = 1 then
        let some t := fs.find? (·.name == tag / 4) | return [.unsafeOp]
        let some entry := t.body.head? | return [.unsafeOp]
        if entry.params.length != args.length then return [.unsafeOp]
        out := .call here (point t entry.id) f.frame :: out
      else if tag % 4 != 0 || tag > 28 then return [.unsafeOp]
    | .call args =>
      let some entry := f.body.head? | return [.unsafeOp]
      if b.defs.getLast? != some (id, op) || b.term != .ret id ||
          args.length != entry.params.length || !frameless f.body then return [.unsafeOp]
      let some arc := repeatArc f b entry.id args | return [.unsafeOp]
      out := arc :: out
    | _ => return [.unsafeOp]
  for to in targets b.term do
    if (find f.body to).isNone then return [.unsafeOp]
    if let .jump _ args := b.term then
      if let some arc := repeatArc f b to args then
        out := arc :: out
        continue
    out := .flow here (point f to) :: out
  return out

def graph (fs : List Fact) : List Arc :=
  fs.flatMap fun f =>
    if f.body.isEmpty || f.frame == 0 || f.frame > f.bound || !arities f.body ||
        !decide ((defined f.body).Nodup ∧ (f.body.map (·.id)).Nodup) then [.unsafeOp]
    else f.body.flatMap (edges fs f)

def accepts (fs : List Fact) : Bool :=
  decide ((fs.map (·.name)).Nodup) && (graph fs).all valid

-- The verifier establishes unique definitions and domination. Every base
-- must be local to this activation, never a parameter or a loaded word.
theorem owned (h : accepts fs = true) (e : Arc.access body base slot size ∈ graph fs) :
    slot < size ∧ ∃ b ∈ body, ∃ args, (base, Op.frame args) ∈ b.defs := by
  have ok := List.all_eq_true.mp ((Bool.and_eq_true _ _).mp h).2 _ e
  simp only [valid, List.any_eq_true, Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at ok
  obtain ⟨bound, b, hb, ⟨i, op⟩, hd, same, frame⟩ := ok
  change i = base at same
  subst i
  cases op <;> simp [Op.isFrame] at frame
  exact ⟨bound, b, hb, _, hd⟩

theorem certified (h : accepts fs = true) :
    Arc.unsafeOp ∉ graph fs ∧ WellFounded (Step (graph fs)) ∧
    ∀ a b k, Arc.call a b k ∈ graph fs → k + b.stack ≤ a.stack := by
  have ok := (Bool.and_eq_true _ _).mp h |>.2
  refine ⟨?_, terminates ok, ?_⟩
  · intro bad
    have := List.all_eq_true.mp ok _ bad
    contradiction
  · intro a b k mem
    have hb := List.all_eq_true.mp ok _ mem
    simp only [valid, decide_eq_true_eq] at hb
    exact hb.2

end scalars
