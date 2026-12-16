import dartc.optimize.blocks

namespace grants
open mir

-- All members have the same byte width. Only the known starts are
-- reference values. An arbitrary sum into the grant is never a root.
def start (base width i : Nat) := base + i * width

theorem inside (base width : Nat) (h : i < n) :
    start base width i + width ≤ base + n * width := by
  have h' := Nat.mul_le_mul_right width h
  rw [Nat.succ_mul] at h'
  unfold start
  omega

theorem disjoint (base width : Nat) (h : i < j) :
    start base width i + width ≤ start base width j :=
  inside base width h

-- The live object is the second one. Its address is formed from the
-- first grant result and it is returned after the call. Match the two
-- instructions on their respective sides of the final call relocation.
def bank (arm : Bool) : List Nat :=
  if arm then [19,20,21,22,23,24,25,26,27] else [3,12,13,14]

def holds (arm : Bool) (before after : List (List Nat)) (bytes r : Nat) : Bool :=
  if arm then
    before.contains [0x91000000 + bytes * 1024 + r] &&
      after.contains [0xaa0003e0 + r * 65536]
  else
    let rex := if r < 8 then 0x48 else 0x4c
    let slot := (r % 8) * 8
    before.contains [rex, 0x8d, 0x40 + slot, bytes] &&
      after.contains [rex, 0x89, 0xc0 + slot]

def physical (arm : Bool) (before after : List (List Nat)) (bytes : Nat) :=
  (bank arm).zipIdx.filterMap fun (r,i) =>
    if holds arm before after bytes r then some i else none

def covers (arm : Bool) (before after : List (List Nat)) (width : Nat)
    (regs slots : List Nat) : Bool :=
  let roots := physical arm before after width
  decide (roots.length = 1 ∧ regs = roots ∧ slots = [])

theorem covers_sound (ok : covers arm before after width regs slots = true) :
    ∃ i r, regs = [i] ∧ slots = [] ∧ (r,i) ∈ (bank arm).zipIdx ∧
      holds arm before after width r = true := by
  simp only [covers, decide_eq_true_eq] at ok
  obtain ⟨len,rfl,rfl⟩ := ok
  obtain ⟨i,eq⟩ := List.length_eq_one_iff.mp len
  have mem : i ∈ physical arm before after width := by simp [eq]
  obtain ⟨⟨r,j⟩,m,e⟩ := List.mem_filterMap.mp mem
  by_cases seen : holds arm before after width r = true
  · simp only [seen, ite_true, Option.some.injEq] at e
    subst j
    exact ⟨i,r,eq,rfl,m,seen⟩
  · simp [seen] at e

-- Interpret object construction using allocation ordinals for identities.
-- Integer words, references and the addresses chosen by lowering stay
-- separate until the final comparison with the memory image.
inductive Atom where
  | scalar (value : Word)
  | ref (index : Nat)
  deriving DecidableEq

structure Obj where
  tag : Nat
  fields : List Atom
  deriving DecidableEq

abbrev Result := List Obj × Atom
abbrev Bindings := List (Nat × Atom)
abbrev Step := Word → List Obj → Option Result

def initStore (objs : List Obj) (bindings : Bindings) (o field v : Nat)
    (ref : Bool) : Option (List Obj) := do
  let some (.ref i) := bindings.lookup o | none
  let obj ← objs[i]?
  guard (field < obj.fields.length)
  let value ← bindings.lookup v
  match value with
  | .ref _ => guard ref
  | .scalar w => guard (ref = false ∨ w = 0)
  return objs.set i {obj with fields := obj.fields.set field value}

def interpret (call : Step) (s : List Obj × Bindings) (d : Nat × Op) :
    Option (List Obj × Bindings) := do
  let (h,env) := s
  let put := fun a => (d.1,a)::env
  match d.2 with
  | .lit w => return (h,put (.scalar w))
  | .other 5 [] => return (h,put (.scalar 0))
  | .other 1 [l,r] =>
    let some (.scalar x) := env.lookup l | none
    let some (.scalar y) := env.lookup r | none
    return (h,put (.scalar (x-y)))
  | .other 2 [tag,n] =>
    return (h ++ [⟨tag,List.replicate n (.scalar 0)⟩],put (.ref h.length))
  | .write o i v => return (← initStore h env o i v true,env)
  | .other 3 [o,i,v] => return (← initStore h env o i v false,env)
  | .call [x] =>
    let some (.scalar n) := env.lookup x | none
    let (more,a) ← call n h
    return (more,put a)
  | _ => none

structure Case where
  block : Block
  result : Nat

structure Plan where
  param : Nat
  key : Nat
  stop : Word
  test : Nat
  threshold : Word
  base : Case
  step : Case
  direct : Case

def armOf (f : Fn) (i : Nat) : Option Case := do
  let b ← find f i
  guard b.params.isEmpty
  let r ← returned f b.term
  return ⟨b,r⟩

def plan (f g : Fn) : Option Plan := do
  let ⟨i,[n],[(k,.lit stop),(t,.other 0 [x,y])],.branch c a [] d []⟩ :: tail := f | none
  guard (c = t ∧ ((x = n ∧ y = k) ∨ (x = k ∧ y = n)))
  let head :: check :: straight :: rest := g | none
  guard (tail = rest ∧ (defined g).Nodup ∧ (g.map Block.id).Nodup)
  guard (head = ⟨i,[n],[(k,.lit stop),(t,.other 0 [x,y])],.branch t a [] check.id []⟩)
  let [(limit,.lit bound),(q,.other 0 [left,right])] := check.defs | none
  guard (check.params.isEmpty ∧ left = n ∧ right = limit ∧ bound ≠ stop ∧
         check.term = .branch q straight.id [] d [])
  return ⟨n,k,stop,t,bound,← armOf f a,← armOf f d,← armOf g straight.id⟩

def runCase (p : Plan) (arm : Case) (call : Step) : Step := fun n h => do
  let env := [(p.param,Atom.scalar n),(p.key,.scalar p.stop),
              (p.test,.scalar (if n = p.stop then 1 else 0))]
  let (objs,out) ← arm.block.defs.foldlM (interpret call) (h,env)
  let a ← out.lookup arm.result
  return (objs,a)

def noCall : Step := fun _ _ => none

-- Each original recursive invocation must take its actual base arm.
def source (p : Plan) : Option Result :=
  runCase p p.step
    (fun n h => if n = p.stop then runCase p p.base noCall n h else none)
    p.threshold []

def direct (p : Plan) : Option Result :=
  runCase p p.direct noCall p.threshold []

def extent (o : Obj) : Nat := (1 + max 1 o.fields.length) * 8

-- A member begins at the sum of its predecessors' widths. Its end
-- is exactly the next start, regardless of the order of object sizes.
def offset (h : List Obj) (i : Nat) := ((h.take i).map extent).sum

theorem adjacent {h : List Obj} (atIndex : i < h.length) :
    offset h (i+1) = offset h i + extent h[i] := by
  unfold offset
  rw [List.take_succ_eq_append_getElem atIndex, List.map_append, List.sum_append]
  simp

theorem partition {h : List Obj} (earlier : i < j) (inside : j ≤ h.length) :
    offset h i + extent (h.get ⟨i,by omega⟩) ≤ offset h j ∧
    offset h j ≤ (h.map extent).sum := by
  have mono {a b : Nat} (le : a ≤ b) (bound : b ≤ h.length) : offset h a ≤ offset h b := by
    induction le with
    | refl => exact Nat.le_refl _
    | @step k _ ih =>
      rw [adjacent (show k < h.length by omega)]
      exact Nat.le_trans (ih (by omega)) (Nat.le_add_right _ _)
  constructor
  · have eq := adjacent (show i < h.length by omega)
    exact eq ▸ mono earlier inside
  · simpa [offset] using mono inside (Nat.le_refl _)

def word (base : Nat) (h : List Obj) : Atom → Nat
  | .scalar w => w.toNat
  | .ref i => base + offset h i

def image (base : Nat) (h : List Obj) :=
  h.flatMap fun o => o.tag :: o.fields.map (word base h)

structure Trace where
  grants : List Nat
  result : Nat
  words : List Nat
  deriving DecidableEq

def observed (base : Nat) (single : Bool) (r : Result) : Trace :=
  let sizes := r.1.map extent
  ⟨if single then sizes else [sizes.sum],word base r.1 r.2,image base r.1⟩

def accepts (f g : Fn) (base : Nat) (n : Word) (single : Bool) (trace : Trace) : Bool :=
  match plan f g with
  | none => false
  | some p =>
    match source p with
    | none => false
    | some r =>
      decide (n = p.threshold ∧ direct p = some r ∧ trace = observed base single r ∧
        r.1.all (fun o => !o.fields.isEmpty) ∧ (r.1.map extent).sum ≤ 65536)

theorem preserves (ok : accepts f g base n single trace = true) :
    ∃ p r, plan f g = some p ∧ n = p.threshold ∧ source p = some r ∧
      direct p = some r ∧ trace = observed base single r ∧
      (r.1.map extent).sum ≤ 65536 := by
  unfold accepts at ok
  split at ok
  · contradiction
  · rename_i p found
    split at ok
    · contradiction
    · rename_i r original
      simp only [decide_eq_true_eq] at ok
      exact ⟨p,r,found,ok.1,original,ok.2.1,ok.2.2.1,ok.2.2.2.2⟩

end grants
